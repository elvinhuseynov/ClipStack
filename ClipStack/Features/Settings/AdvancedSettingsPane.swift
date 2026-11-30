import AppKit
import SwiftUI

struct AdvancedSettingsPane: View {
    @Bindable var settings: SettingsStore
    let environment: AppEnvironment
    @State private var copiedDiagnostics = false

    init(environment: AppEnvironment) {
        self.environment = environment
        self.settings = environment.settings
    }

    var body: some View {
        let diagnostics = environment.diagnostics

        Form {
            Section {
                Picker("Check clipboard every", selection: $settings.pollingInterval) {
                    ForEach(SettingsStore.pollingIntervalOptions, id: \.self) { interval in
                        Text(interval < 1 ? "\(Int(interval * 1000)) ms" : "\(interval.formatted()) s").tag(interval)
                    }
                }
            } header: {
                Text("Monitoring")
            } footer: {
                Text(
                    "macOS has no clipboard change notification, so \(Brand.displayName) checks a change counter. Each check is very cheap; longer intervals use slightly less energy but may miss copies made in quick succession."
                )
                .settingsFootnote()
            }

            Section("Storage") {
                if let usage = diagnostics.storageUsage {
                    InfoRow(title: "Items", value: "\(usage.itemCount.formatted()) (\(usage.pinnedCount.formatted()) pinned)")
                    InfoRow(title: "Database", value: Self.bytes(usage.databaseBytes))
                    InfoRow(title: "Large payloads", value: Self.bytes(usage.blobBytes))
                    InfoRow(title: "Thumbnails", value: Self.bytes(usage.thumbnailBytes))
                    InfoRow(title: "Total", value: Self.bytes(usage.totalBytes))
                } else {
                    Text("Calculating…").foregroundStyle(.secondary)
                }
            }

            Section {
                InfoRow(title: "Store", value: diagnostics.storeStatusDescription)
                InfoRow(title: "Encryption", value: diagnostics.encryptionStatus.description)
                if diagnostics.unreadableCount > 0 || diagnostics.lastStorageError != nil {
                    InfoRow(
                        title: "Storage problems",
                        value: "\(diagnostics.unreadableCount) unreadable"
                            + (diagnostics.lastStorageError.map { " · \($0)" } ?? ""))
                }
                InfoRow(title: "Captured this session", value: diagnostics.capturedCount.formatted())
                InfoRow(title: "Duplicates merged", value: diagnostics.duplicateCount.formatted())
                InfoRow(title: "Skipped", value: skippedSummary(diagnostics))
                InfoRow(
                    title: "Last panel open",
                    value: diagnostics.lastPanelOpenDuration.map { "\(DiagnosticsCenter.milliseconds($0)) ms" } ?? "—")
                InfoRow(
                    title: "Last capture",
                    value: diagnostics.lastCaptureAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "—")
                HStack {
                    Spacer()
                    Button(copiedDiagnostics ? "Copied" : "Copy Diagnostics") { copyDiagnostics() }
                    Button("Send Feedback…") { environment.sendFeedback() }
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Diagnostics contain counts and settings only — never clipboard content.").settingsFootnote()
            }

            Section {
                HStack {
                    Text("Restore every setting to its default value.")
                    Spacer()
                    Button("Reset Settings…") { confirmReset() }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { await environment.refreshStorageUsage() }
    }

    private func skippedSummary(_ diagnostics: DiagnosticsCenter) -> String {
        let total = diagnostics.skipCounts.values.reduce(0, +)
        guard total > 0 else { return "0" }
        let top = diagnostics.skipCounts.sorted { $0.value > $1.value }.prefix(2)
            .map { "\($0.key.displayName): \($0.value)" }
            .joined(separator: ", ")
        return "\(total) (\(top))"
    }

    private func copyDiagnostics() {
        // Diagnostics are written as plain text through the writer, so the copy is not recorded in history.
        let report = environment.diagnosticsReport()
        environment.writer.write([[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(report.utf8))]])
        copiedDiagnostics = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedDiagnostics = false
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset all settings?"
        alert.informativeText = "Clipboard history is not affected. Excluded applications return to the default list."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings.resetToDefaults()
    }

    private static func bytes(_ value: Int) -> String {
        Int64(value).formatted(.byteCount(style: .file))
    }
}
