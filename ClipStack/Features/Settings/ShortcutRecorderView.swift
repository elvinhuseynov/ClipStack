import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Captures the next key combination typed while recording.
@MainActor
@Observable
final class ShortcutRecorder {
    private(set) var isRecording = false
    private(set) var rejected = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored let keyPath: ReferenceWritableKeyPath<SettingsStore, Hotkey>
    @ObservationIgnored let defaultValue: Hotkey

    init(environment: AppEnvironment, keyPath: ReferenceWritableKeyPath<SettingsStore, Hotkey>, defaultValue: Hotkey) {
        self.environment = environment
        self.keyPath = keyPath
        self.defaultValue = defaultValue
    }

    var current: Hotkey { environment.settings[keyPath: keyPath] }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        rejected = false
        environment.suspendHotkey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.process(event) ?? false }
            return handled ? nil : event
        }
    }

    func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        environment.resumeHotkey()
    }

    func reset() {
        stop()
        environment.settings[keyPath: keyPath] = defaultValue
    }

    private func process(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(Hotkey.supportedModifiers)
        if Int(event.keyCode) == kVK_Escape && flags.isEmpty {
            stop()
            return true
        }
        guard let hotkey = Hotkey(event: event) else {
            rejected = true
            NSSound.beep()
            return true
        }
        environment.settings[keyPath: keyPath] = hotkey
        stop()
        return true
    }
}

struct ShortcutRecorderView: View {
    let label: String
    @State private var recorder: ShortcutRecorder

    init(
        environment: AppEnvironment, keyPath: ReferenceWritableKeyPath<SettingsStore, Hotkey> = \.panelHotkey,
        defaultValue: Hotkey = .panelDefault, label: String = "Clipboard panel shortcut"
    ) {
        self.label = label
        _recorder = State(
            initialValue: ShortcutRecorder(environment: environment, keyPath: keyPath, defaultValue: defaultValue))
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s) {
            Button {
                recorder.isRecording ? recorder.stop() : recorder.start()
            } label: {
                Text(recorder.isRecording ? "Type shortcut…" : recorder.current.displayString)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)
            .tint(recorder.isRecording ? .accentColor : nil)
            .help("Click, then press a new key combination. Press ⎋ to cancel.")
            .accessibilityLabel("\(label), \(recorder.current.displayString)")

            if recorder.current != recorder.defaultValue {
                Button("Reset") { recorder.reset() }
            }
        }
        .onDisappear { recorder.stop() }
    }
}
