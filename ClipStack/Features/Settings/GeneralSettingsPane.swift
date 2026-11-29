import SwiftUI

struct GeneralSettingsPane: View {
    @Bindable var settings: SettingsStore
    let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        self.settings = environment.settings
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show menu bar icon", isOn: $settings.showMenuBarIcon)
            } footer: {
                Text("When the icon is hidden, open \(Brand.displayName) again from Finder or Spotlight to show these settings.")
                    .settingsFootnote()
            }

            Section("Clipboard panel") {
                Picker("Position", selection: $settings.panelPosition) {
                    ForEach(PanelPosition.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearancePreference.allCases) { Text($0.displayName).tag($0) }
                }
                LabeledContent("Open the panel") {
                    Button("Open Now") { environment.showPanel() }
                }
            }

            Section {
                LabeledContent("Open clipboard panel") {
                    ShortcutRecorderView(environment: environment)
                }
                if let error = environment.hotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DesignTokens.Palette.critical)
                }
                LabeledContent("Paste next queued item") {
                    ShortcutRecorderView(
                        environment: environment, keyPath: \.queueHotkey, defaultValue: .queueNextDefault,
                        label: "Paste queue shortcut")
                }
                if let error = environment.queueHotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DesignTokens.Palette.critical)
                }
            } header: {
                Text("Keyboard shortcut")
            } footer: {
                Text(
                    "Both work in every app. The paste-queue shortcut is only active while a queue is waiting (queue items in the panel with ⌥⏎). Click a shortcut, then press a new combination that includes ⌘, ⌥ or ⌃."
                )
                .settingsFootnote()
            }

            Section {
                Toggle("Paste automatically into the app you were using", isOn: $settings.autoPaste)
                LabeledContent("Accessibility permission") {
                    HStack(spacing: DesignTokens.Spacing.s) {
                        StatusBadge(
                            text: environment.accessibilityTrusted ? "Allowed" : "Not allowed",
                            tone: environment.accessibilityTrusted ? .healthy : (settings.autoPaste ? .warning : .neutral))
                        if !environment.accessibilityTrusted {
                            Button("Allow…") {
                                AccessibilityPermission.requestWithPrompt()
                                AccessibilityPermission.openSettings()
                            }
                        }
                    }
                }
            } header: {
                Text("Pasting")
            } footer: {
                Text(
                    "Automatic paste sends ⌘V to the app you were using, which macOS only allows with Accessibility permission. Without it, \(Brand.displayName) copies the item and you press ⌘V yourself. Password fields block automatic paste."
                )
                .settingsFootnote()
            }

            Section("Startup") {
                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { [.enabled, .requiresApproval].contains(environment.launchAtLoginStatus) },
                        set: { environment.setLaunchAtLogin($0) }))
                if environment.launchAtLoginStatus == .requiresApproval {
                    HStack {
                        Text("Approve \(Brand.displayName) in System Settings › Login Items.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items…") { LaunchAtLogin.openLoginItemsSettings() }
                    }
                }
            }

            Section {
                Toggle("Developer tools", isOn: $settings.developerToolsEnabled)
                if settings.developerToolsEnabled {
                    HStack {
                        Text("JSON, compare, regex, and a library of commands, SQL and prompts.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open…") { environment.showDevTools() }
                    }
                }
            } footer: {
                Text(
                    "Adds Developer Tools to the menu bar menu and two panel shortcuts: ⌘T inspects the selected item, ⌘D compares two selected items."
                )
                .settingsFootnote()
            }

            Section {
                InfoRow(title: "Version", value: Brand.version)
            } footer: {
                Text("\(Brand.displayName) works entirely offline. Clipboard history never leaves this Mac.")
                    .settingsFootnote()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { environment.refreshSystemStatus() }
        // Pick up permission changes made in System Settings when the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            environment.refreshSystemStatus()
        }
    }
}

extension View {
    /// Footnote styling for Settings section footers.
    func settingsFootnote() -> some View {
        font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
