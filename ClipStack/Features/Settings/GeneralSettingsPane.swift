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

            Section("Coming in later milestones") {
                LabeledContent("Global shortcut", value: "⌘⇧V — Milestone 3")
                LabeledContent("Launch at login", value: "Milestone 3")
                LabeledContent("Panel position & appearance", value: "Milestone 2")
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
