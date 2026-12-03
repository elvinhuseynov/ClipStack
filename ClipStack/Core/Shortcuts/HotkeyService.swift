import Carbon.HIToolbox
import Foundation

/// Registers system-wide hotkeys with Carbon's `RegisterEventHotKey`.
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

    /// The hotkeys ClipStack registers.
    enum Slot: UInt32, Sendable, CaseIterable {
        /// Opens and closes the clipboard panel (always registered).
        case panel = 1
        /// Pastes the next item of the paste queue (registered only while a queue is active).
        case queueNext = 2
        /// Captures text from a screen region (registered only while screen text capture is on).
        case screenText = 3
    }

    var onPressed: ((Slot) -> Void)?
    private(set) var registered: [Slot: Hotkey] = [:]

    private var references: [Slot: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?
    private nonisolated static let signature: OSType = 0x434C_5053  // 'CLPS'

    func register(_ hotkey: Hotkey, for slot: Slot = .panel) throws(RegistrationError) {
        unregister(slot)
        guard hotkey.isValid else { throw .invalidShortcut }
        if let other = registered.first(where: { $0.key != slot && $0.value == hotkey }) {
            Log.app.error("Hotkey already used by slot \(other.key.rawValue, privacy: .public)")
            throw .unavailable
        }
        try installHandlerIfNeeded()

        var reference: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: slot.rawValue)
        let status = RegisterEventHotKey(
            hotkey.keyCode, hotkey.carbonModifiers, identifier, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else {
            throw status == OSStatus(eventHotKeyExistsErr) ? .unavailable : .failed(status)
        }
        references[slot] = reference
        registered[slot] = hotkey
        Log.app.info("Registered global hotkey \(hotkey.displayString, privacy: .public)")
    }

    func unregister(_ slot: Slot) {
        if let reference = references[slot] { UnregisterEventHotKey(reference) }
        references[slot] = nil
        registered[slot] = nil
    }

    func unregisterAll() {
        for slot in Slot.allCases { unregister(slot) }
    }

    private func installHandlerIfNeeded() throws(RegistrationError) {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr, identifier.signature == HotkeyService.signature,
                    let slot = Slot(rawValue: identifier.id)
                else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
                // Application-target Carbon events are delivered on the main thread.
                MainActor.assumeIsolated { service.onPressed?(slot) }
                return noErr
            }, 1, &eventType, context, &handlerRef)
        guard status == noErr else { throw .failed(status) }
    }
}
