import AppKit
import Observation
import SwiftData

/// Composition root: creates and wires the application's services.
@MainActor
@Observable
final class AppEnvironment {
    let settings: SettingsStore
    let diagnostics: DiagnosticsCenter
    let history: HistoryStore
    private(set) var accessStatus: PasteboardAccessStatus
    /// Accessibility trust (needed for automatic paste). Refreshed by `refreshSystemStatus()`.
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted
    private(set) var launchAtLoginStatus = LaunchAtLogin.status
    /// Why the global shortcut could not be registered, if it could not.
    private(set) var hotkeyError: String?
    /// Why the paste-queue shortcut could not be registered, if it could not.
    private(set) var queueHotkeyError: String?
    /// Why the screen text shortcut could not be registered, if it could not.
    private(set) var screenTextHotkeyError: String?
    /// Screen Recording permission (screen text capture). Refreshed by `refreshSystemStatus()`.
    private(set) var screenRecordingAllowed = ScreenCapturePermission.isGranted
    let queue = PasteQueue()

    @ObservationIgnored let repository: ClipboardRepository
    @ObservationIgnored let monitor: ClipboardMonitor
    @ObservationIgnored let writer: PasteboardWriter
    @ObservationIgnored private let pasteboard: SystemPasteboard
    @ObservationIgnored private let coordinator: CaptureCoordinator
    @ObservationIgnored private let retention: RetentionService
    @ObservationIgnored let panelModel: PanelViewModel
    @ObservationIgnored let panel: PanelController
    @ObservationIgnored let hotkeys = HotkeyService()
    @ObservationIgnored let pasteService: PasteService
    @ObservationIgnored private let toast = ToastPresenter()
    @ObservationIgnored let recognition: RecognitionScheduler
    @ObservationIgnored let power = PowerEvents()
    @ObservationIgnored private lazy var snippetEditor = SnippetEditorController()
    @ObservationIgnored private let regionSelector = RegionSelectionController()
    @ObservationIgnored private lazy var transfer: HistoryTransferController = {
        let transfer = HistoryTransferController(repository: repository, settings: settings)
        transfer.showToast = { [weak self] message, symbol in self?.toast.show(message, symbol: symbol) }
        transfer.onImported = { [weak self] _ in self?.historyWasImported() }
        return transfer
    }()
    @ObservationIgnored let devToolsModel: DevToolsModel
    @ObservationIgnored private lazy var devTools = DevToolsWindowController(model: devToolsModel)
    @ObservationIgnored private lazy var settingsWindow = SettingsWindowController(environment: self)
    @ObservationIgnored private lazy var onboarding = OnboardingWindowController(environment: self)
    /// Demo mode (DEBUG): sample data in memory; the clipboard is never monitored.
    @ObservationIgnored let isDemo: Bool

    /// True when the process is hosting unit tests; services are not started then.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }

    init(
        settings: SettingsStore, repository: ClipboardRepository, storeStatus: ModelContainerFactory.StoreStatus,
        encryption: DiagnosticsCenter.EncryptionStatus = .notApplicable, isDemo: Bool = false
    ) {
        let pasteboard = SystemPasteboard()
        let diagnostics = DiagnosticsCenter()
        diagnostics.storeStatus = storeStatus
        diagnostics.encryptionStatus = encryption
        let monitor = ClipboardMonitor(pasteboard: pasteboard, policy: { settings.capturePolicy })
        let writer = PasteboardWriter(pasteboard: pasteboard, monitor: monitor)
        let coordinator = CaptureCoordinator(repository: repository)
        let history = HistoryStore(repository: repository, writer: writer)
        let retention = RetentionService(
            repository: repository, policy: { settings.retentionPolicy },
            onPass: { removed in
                diagnostics.recordRetention(removed: removed)
                if removed > 0 { history.scheduleRefresh() }
            })

        self.settings = settings
        self.diagnostics = diagnostics
        self.history = history
        self.repository = repository
        self.pasteboard = pasteboard
        self.monitor = monitor
        self.writer = writer
        self.coordinator = coordinator
        self.retention = retention
        self.accessStatus = pasteboard.accessStatus
        self.isDemo = isDemo
        let panelModel = PanelViewModel(repository: repository)
        panelModel.developerToolsEnabled = settings.developerToolsEnabled
        self.panelModel = panelModel
        self.devToolsModel = DevToolsModel(repository: repository)
        self.panel = PanelController(model: panelModel, settings: settings)
        self.pasteService = PasteService(writer: writer)
        self.recognition = RecognitionScheduler(
            repository: repository, isEnabled: { settings.recognizeText },
            detectSensitive: { settings.sensitiveDetectionEnabled })

        wire()
    }

    /// Builds the live environment with on-disk storage, falling back to in-memory storage
    /// (and reporting it in diagnostics) if the Application Support directory is unusable.
    static func makeLive() -> AppEnvironment {
        let settings = SettingsStore()
        do {
            let location = try StorageLocation.applicationSupport()
            let (container, status) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: location.storeURL)
            let (cipher, encryption) = loadCipher(from: KeychainKeyStore())
            let repository = ClipboardRepository(
                container: container,
                blobs: try BlobStore(directory: location.blobsDirectory),
                thumbnails: try BlobStore(directory: location.thumbnailsDirectory),
                storeURL: location.storeURL, cipher: cipher)
            return AppEnvironment(settings: settings, repository: repository, storeStatus: status, encryption: encryption)
        } catch {
            Log.storage.fault("Persistent storage unavailable, using memory: \(String(describing: error), privacy: .public)")
            do {
                let temporary = FileManager.default.temporaryDirectory.appending(
                    path: "\(Brand.bundleIdentifier)-\(UUID().uuidString)")
                let repository = ClipboardRepository(
                    container: try ModelContainerFactory.makeInMemoryContainer(),
                    blobs: try BlobStore(directory: temporary.appending(path: "Blobs")),
                    thumbnails: try BlobStore(directory: temporary.appending(path: "Thumbnails")),
                    storeURL: nil)
                return AppEnvironment(settings: settings, repository: repository, storeStatus: .inMemory)
            } catch {
                fatalError("Unable to create any storage: \(error)")
            }
        }
    }

    /// The payload cipher, or why there is none. Without a key ClipStack keeps working and stores
    /// new payloads unencrypted; Settings › Privacy shows the reason.
    static func loadCipher(from keys: StorageKeyProviding) -> (PayloadCipher?, DiagnosticsCenter.EncryptionStatus) {
        do {
            return (PayloadCipher(masterKey: try keys.loadOrCreateKey()), .enabled)
        } catch {
            Log.storage.error("Encryption key unavailable: \(String(describing: error), privacy: .public)")
            return (nil, .unavailable(String(describing: error)))
        }
    }

    private func wire() {
        monitor.onSnapshot = { [weak self] snapshot in
            guard let self else { return }
            coordinator.handle(snapshot, policy: settings.capturePolicy)
        }
        monitor.onSkip = { [weak self] reason in
            guard let self else { return }
            diagnostics.recordSkip(reason)
            refreshAccessStatus()
        }
        coordinator.onResult = { [weak self] result in
            guard let self else { return }
            diagnostics.record(result)
            refreshAccessStatus()
            if case .stored(_, let kind) = result {
                history.scheduleRefresh()
                panelModel.historyDidChange(isVisible: panel.isVisible)
                retention.scheduleSoon()
                if kind == .image { recognition.schedule() }
            }
        }
        panelModel.onPaste = { [weak self] item, mode in
            self?.paste(item, mode: mode)
        }
        panelModel.onOpenSettings = { [weak self] in
            self?.panel.hide()
            self?.showSettings()
        }
        panelModel.onHistoryChanged = { [weak self] in
            self?.history.scheduleRefresh()
        }
        panel.onShown = { [weak self] duration in
            self?.diagnostics.recordPanelOpen(duration)
        }
        hotkeys.onPressed = { [weak self] slot in
            switch slot {
            case .panel: self?.togglePanel()
            case .queueNext: self?.pasteNextInQueue()
            case .screenText: self?.captureScreenText()
            }
        }
        queue.onChange = { [weak self] in
            self?.updateQueueHotkey()
        }
        panelModel.onPasteMultiple = { [weak self] items, mode in
            self?.pasteMultiple(items, mode: mode)
        }
        panelModel.onQueue = { [weak self] items, startNow in
            self?.enqueue(items, startNow: startNow)
        }
        panelModel.onCopyImageText = { [weak self] item in
            self?.copyImageText(item)
        }
        panelModel.onNewSnippet = { [weak self] in
            self?.newSnippet()
        }
        panelModel.onEdit = { [weak self] item in
            self?.edit(item)
        }
        panelModel.onInspect = { [weak self] item in
            self?.inspect(item)
        }
        panelModel.onCompare = { [weak self] first, second in
            self?.compare(first, second)
        }
        devToolsModel.onCopy = { [weak self] text, message in
            self?.copyText(text, message: message)
        }
        devToolsModel.onEdit = { [weak self] item in
            self?.edit(item)
        }
        devToolsModel.onNewSnippet = { [weak self] category, text in
            self?.newSnippet(category: category, text: text)
        }
        panel.onCopyRecognizedText = { [weak self] text in
            self?.copyText(text, message: "Recognized text copied")
        }
        recognition.onRecognized = { [weak self] in
            guard let self else { return }
            panelModel.historyDidChange(isVisible: panel.isVisible)
        }
        power.onSleep = { [weak self] in
            self?.prepareForSleep()
        }
        power.onWake = { [weak self] in
            self?.resumeAfterWake()
        }
        settings.onChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .pollingInterval:
                if monitor.isRunning { monitor.start(interval: settings.pollingInterval) }
            case .retention:
                retention.scheduleSoon()
            case .appearance:
                applyAppearance()
            case .hotkey:
                registerHotkey()
            case .recognition:
                if settings.recognizeText { recognition.schedule() } else { recognition.cancel() }
            case .screenText:
                registerHotkey()
                if settings.screenTextEnabled, !ScreenCapturePermission.isGranted {
                    // Asked when the user turns the feature on, so the prompt has context.
                    ScreenCapturePermission.request()
                }
                refreshSystemStatus()
            case .developerTools:
                panelModel.developerToolsEnabled = settings.developerToolsEnabled
            case .monitoring, .capture, .menuBarIcon, .panel, .paste:
                break
            }
        }
    }

    // MARK: Lifecycle

    func start() {
        applyAppearance()
        if !isDemo {
            monitor.start(interval: settings.pollingInterval)
            retention.start()
            registerHotkey()
            power.start()
        }
        panel.prepare()
        Task {
            do {
                let fixed = try await repository.performMaintenance()
                if fixed > 0 { Log.storage.info("Maintenance updated \(fixed, privacy: .public) items") }
            } catch {
                Log.storage.error("Maintenance failed: \(String(describing: error), privacy: .public)")
            }
            await encryptExistingHistory()
            do {
                let removed = try await repository.sweepOrphanedFiles()
                if removed > 0 { Log.storage.info("Removed \(removed, privacy: .public) orphaned files") }
            } catch {
                Log.storage.error("Orphan sweep failed: \(String(describing: error), privacy: .public)")
            }
            await history.refresh()
            await refreshStorageUsage()
            if !isDemo {
                recognition.schedule()
                showOnboardingIfNeeded()
            }
        }
        Log.app.info("\(Brand.displayName, privacy: .public) \(Brand.version, privacy: .public) started")
    }

    /// Encrypts payloads stored before encryption existed (or while the key was unavailable).
    /// Runs in the background in small batches; capture keeps working meanwhile.
    private func encryptExistingHistory() async {
        guard repository.encryptsPayloads else { return }
        do {
            let pending = try await repository.pendingEncryptionCount()
            diagnostics.pendingEncryption = pending
            guard pending > 0 else { return }
            let start = ContinuousClock.now
            let encrypted = try await repository.encryptPendingPayloads()
            diagnostics.pendingEncryption = try await repository.pendingEncryptionCount()
            Log.storage.info(
                "Encrypted \(encrypted, privacy: .public) existing payloads in \(DiagnosticsCenter.milliseconds(ContinuousClock.now - start), privacy: .public) ms"
            )
        } catch {
            diagnostics.recordStorageError(error)
            Log.storage.error("Encrypting existing history failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Welcome guide

    func showOnboarding() {
        panel.hide()
        onboarding.show()
    }

    /// First launch only. People who already have history (upgrading from an earlier build) know the app.
    private func showOnboardingIfNeeded() {
        guard !settings.hasCompletedOnboarding else { return }
        guard history.totalCount == 0 else {
            settings.hasCompletedOnboarding = true
            return
        }
        showOnboarding()
    }

    // MARK: Sleep and wake

    /// Before sleep: no polling or recognition while asleep, and the panel is not left open.
    func prepareForSleep() {
        monitor.stop()
        recognition.cancel()
        regionSelector.cancel()
        panel.hide()
    }

    /// After wake: resume, check the clipboard once immediately, and catch up on retention and OCR.
    func resumeAfterWake() {
        guard !isDemo else { return }
        monitor.start(interval: settings.pollingInterval)
        monitor.poll()
        retention.scheduleSoon()
        if settings.recognizeText { recognition.schedule() }
    }

    func stop() {
        power.stop()
        monitor.stop()
        retention.stop()
        hotkeys.unregisterAll()
        recognition.cancel()
    }

    // MARK: Panel

    func togglePanel() {
        panel.toggle()
    }

    func showPanel() {
        panel.show()
    }

    /// Puts the item on the clipboard and pastes it into the app that was active when the panel
    /// opened. Falls back to copy-only (with a short explanation) when pasting is not possible.
    func paste(_ item: ClipboardItemSummary, mode: PasteMode) {
        let target = panel.targetApplication.map(ApplicationPasteTarget.init)
        panel.hide()
        Task {
            let outcome: PasteService.Outcome
            do {
                var items = try await repository.pasteboardItems(for: item.id)
                if mode == .plainText, item.kind == .image {
                    // An image has no plain text of its own: paste the text recognised in it.
                    guard let text = try await ImageTextReader.text(of: item.id, repository: repository) else {
                        toast.show("No text found in this image", symbol: "text.viewfinder")
                        return
                    }
                    items = [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]]
                }
                outcome = await pasteService.paste(
                    items, plainText: mode == .plainText, target: target, autoPaste: settings.autoPaste)
            } catch {
                Log.app.error("Paste failed to load item: \(String(describing: error), privacy: .public)")
                reportUnreadable(error)
                return
            }
            if outcome != .failed {
                try? await repository.touch(id: item.id)
                history.scheduleRefresh()
            }
            handle(outcome)
        }
    }

    /// An item could not be loaded: explain why without showing content, and count it in diagnostics.
    private func reportUnreadable(_ error: Error) {
        let unreadable = error is ClipboardRepository.PayloadError
        diagnostics.recordStorageError(error, unreadable: unreadable)
        let message: String
        switch error {
        case ClipboardRepository.PayloadError.keyUnavailable:
            message = "Can't read this item: the encryption key is unavailable"
        case ClipboardRepository.PayloadError.damaged, ClipboardRepository.PayloadError.missing:
            message = "This item's stored data is damaged; delete it with ⌘⌫"
        default:
            message = "Couldn't load this item"
        }
        toast.show(message, symbol: "exclamationmark.triangle")
    }

    private func handle(_ outcome: PasteService.Outcome, note: String? = nil) {
        Log.app.info("Paste outcome: \(String(describing: outcome), privacy: .public)")
        if let message = outcome.toastMessage {
            let text = note.map { "\(message) (\($0))" } ?? message
            toast.show(text, symbol: outcome == .failed ? "exclamationmark.triangle" : "doc.on.clipboard")
        }
        // Ask for Accessibility automatically only once; afterwards the user can grant it from Settings.
        if outcome == .copiedOnly(.accessibilityNotGranted), !settings.hasPromptedForAccessibility {
            settings.hasPromptedForAccessibility = true
            AccessibilityPermission.requestWithPrompt()
        }
    }

    // MARK: Hotkey

    func registerHotkey() {
        guard !isDemo else { return }
        do {
            try hotkeys.register(settings.panelHotkey, for: .panel)
            hotkeyError = nil
        } catch {
            hotkeyError = error.message
            Log.app.error("Hotkey registration failed: \(error.message, privacy: .public)")
        }
        updateScreenTextHotkey()
        updateQueueHotkey()
    }

    /// The screen text shortcut is registered only while the feature is turned on.
    private func updateScreenTextHotkey() {
        guard !isDemo else { return }
        guard settings.screenTextEnabled else {
            hotkeys.unregister(.screenText)
            screenTextHotkeyError = nil
            return
        }
        do {
            try hotkeys.register(settings.screenTextHotkey, for: .screenText)
            screenTextHotkeyError = nil
        } catch {
            screenTextHotkeyError = error.message
            Log.app.error("Screen text hotkey registration failed: \(error.message, privacy: .public)")
        }
    }

    /// The queue shortcut is registered only while a queue is active, so it never blocks the
    /// combination for other apps the rest of the time.
    private func updateQueueHotkey() {
        guard !isDemo else { return }
        guard queue.isActive else {
            hotkeys.unregister(.queueNext)
            return
        }
        guard hotkeys.registered[.queueNext] != settings.queueHotkey else { return }
        do {
            try hotkeys.register(settings.queueHotkey, for: .queueNext)
            queueHotkeyError = nil
        } catch {
            queueHotkeyError = error.message
            Log.app.error("Queue hotkey registration failed: \(error.message, privacy: .public)")
        }
    }

    /// While the user records a new shortcut, existing ones must not fire.
    func suspendHotkey() {
        hotkeys.unregisterAll()
    }

    func resumeHotkey() {
        registerHotkey()
    }

    // MARK: Paste several items, paste queue

    /// Several selected items: text-based items are pasted together, one per line; a selection that
    /// includes images or files becomes a paste queue (the first item is pasted now).
    func pasteMultiple(_ items: [ClipboardItemSummary], mode: PasteMode) {
        guard items.contains(where: { !$0.kind.isTextual }) == false else {
            enqueue(items, startNow: true)
            return
        }
        let target = panel.targetApplication.map(ApplicationPasteTarget.init)
        panel.hide()
        Task {
            var texts: [String] = []
            for item in items {
                if let representations = try? await repository.pasteboardItems(for: item.id),
                    let text = ClipboardClassifier.plainText(from: representations)
                {
                    texts.append(text)
                }
            }
            let combined = [
                [PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(texts.joined(separator: "\n").utf8))]
            ]
            let outcome = await pasteService.paste(combined, plainText: true, target: target, autoPaste: settings.autoPaste)
            handle(outcome, note: outcome == .pasted ? nil : "\(items.count) items")
        }
    }

    /// Adds items to the paste queue. With `startNow`, replaces the queue and pastes the first item.
    func enqueue(_ items: [ClipboardItemSummary], startNow: Bool) {
        let entries = items.map(PasteQueue.Entry.init)
        if startNow {
            queue.start(entries)
            let target = panel.targetApplication.map(ApplicationPasteTarget.init)
            panel.hide()
            pasteNextInQueue(target: target)
        } else {
            queue.append(entries)
        }
    }

    /// Pastes the next queued item into the frontmost app (⌃⌘V by default).
    func pasteNextInQueue(target explicitTarget: PasteTarget? = nil) {
        guard let (entry, number, total) = queue.advance() else { return }
        let target: PasteTarget? =
            explicitTarget
            ?? NSWorkspace.shared.frontmostApplication.flatMap {
                $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : ApplicationPasteTarget(application: $0)
            }
        Task {
            let items: [[PasteboardRepresentation]]
            do {
                items = try await repository.pasteboardItems(for: entry.itemID)
            } catch ClipboardRepository.RepositoryError.itemNotFound {
                toast.show("Queued item \(number) no longer exists", symbol: "exclamationmark.triangle")
                return
            } catch {
                reportUnreadable(error)
                return
            }
            let outcome = await pasteService.paste(items, plainText: false, target: target, autoPaste: settings.autoPaste)
            let progress = "\(number) of \(total)"
            let hint = number < total ? " — \(settings.queueHotkey.displayString) for the next" : " — queue finished"
            if outcome == .pasted {
                toast.show("Pasted \(progress)\(hint)", symbol: "list.number")
            } else {
                handle(outcome, note: progress)
            }
        }
    }

    func clearQueue() {
        queue.clear()
    }

    // MARK: Snippets

    func newSnippet(category: SnippetCategory = .text, text: String? = nil) {
        // A snippet created from the panel while a collection is shown goes into that collection.
        let fromPanel = panel.isVisible
        panel.hide()
        Task {
            let collections = (try? await repository.collections()) ?? []
            var draft = SnippetDraft(text: text ?? "", category: category)
            if case .collection(let id) = panelModel.scope, fromPanel { draft.collectionID = id }
            snippetEditor.open(draft, collections: collections) { draft in
                await self.saveSnippet(draft)
            }
        }
    }

    func edit(_ item: ClipboardItemSummary) {
        panel.hide()
        Task {
            guard let detail = try? await repository.detail(id: item.id) else { return }
            let collections = (try? await repository.collections()) ?? []
            let draft = SnippetDraft(
                title: item.customTitle ?? "", text: detail.fullText ?? item.previewText, collectionID: nil,
                editingID: item.id, hadRichText: item.hasRichText, category: item.snippetCategory ?? .text,
                allowsCategory: item.isSnippet)
            snippetEditor.open(draft, collections: collections) { draft in
                await self.saveSnippet(draft)
            }
        }
    }

    /// Saves a snippet as a pinned item. Sensitive-content detection is not applied: the user typed it on purpose.
    func saveSnippet(_ draft: SnippetDraft) async -> Bool {
        let text = draft.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var policy = settings.capturePolicy
        policy.detectSensitiveContent = false
        policy.isPaused = false
        let snapshot = PasteboardSnapshot(
            changeCount: 0, items: [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]],
            source: SourceApplication(bundleID: Brand.bundleIdentifier, name: "Snippet"), capturedAt: Date())
        guard case .record(let record) = CaptureProcessor().process(snapshot, policy: policy) else {
            toast.show("Couldn't save the snippet", symbol: "exclamationmark.triangle")
            return false
        }
        do {
            try await repository.saveSnippet(
                record, title: draft.title, category: draft.category, collectionID: draft.collectionID,
                replacing: draft.editingID)
            history.scheduleRefresh()
            panelModel.historyDidChange(isVisible: panel.isVisible)
            devToolsModel.reloadLibrary()
            let noun = draft.category == .text ? "Snippet" : draft.category.displayName
            toast.show(draft.editingID == nil ? "\(noun) saved and pinned" : "Saved", symbol: "checkmark.circle")
            return true
        } catch {
            Log.storage.error("Saving snippet failed: \(String(describing: error), privacy: .public)")
            toast.show("Couldn't save the snippet", symbol: "exclamationmark.triangle")
            return false
        }
    }

    // MARK: Developer tools

    func showDevTools(tool: DevTool? = nil) {
        panel.hide()
        devTools.show(tool: tool)
    }

    func inspect(_ item: ClipboardItemSummary) {
        showDevTools(tool: .inspect)
        Task { await devToolsModel.inspect(item) }
    }

    func compare(_ first: ClipboardItemSummary, _ second: ClipboardItemSummary) {
        showDevTools(tool: .compare)
        Task { await devToolsModel.compare(first, second) }
    }

    /// Collections were created, renamed, reordered or deleted outside the panel (Settings).
    func collectionsDidChange() {
        history.scheduleRefresh()
        panelModel.historyDidChange(isVisible: panel.isVisible)
    }

    /// ⇧⌘C in the panel: copies the text in an image, recognising it now if necessary.
    func copyImageText(_ item: ClipboardItemSummary) {
        panel.hide()
        Task {
            do {
                guard let text = try await ImageTextReader.text(of: item.id, repository: repository) else {
                    toast.show("No text found in this image", symbol: "text.viewfinder")
                    return
                }
                copyText(text, message: Self.copiedTextMessage(text))
            } catch {
                reportUnreadable(error)
            }
        }
    }

    /// "Text copied", with the line count when there is more than one line.
    nonisolated static func copiedTextMessage(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).count
        return lines > 1 ? "Text copied (\(lines) lines)" : "Text copied"
    }

    /// Copies plain text (not recorded in history).
    func copyText(_ text: String, message: String) {
        writer.write([[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]])
        toast.show(message, symbol: "doc.on.clipboard")
    }

    // MARK: Export and import

    func exportHistory() {
        panel.hide()
        transfer.export()
    }

    func importHistory() {
        panel.hide()
        transfer.importArchive()
    }

    private func historyWasImported() {
        history.scheduleRefresh()
        panelModel.historyDidChange(isVisible: panel.isVisible)
        devToolsModel.reloadLibrary()
        retention.scheduleSoon()
        if settings.recognizeText { recognition.schedule() }
        Task { await refreshStorageUsage() }
    }

    // MARK: Screen text

    /// The screen text shortcut or menu item: drag over any area of the screen, and the text in it is
    /// copied and added to history. Offers to turn the feature on when it is off.
    func captureScreenText() {
        guard !isDemo, !regionSelector.isActive else { return }
        guard settings.screenTextEnabled else {
            offerScreenText()
            return
        }
        refreshSystemStatus()
        guard screenRecordingAllowed else {
            explainScreenRecording()
            return
        }
        panel.hide()
        regionSelector.begin { [weak self] region in
            guard let self, let region else { return }
            Task { await self.copyText(in: region) }
        }
    }

    private func copyText(in region: ScreenRegion) async {
        let start = ContinuousClock.now
        let text: String?
        do {
            let image = try await ScreenRegionCapturer.capture(region)
            text = await Self.recognizeScreenText(image)
        } catch ScreenRegionCapturer.CaptureError.permissionDenied {
            explainScreenRecording()
            return
        } catch {
            Log.capture.error("Screen capture failed: \(String(describing: error), privacy: .public)")
            toast.show("Couldn't capture the screen", symbol: "exclamationmark.triangle")
            return
        }
        Log.capture.info(
            "Screen text: \(text?.count ?? 0, privacy: .public) characters in \(DiagnosticsCenter.milliseconds(ContinuousClock.now - start), privacy: .public) ms"
        )
        guard let text else {
            toast.show("No text found in the selected area", symbol: "text.viewfinder")
            return
        }
        let items = [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]]
        writer.write(items)
        // Recorded like any copy (privacy checks included), unless monitoring is paused.
        if !settings.isMonitoringPaused {
            let snapshot = PasteboardSnapshot(
                changeCount: 0, items: items, source: SourceApplication(bundleID: Brand.bundleIdentifier, name: "Screen Text"),
                capturedAt: Date())
            coordinator.handle(snapshot, policy: settings.capturePolicy)
        }
        toast.show(Self.copiedTextMessage(text), symbol: "text.viewfinder")
    }

    @concurrent
    private nonisolated static func recognizeScreenText(_ image: CGImage) async -> String? {
        TextRecognizer.recognizeText(in: image)
    }

    /// Screen text capture is off: explain it and offer to turn it on (the permission prompt follows).
    private func offerScreenText() {
        let alert = NSAlert()
        alert.messageText = "Capture text from the screen?"
        alert.informativeText =
            "Press \(settings.screenTextHotkey.displayString) and drag over any part of the screen — an image, a video, a PDF or an app that doesn't let you select text — and \(Brand.displayName) copies the text in it.\n\nmacOS asks you to allow Screen Recording first. \(Brand.displayName) only reads the area you select, recognises the text on this Mac and never stores the image."
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings.screenTextEnabled = true
    }

    private func explainScreenRecording() {
        let alert = NSAlert()
        alert.messageText = "Allow Screen Recording"
        alert.informativeText =
            "To read text from the screen, turn on \(Brand.displayName) in System Settings › Privacy & Security › Screen & System Audio Recording. macOS may ask you to quit and reopen \(Brand.displayName) afterwards."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        openScreenRecordingSettings()
    }

    func openScreenRecordingSettings() {
        ScreenCapturePermission.request()  // lists ClipStack in System Settings
        ScreenCapturePermission.openSettings()
    }

    // MARK: System status

    func refreshSystemStatus() {
        let trusted = AccessibilityPermission.isTrusted
        if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
        let login = LaunchAtLogin.status
        if login != launchAtLoginStatus { launchAtLoginStatus = login }
        let screen = ScreenCapturePermission.isGranted
        if screen != screenRecordingAllowed { screenRecordingAllowed = screen }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
        } catch {
            Log.app.error("Launch at login change failed: \(String(describing: error), privacy: .public)")
            toast.show("Couldn't change Launch at Login", symbol: "exclamationmark.triangle")
        }
        refreshSystemStatus()
    }

    private func applyAppearance() {
        switch settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Actions

    func refreshAccessStatus() {
        let status = pasteboard.accessStatus
        if status != accessStatus { accessStatus = status }
    }

    func refreshStorageUsage() async {
        diagnostics.storageUsage = try? await repository.storageUsage()
    }

    func showSettings(tab: Int? = nil) {
        refreshAccessStatus()
        refreshSystemStatus()
        settingsWindow.show(tab: tab)
    }

    func confirmClearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText =
            "All items will be permanently deleted from this Mac. Pinned items are kept; unpin them first to delete them."
        alert.alertStyle = .warning
        let clear = alert.addButton(withTitle: "Clear History")
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            await history.clearHistory()
            await refreshStorageUsage()
        }
    }

    func openPasteboardPrivacySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return }
        }
    }

    /// Shows the diagnostics report (counts, settings and versions only) so the user can see exactly
    /// what they would share, then opens the feedback form in the browser. Nothing is sent by ClipStack.
    func sendFeedback() {
        let report = diagnosticsReport()
        let alert = NSAlert()
        alert.messageText = "Send feedback"
        alert.informativeText =
            "The feedback form opens in your browser. To help us reproduce a problem, you can copy the report below and paste it into the form. It contains counts, settings and versions — never clipboard content."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 170)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.string = report
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            text.setAccessibilityLabel("Diagnostics report")
        }
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Copy Report & Open Form")
        alert.addButton(withTitle: "Open Form")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            copyText(report, message: "Diagnostics copied — paste them into the form")
            NSWorkspace.shared.open(Brand.feedbackURL)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(Brand.feedbackURL)
        default:
            break
        }
    }

    func diagnosticsReport() -> String {
        diagnostics.report(
            settings: settings, monitorRunning: monitor.isRunning, interval: monitor.interval, access: accessStatus)
    }
}
