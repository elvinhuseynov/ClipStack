import AppKit
import SwiftUI

/// Settings › Screen Text: opt-in capture of text from any area of the screen.
struct ScreenTextSettingsPane: View {
    @Bindable var settings: SettingsStore
    let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        self.settings = environment.settings
    }

    var body: some View {
        Form {
            Section {
                Toggle("Capture text from anywhere on screen", isOn: $settings.screenTextEnabled)
            } footer: {
                Text(
                    "Press a shortcut and drag over text anywhere — in images, videos, PDFs or apps that don't let you select it. The text is copied and added to your history."
                )
                .settingsFootnote()
            }

            if settings.screenTextEnabled {
                Section {
                    LabeledContent("Capture text") {
                        ShortcutRecorderView(
                            environment: environment, keyPath: \.screenTextHotkey, defaultValue: .screenTextDefault,
                            label: "Screen text shortcut")
                    }
                    if let error = environment.screenTextHotkeyError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DesignTokens.Palette.critical)
                    }
                    LabeledContent("Try it") {
                        Button("Capture Text…") { environment.captureScreenText() }
                    }
                } header: {
                    Text("Shortcut")
                } footer: {
                    Text("Works in every app. Press Esc, or click without dragging, to cancel.").settingsFootnote()
                }

                Section {
                    LabeledContent("Screen Recording") {
                        HStack(spacing: DesignTokens.Spacing.s) {
                            StatusBadge(
                                text: environment.screenRecordingAllowed ? "Allowed" : "Not allowed",
                                tone: environment.screenRecordingAllowed ? .healthy : .warning)
                            if !environment.screenRecordingAllowed {
                                Button("Allow…") { environment.openScreenRecordingSettings() }
                            }
                        }
                    }
                } header: {
                    Text("Permission")
                } footer: {
                    Text(
                        "macOS requires Screen Recording permission to read other apps' windows. \(Brand.displayName) reads only the area you select, when you select it. Text is recognised on this Mac and the image is never stored. If you've just allowed access, quit and reopen \(Brand.displayName)."
                    )
                    .settingsFootnote()
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { environment.refreshSystemStatus() }
        // Pick up a permission granted in System Settings when the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            environment.refreshSystemStatus()
        }
    }
}
