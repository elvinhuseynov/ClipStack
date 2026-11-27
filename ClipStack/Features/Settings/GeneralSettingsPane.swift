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

            Section("Coming in Milestone 3") {
                LabeledContent("Global shortcut", value: "⌘⇧V")
                LabeledContent("Launch at login", value: "—")
                LabeledContent("Automatic paste", value: "—")
            }
            .foregroundStyle(.secondary)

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
    }
}

extension View {
    /// Footnote styling for Settings section footers.
    func settingsFootnote() -> some View {
        font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
