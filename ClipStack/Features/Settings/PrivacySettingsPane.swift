import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PrivacySettingsPane: View {
    @Bindable var settings: SettingsStore
    let environment: AppEnvironment
    @State private var selection = Set<String>()

    init(environment: AppEnvironment) {
        self.environment = environment
        self.settings = environment.settings
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Clipboard access") {
                    StatusBadge(text: environment.accessStatus.displayName, tone: accessTone)
                }
                if !environment.accessStatus.isHealthy {
                    Button("Open Privacy & Security Settings…") { environment.openPasteboardPrivacySettings() }
                }
            } header: {
                Text("Permission")
            } footer: {
                Text(accessExplanation).settingsFootnote()
            }

            Section {
                Toggle("Pause clipboard monitoring", isOn: $settings.isMonitoringPaused)
                Toggle("Skip text that looks sensitive", isOn: $settings.sensitiveDetectionEnabled)
                Toggle("Recognize text in images", isOn: $settings.recognizeText)
            } footer: {
                Text(
                    "Detects common secrets such as private keys, API tokens and card numbers before they are saved. Detection is heuristic and cannot recognise every kind of sensitive information. Content that password managers mark as concealed or transient is always skipped. Text recognition runs on this Mac (Vision) and makes text in screenshots searchable; recognised text that looks sensitive is not indexed."
                )
                .settingsFootnote()
            }

            Section {
                List(settings.excludedApplications, selection: $selection) { application in
                    HStack(spacing: DesignTokens.Spacing.s) {
                        AppIconView(bundleID: application.bundleID)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(application.name)
                            Text(application.bundleID).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(application.bundleID)
                }
                .frame(height: 170)
                .listStyle(.bordered(alternatesRowBackgrounds: true))

                HStack {
                    Menu {
                        ForEach(runningApplications, id: \.bundleID) { application in
                            Button(application.name) { settings.addExcludedApplication(application) }
                        }
                        Divider()
                        Button("Choose Application…") { chooseApplication() }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .fixedSize()
                    Button("Remove") {
                        settings.removeExcludedApplications(withIDs: selection)
                        selection.removeAll()
                    }
                    .disabled(selection.isEmpty)
                    Spacer()
                    Button("Restore Defaults") { settings.restoreDefaultExclusions() }
                }
            } header: {
                Text("Excluded applications")
            } footer: {
                Text("Nothing is captured while an excluded app is frontmost or declares itself as the source of a copy.")
                    .settingsFootnote()
            }

            Section {
                let diagnostics = environment.diagnostics
                HStack {
                    Text("Encryption")
                    Spacer()
                    StatusBadge(
                        text: diagnostics.encryptionStatus == .enabled ? "On" : "Off",
                        tone: diagnostics.encryptionStatus == .enabled ? .healthy : .warning)
                }
                if let pending = diagnostics.pendingEncryption, pending > 0 {
                    Text("Encrypting \(pending.formatted()) items saved before encryption was available…")
                        .foregroundStyle(.secondary)
                }
                if case .unavailable(let reason) = diagnostics.encryptionStatus {
                    Text(reason).foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "Copied content, images and thumbnails are encrypted on disk (AES-256-GCM) with a key kept in your login Keychain. Titles, previews and search text stay readable to \(Brand.displayName) so search stays fast; FileVault protects them, along with everything else on the disk."
                )
                .settingsFootnote()
            }

            Section {
                HStack {
                    Text("Delete all clipboard history from this Mac.")
                    Spacer()
                    Button("Clear History…", role: .destructive) { environment.confirmClearHistory() }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { environment.refreshAccessStatus() }
    }

    private var accessTone: StatusBadge.Tone {
        switch environment.accessStatus {
        case .allowed, .unrestricted: .healthy
        case .ask, .notDetermined: .warning
        case .denied: .critical
        }
    }

    private var accessExplanation: String {
        switch environment.accessStatus {
        case .allowed:
            "\(Brand.displayName) may read the clipboard to record history."
        case .unrestricted:
            "This version of macOS does not restrict clipboard access."
        case .notDetermined, .ask:
            "macOS asks before apps read the clipboard. To record history without prompts, set \(Brand.displayName) to “Allow” for pasting from other apps in System Settings › Privacy & Security."
        case .denied:
            "macOS is blocking \(Brand.displayName) from reading the clipboard, so nothing is recorded. Allow access in System Settings › Privacy & Security."
        }
    }

    private var runningApplications: [ExcludedApplication] {
        let excluded = Set(settings.excludedApplications.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { application -> ExcludedApplication? in
                guard let bundleID = application.bundleIdentifier, bundleID != Brand.bundleIdentifier,
                    !excluded.contains(bundleID)
                else { return nil }
                return ExcludedApplication(bundleID: bundleID, name: application.localizedName ?? bundleID)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            settings.addExcludedApplication(ExcludedApplication(bundleID: bundleID, name: name))
        }
    }
}
