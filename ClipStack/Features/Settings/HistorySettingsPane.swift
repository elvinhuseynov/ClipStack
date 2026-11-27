import SwiftUI

struct HistorySettingsPane: View {
    @Bindable var settings: SettingsStore

    init(environment: AppEnvironment) {
        self.settings = environment.settings
    }

    var body: some View {
        Form {
            Section {
                Picker("Keep items for", selection: $settings.retention) {
                    ForEach(RetentionPeriod.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Maximum items", selection: $settings.maxItems) {
                    ForEach(Self.options(SettingsStore.maxItemsOptions, current: settings.maxItems), id: \.self) {
                        Text($0.formatted()).tag($0)
                    }
                }
                Picker("Maximum storage", selection: $settings.maxStorageMB) {
                    ForEach(Self.options(SettingsStore.maxStorageOptionsMB, current: settings.maxStorageMB), id: \.self) {
                        Text(Int64($0 * 1024 * 1024).formatted(.byteCount(style: .file))).tag($0)
                    }
                }
            } header: {
                Text("Retention")
            } footer: {
                Text("When a limit is reached, the oldest items are removed first.")
                    .settingsFootnote()
            }

            Section {
                Picker("When the same content is copied again", selection: $settings.duplicateHandling) {
                    ForEach(DuplicateHandling.allCases) { Text($0.displayName).tag($0) }
                }
            } footer: {
                Text(
                    "Pinned items are permanent: they never expire, do not count toward these limits and are kept when history is cleared. Duplicates are always merged into one item."
                )
                .settingsFootnote()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Includes a non-standard current value (e.g. from an older version) in the options.
    private static func options(_ options: [Int], current: Int) -> [Int] {
        options.contains(current) ? options : (options + [current]).sorted()
    }
}
