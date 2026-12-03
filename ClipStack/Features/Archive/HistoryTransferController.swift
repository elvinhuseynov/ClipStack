import AppKit
import UniformTypeIdentifiers

/// Export and import of history (Settings › History). All dialogs are standard AppKit panels and alerts.
///
/// Export asks what to include and for an optional password, then writes a `.clipstack` file readable
/// only by the user (0600). Import reads one, asks for its password if needed, shows what it contains,
/// and merges it into history without deleting anything.
@MainActor
final class HistoryTransferController {
    struct ExportOptions {
        var scope: HistoryArchive.Scope
        var password: String?
    }

    /// Called after a successful import, so the app can refresh its views.
    var onImported: ((ImportSummary) -> Void)?
    var showToast: ((String, String) -> Void)?

    private let repository: ClipboardRepository
    private let settings: SettingsStore
    private(set) var isBusy = false

    init(repository: ClipboardRepository, settings: SettingsStore) {
        self.repository = repository
        self.settings = settings
    }

    // MARK: Export

    func export() {
        guard !isBusy else { return }
        NSApp.activate()
        // Cancelling the save panel goes back to the options, with what was entered kept.
        let form = ExportOptionsForm()
        var choice: (options: ExportOptions, url: URL)?
        while choice == nil {
            guard let options = askExportOptions(form) else { return }
            if let url = askDestination(for: options) { choice = (options, url) }
        }
        guard let (options, url) = choice else { return }

        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (archive, unreadable) = try await repository.exportArchive(scope: options.scope, appVersion: Brand.version)
                let data = try await Self.encode(archive, password: options.password)
                try data.write(to: url, options: .atomic)
                // Clipboard history is personal: only this user can read the file.
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                Log.storage.info(
                    "Exported \(archive.items.count, privacy: .public) items, \(data.count, privacy: .public) bytes, encrypted: \(options.password != nil, privacy: .public)"
                )
                let noun = archive.items.count == 1 ? "item" : "items"
                showToast?("Exported \(archive.items.count.formatted()) \(noun)", "square.and.arrow.up")
                if unreadable > 0 {
                    inform(
                        "Some items were not exported",
                        "The stored data of \(Self.count(unreadable, "item", "items")) couldn't be read, so "
                            + "\(unreadable == 1 ? "it was" : "they were") left out. Everything else was exported.")
                }
            } catch {
                Log.storage.error("Export failed: \(String(describing: error), privacy: .public)")
                inform("Export failed", "The file couldn't be written. Check that there's enough space and try another folder.")
            }
        }
    }

    @concurrent
    private nonisolated static func encode(_ archive: HistoryArchive, password: String?) async throws -> Data {
        try HistoryArchiveFile.encode(archive, password: password)
    }

    private func askDestination(for options: ExportOptions) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [HistoryArchiveFile.contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let date = Date().formatted(.iso8601.year().month().day())
        let name = options.scope == .everything ? "History" : "Pins and Collections"
        panel.nameFieldStringValue = "\(Brand.displayName) \(name) \(date).\(HistoryArchiveFile.fileExtension)"
        panel.message = options.password == nil ? "This file is not encrypted. Keep it somewhere private." : ""
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// What to include and an optional password. Re-asks until the input is valid or the user cancels.
    private func askExportOptions(_ form: ExportOptionsForm) -> ExportOptions? {
        var problem: String?
        while true {
            let alert = NSAlert()
            alert.messageText = "Export clipboard history"
            alert.informativeText =
                problem
                ?? "Creates a file you can import on another Mac or keep as a backup. Pins, titles, snippets and collections are included."
            alert.accessoryView = form.view
            alert.addButton(withTitle: "Export…")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = form.firstEmptyField
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }

            guard form.encrypt.state == .on else { return ExportOptions(scope: form.scope, password: nil) }
            let password = form.password.stringValue
            if password.count < HistoryArchiveFile.minimumPasswordLength {
                problem = "⚠︎ Use a password with at least \(HistoryArchiveFile.minimumPasswordLength) characters."
                form.password.stringValue = ""
                form.confirmation.stringValue = ""
            } else if password != form.confirmation.stringValue {
                problem = "⚠︎ The passwords don't match. Type the password again to confirm it."
                form.confirmation.stringValue = ""
            } else {
                return ExportOptions(scope: form.scope, password: password)
            }
        }
    }

    // MARK: Import

    func importArchive() {
        guard !isBusy else { return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [HistoryArchiveFile.contentType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a \(Brand.displayName) export (.\(HistoryArchiveFile.fileExtension))"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isBusy = true
        Task {
            defer { isBusy = false }
            guard let archive = await readArchive(at: url), confirmImport(archive) else { return }
            do {
                let summary = try await repository.importArchive(archive)
                Log.storage.info(
                    "Imported \(summary.inserted, privacy: .public) new, \(summary.merged, privacy: .public) merged, \(summary.skipped, privacy: .public) skipped"
                )
                onImported?(summary)
                inform("Import complete", Self.describe(summary))
            } catch {
                Log.storage.error("Import failed: \(String(describing: error), privacy: .public)")
                inform(
                    "Import failed",
                    "Items imported before the problem were kept; nothing else changed. "
                        + "Check that there's enough disk space and try again.")
            }
        }
    }

    /// Reads and decodes the file, asking for its password (again, after a wrong one) when needed.
    private func readArchive(at url: URL) async -> HistoryArchive? {
        let data: Data
        let encrypted: Bool
        do {
            data = try await Self.read(url)
            encrypted = try HistoryArchiveFile.isEncrypted(data)
        } catch {
            report(error)
            return nil
        }
        var problem: String?
        while true {
            var password: String?
            if encrypted {
                guard let entered = askPassword(problem: problem) else { return nil }
                password = entered
            }
            do {
                return try await Self.decode(data, password: password)
            } catch HistoryArchiveFile.FileError.wrongPassword {
                problem = "⚠︎ That password is wrong, or the file is damaged. Try again."
            } catch {
                report(error)
                return nil
            }
        }
    }

    @concurrent
    private nonisolated static func read(_ url: URL) async throws -> Data {
        try Data(contentsOf: url, options: .mappedIfSafe)
    }

    @concurrent
    private nonisolated static func decode(_ data: Data, password: String?) async throws -> HistoryArchive {
        try HistoryArchiveFile.decode(data, password: password)
    }

    private func askPassword(problem: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = "Enter the export's password"
        alert.informativeText = problem ?? "This file is encrypted."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "Password"
        field.setAccessibilityLabel("Password")
        alert.accessoryView = field
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private func confirmImport(_ archive: HistoryArchive) -> Bool {
        let count = archive.items.count
        let alert = NSAlert()
        alert.messageText = "Import \(count.formatted()) \(count == 1 ? "item" : "items")?"
        var details: [String] = []
        if archive.pinnedCount > 0 { details.append("\(archive.pinnedCount) pinned") }
        if archive.snippetCount > 0 { details.append(Self.count(archive.snippetCount, "snippet", "snippets")) }
        if !archive.collections.isEmpty {
            details.append(Self.count(archive.collections.count, "collection", "collections"))
        }
        var text = "Exported \(archive.exportedAt.formatted(date: .long, time: .shortened))"
        if !details.isEmpty { text += ", with \(details.joined(separator: ", "))" }
        text += ".\n\nThe items are added to your history. Nothing is deleted; items you already have are merged."
        let expiring = archive.expiringCount(maxAge: settings.retention.maxAge)
        if expiring > 0 {
            text +=
                "\n\n\(expiring) unpinned \(expiring == 1 ? "item is" : "items are") older than your history setting (\(settings.retention.displayName)) and will be removed shortly after importing. To keep them, change Settings › History › Keep items for first."
        }
        alert.informativeText = text
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    nonisolated static func describe(_ summary: ImportSummary) -> String {
        var lines = ["\(summary.inserted.formatted()) new \(summary.inserted == 1 ? "item" : "items") added."]
        if summary.merged > 0 {
            lines.append("\(summary.merged.formatted()) already in your history; their pins, titles and collections were merged.")
        }
        if summary.pinned > 0 { lines.append("\(summary.pinned) \(summary.pinned == 1 ? "item" : "items") pinned.") }
        if summary.collectionsCreated > 0 {
            lines.append("\(count(summary.collectionsCreated, "collection", "collections")) created.")
        }
        if summary.skipped > 0 {
            let verb = summary.skipped == 1 ? "was" : "were"
            lines.append("\(count(summary.skipped, "item", "items")) couldn't be read and \(verb) skipped.")
        }
        return lines.joined(separator: "\n")
    }

    /// "1 item", "3 items".
    private nonisolated static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(value.formatted()) \(value == 1 ? singular : plural)"
    }

    private func report(_ error: Error) {
        let message: String
        switch error {
        case HistoryArchiveFile.FileError.notAnArchive: message = "This file isn't a \(Brand.displayName) export."
        case HistoryArchiveFile.FileError.unsupportedVersion:
            let app = Brand.displayName
            message = "This file was made by a newer version of \(app). Update \(app), then import it."
        case HistoryArchiveFile.FileError.damaged: message = "The file is damaged or incomplete."
        default: message = "The file couldn't be read."
        }
        inform("Can't import this file", message)
    }

    private func inform(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}

/// The export dialog's controls: scope, the encryption switch and the password fields.
@MainActor
final class ExportOptionsForm: NSObject, NSTextFieldDelegate {
    let view: NSView
    let scopePopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let encrypt = NSButton(checkboxWithTitle: "Encrypt with a password", target: nil, action: nil)
    let password = NSSecureTextField()
    let confirmation = NSSecureTextField()
    private let note = NSTextField(wrappingLabelWithString: "")

    var scope: HistoryArchive.Scope { scopePopUp.indexOfSelectedItem == 1 ? .permanentOnly : .everything }

    /// Where typing should start when the dialog (re)appears.
    var firstEmptyField: NSView? {
        guard encrypt.state == .on else { return nil }
        return password.stringValue.isEmpty || !confirmation.stringValue.isEmpty ? password : confirmation
    }

    override init() {
        let width: CGFloat = 300
        scopePopUp.addItems(withTitles: ["All history", "Only pinned items, snippets and collections"])
        scopePopUp.setAccessibilityLabel("Include")
        encrypt.state = .on
        password.placeholderString = "Password (at least \(HistoryArchiveFile.minimumPasswordLength) characters)"
        password.setAccessibilityLabel("Password")
        confirmation.placeholderString = "Confirm password"
        confirmation.setAccessibilityLabel("Confirm password")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = width

        let stack = NSStackView(views: [scopePopUp, encrypt, password, confirmation, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(12, after: scopePopUp)
        for field in [scopePopUp, password, confirmation, note] {
            field.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        view = stack
        super.init()
        encrypt.target = self
        encrypt.action = #selector(encryptionChanged)
        password.delegate = self
        update()
    }

    /// Return in the password field moves to the confirmation instead of pressing Export… with it empty.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)), control === password,
            confirmation.stringValue.isEmpty
        else { return false }
        control.window?.makeFirstResponder(confirmation)
        return true
    }

    @objc private func encryptionChanged() {
        update()
    }

    private func update() {
        let on = encrypt.state == .on
        password.isEnabled = on
        confirmation.isEnabled = on
        note.stringValue =
            on
            ? "Without the password the file can't be opened. It can't be recovered if you forget it."
            : "Without a password, anyone who gets the file can read everything in it."
        view.layoutSubtreeIfNeeded()
        view.setFrameSize(view.fittingSize)
    }
}
