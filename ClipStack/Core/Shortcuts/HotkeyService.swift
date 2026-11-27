import Carbon.HIToolbox
import Foundation

/// Registers one system-wide hotkey with Carbon's `RegisterEventHotKey`.
///
/// Chosen over event taps or monitors because it needs no permission, fires only for the
/// registered combination (no keystroke observation), and has no dependencies. See DECISIONS.md D12.
@MainActor
final class HotkeyService {
    enum RegistrationError: Error, Equatable {
        case invalidShortcut
        case unavailable
        case failed(OSStatus)

        var message: String {
            switch self {
            case .invalidShortcut: "Use at least one of ⌘, ⌥ or ⌃."
            case .unavailable: "This shortcut is already used by another app or by macOS."
            case .failed(let status): "The shortcut could not be registered (error \(status))."
            }
        }
    }

    var onPressed: (() -> Void)?
    private(set) var registered: Hotkey?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private static let signature: OSType = 0x434C_5053  // 'CLPS'

    func register(_ hotkey: Hotkey) throws(RegistrationError) {
        unregister()
        guard hotkey.isValid else { throw .invalidShortcut }
        try installHandlerIfNeeded()

        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(
            hotkey.keyCode, hotkey.carbonModifiers, identifier, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else {
            throw status == OSStatus(eventHotKeyExistsErr) ? .unavailable : .failed(status)
        }
        hotKeyRef = reference
        registered = hotkey
        Log.app.info("Registered global hotkey \(hotkey.displayString, privacy: .public)")
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        registered = nil
    }

    private func installHandlerIfNeeded() throws(RegistrationError) {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
                // Application-target Carbon events are delivered on the main thread.
                MainActor.assumeIsolated { service.onPressed?() }
                return noErr
            }, 1, &eventType, context, &handlerRef)
        guard status == noErr else { throw .failed(status) }
    }
}
