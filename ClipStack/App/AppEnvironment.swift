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

    @ObservationIgnored let repository: ClipboardRepository
    @ObservationIgnored let monitor: ClipboardMonitor
    @ObservationIgnored let writer: PasteboardWriter
    @ObservationIgnored private let pasteboard: SystemPasteboard
    @ObservationIgnored private let coordinator: CaptureCoordinator
    @ObservationIgnored private let retention: RetentionService
    @ObservationIgnored let panelModel: PanelViewModel
    @ObservationIgnored let panel: PanelController
    @ObservationIgnored private lazy var settingsWindow = SettingsWindowController(environment: self)
    /// Demo mode (DEBUG): sample data in memory; the clipboard is never monitored.
    @ObservationIgnored let isDemo: Bool

    /// True when the process is hosting unit tests; services are not started then.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
    }

    init(
        settings: SettingsStore, repository: ClipboardRepository, storeStatus: ModelContainerFactory.StoreStatus,
        isDemo: Bool = false
    ) {
        let pasteboard = SystemPasteboard()
        let diagnostics = DiagnosticsCenter()
        diagnostics.storeStatus = storeStatus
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
        self.panelModel = panelModel
        self.panel = PanelController(model: panelModel, settings: settings)

        wire()
    }

    /// Builds the live environment with on-disk storage, falling back to in-memory storage
    /// (and reporting it in diagnostics) if the Application Support directory is unusable.
    static func makeLive() -> AppEnvironment {
        let settings = SettingsStore()
        do {
            let location = try StorageLocation.applicationSupport()
            let (container, status) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: location.storeURL)
            let repository = ClipboardRepository(
                container: container,
                blobs: try BlobStore(directory: location.blobsDirectory),
                thumbnails: try BlobStore(directory: location.thumbnailsDirectory),
                storeURL: location.storeURL)
            return AppEnvironment(settings: settings, repository: repository, storeStatus: status)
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
            if case .stored = result {
                history.scheduleRefresh()
                panelModel.historyDidChange(isVisible: panel.isVisible)
                retention.scheduleSoon()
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
        settings.onChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .pollingInterval:
                if monitor.isRunning { monitor.start(interval: settings.pollingInterval) }
            case .retention:
                retention.scheduleSoon()
            case .appearance:
                applyAppearance()
            case .monitoring, .capture, .menuBarIcon, .panel:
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
        }
        panel.prepare()
        Task {
            do {
                let normalized = try await repository.normalizePinOrder()
                if normalized > 0 { Log.storage.info("Assigned pin order to \(normalized, privacy: .public) items") }
            } catch {
                Log.storage.error("Pin order normalisation failed: \(String(describing: error), privacy: .public)")
            }
            do {
                let removed = try await repository.sweepOrphanedFiles()
                if removed > 0 { Log.storage.info("Removed \(removed, privacy: .public) orphaned files") }
            } catch {
                Log.storage.error("Orphan sweep failed: \(String(describing: error), privacy: .public)")
            }
            await history.refresh()
            await refreshStorageUsage()
        }
        Log.app.info("\(Brand.displayName, privacy: .public) \(Brand.version, privacy: .public) started")
    }

    func stop() {
        monitor.stop()
        retention.stop()
    }

    // MARK: Panel

    func togglePanel() {
        panel.toggle()
    }

    func showPanel() {
        panel.show()
    }

    /// Milestone 2: selecting an item copies it to the clipboard and closes the panel.
    /// Milestone 3 replaces this with automatic pasting into the previous application.
    func paste(_ item: ClipboardItemSummary, mode: PasteMode) {
        panel.hide()
        Task { await history.copyToClipboard(item.id, plainTextOnly: mode == .plainText) }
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

    func showSettings() {
        refreshAccessStatus()
        settingsWindow.show()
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

    func diagnosticsReport() -> String {
        diagnostics.report(
            settings: settings, monitorRunning: monitor.isRunning, interval: monitor.interval, access: accessStatus)
    }
}
