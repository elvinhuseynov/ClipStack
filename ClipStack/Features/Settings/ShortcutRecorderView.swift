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

    init(environment: AppEnvironment) {
        self.environment = environment
    }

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
        environment.settings.panelHotkey = .panelDefault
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
        environment.settings.panelHotkey = hotkey
        stop()
        return true
    }
}

struct ShortcutRecorderView: View {
    let environment: AppEnvironment
    @State private var recorder: ShortcutRecorder

    init(environment: AppEnvironment) {
        self.environment = environment
        _recorder = State(initialValue: ShortcutRecorder(environment: environment))
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s) {
            Button {
                recorder.isRecording ? recorder.stop() : recorder.start()
            } label: {
                Text(recorder.isRecording ? "Type shortcut…" : environment.settings.panelHotkey.displayString)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)
            .tint(recorder.isRecording ? .accentColor : nil)
            .help("Click, then press a new key combination. Press ⎋ to cancel.")
            .accessibilityLabel("Clipboard panel shortcut, \(environment.settings.panelHotkey.displayString)")

            if environment.settings.panelHotkey != .panelDefault {
                Button("Reset") { recorder.reset() }
            }
        }
        .onDisappear { recorder.stop() }
    }
}
