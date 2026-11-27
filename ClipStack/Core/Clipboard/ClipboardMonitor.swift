import AppKit

/// Watches a pasteboard for changes by polling `changeCount`.
///
/// macOS has no pasteboard change notification, so polling is the only option. Each tick reads
/// a single integer; content is read only after every metadata-based privacy check has passed:
///
/// 1. paused → skip
/// 2. change made by ClipStack itself → skip
/// 3. privacy marker types (concealed / transient / auto-generated) → skip, no data read
/// 4. excluded source application → skip, no content read
/// 5. read allow-listed representations (bounded by size) → `onSnapshot`
@MainActor
final class ClipboardMonitor {
    enum Event: Equatable, Sendable {
        case unchanged
        case skipped(SkipReason)
        case captured
    }

    var onSnapshot: ((PasteboardSnapshot) -> Void)?
    var onSkip: ((SkipReason) -> Void)?

    private let pasteboard: PasteboardProviding
    private let policy: @MainActor () -> CapturePolicy
    private let frontmostApplication: @MainActor () -> SourceApplication?
    private let applicationName: @MainActor (String) -> String?
    private let filter = PrivacyFilter()

    private(set) var lastChangeCount: Int
    private(set) var interval: TimeInterval = 0.5
    private var selfGeneratedChangeCounts: Set<Int> = []
    private var timer: Timer?

    var isRunning: Bool { timer != nil }

    init(
        pasteboard: PasteboardProviding,
        policy: @escaping @MainActor () -> CapturePolicy,
        frontmostApplication: @escaping @MainActor () -> SourceApplication? = ClipboardMonitor.systemFrontmostApplication,
        applicationName: @escaping @MainActor (String) -> String? = ClipboardMonitor.systemApplicationName
    ) {
        self.pasteboard = pasteboard
        self.policy = policy
        self.frontmostApplication = frontmostApplication
        self.applicationName = applicationName
        // Content already on the clipboard at launch is not captured.
        self.lastChangeCount = pasteboard.changeCount
    }

    // MARK: Lifecycle

    func start(interval: TimeInterval) {
        stop()
        self.interval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.poll() }
        }
        // Tolerance lets the system coalesce wake-ups, which matters for idle energy use.
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Log.monitor.info("Monitoring started, interval \(interval, privacy: .public)s")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Records a change count produced by ClipStack writing to the pasteboard, so it is not re-captured.
    func registerSelfGeneratedChange(_ changeCount: Int) {
        selfGeneratedChangeCounts.insert(changeCount)
        if selfGeneratedChangeCounts.count > 32 {
            selfGeneratedChangeCounts = Set(selfGeneratedChangeCounts.sorted().suffix(16))
        }
    }

    // MARK: Polling

    @discardableResult
    func poll() -> Event {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return .unchanged }
        lastChangeCount = changeCount

        let policy = policy()
        if policy.isPaused { return skip(.paused) }
        if selfGeneratedChangeCounts.remove(changeCount) != nil { return skip(.selfGenerated) }

        let itemTypes = pasteboard.itemTypes()
        let allTypes = Set(itemTypes.joined())
        if allTypes.isEmpty {
            return skip(pasteboard.accessStatus == .denied ? .accessDenied : .empty)
        }
        if allTypes.contains(PasteboardTypes.selfGenerated) { return skip(.selfGenerated) }
        if let reason = filter.evaluate(types: allTypes) { return skip(reason) }

        let frontmost = frontmostApplication()
        let declared = allTypes.contains(PasteboardTypes.source) ? declaredSource(itemTypes: itemTypes) : nil
        if let reason = filter.evaluate(
            sourceBundleIDs: [declared?.bundleID, frontmost?.bundleID], excluded: policy.excludedBundleIDs)
        {
            return skip(reason)
        }

        let result = readItems(itemTypes, maxBytes: policy.maxCaptureBytes)
        if result.tooLarge { return skip(.tooLarge) }
        guard !result.items.isEmpty else {
            return skip(pasteboard.accessStatus == .denied ? .accessDenied : .unsupported)
        }

        let snapshot = PasteboardSnapshot(
            changeCount: changeCount, items: result.items, source: declared ?? frontmost, capturedAt: Date())
        onSnapshot?(snapshot)
        return .captured
    }

    private func skip(_ reason: SkipReason) -> Event {
        Log.monitor.debug("Change skipped: \(reason.rawValue, privacy: .public)")
        onSkip?(reason)
        return .skipped(reason)
    }

    /// Reads only allow-listed representations.
    /// - File items keep only their file URL (files are referenced, not copied).
    /// - Text items keep every supported text representation (plain, RTF, RTFD, HTML, URL).
    /// - At most one image representation is kept per item, by preference (PNG, JPEG, TIFF).
    private func readItems(_ itemTypes: [[String]], maxBytes: Int) -> (items: [[PasteboardRepresentation]], tooLarge: Bool) {
        var items: [[PasteboardRepresentation]] = []
        var totalBytes = 0
        for (index, types) in itemTypes.enumerated() {
            let available = Set(types)
            var wanted: [String]
            if available.contains(PasteboardTypes.fileURL) {
                wanted = [PasteboardTypes.fileURL]
            } else {
                wanted = PasteboardTypes.textTypes.filter(available.contains)
                if let image = PasteboardTypes.imageTypesByPreference.first(where: available.contains) {
                    wanted.append(image)
                }
            }

            var representations: [PasteboardRepresentation] = []
            for type in wanted {
                guard let data = pasteboard.data(forType: type, itemIndex: index), !data.isEmpty else { continue }
                totalBytes += data.count
                if totalBytes > maxBytes { return ([], true) }
                representations.append(PasteboardRepresentation(type: type, data: data))
            }
            if !representations.isEmpty { items.append(representations) }
        }
        return (items, false)
    }

    private func declaredSource(itemTypes: [[String]]) -> SourceApplication? {
        guard let index = itemTypes.firstIndex(where: { $0.contains(PasteboardTypes.source) }),
            let data = pasteboard.data(forType: PasteboardTypes.source, itemIndex: index),
            let bundleID = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !bundleID.isEmpty, bundleID.count < 256
        else { return nil }
        return SourceApplication(bundleID: bundleID, name: applicationName(bundleID))
    }

    // MARK: System defaults

    static func systemFrontmostApplication() -> SourceApplication? {
        guard let application = NSWorkspace.shared.frontmostApplication else { return nil }
        return SourceApplication(bundleID: application.bundleIdentifier, name: application.localizedName)
    }

    static func systemApplicationName(bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
