import Foundation
import Observation

/// In-memory counters for troubleshooting. Never contains clipboard content.
@MainActor
@Observable
final class DiagnosticsCenter {
    private(set) var launchedAt = Date()
    private(set) var capturedCount = 0
    private(set) var duplicateCount = 0
    private(set) var failedCount = 0
    private(set) var retentionRemovedCount = 0
    private(set) var skipCounts: [SkipReason: Int] = [:]
    private(set) var lastCaptureAt: Date?
    private(set) var lastSkipReason: SkipReason?
    /// Time from the open request until the panel was on screen, for the most recent open.
    private(set) var lastPanelOpenDuration: Duration?
    var storeStatus: ModelContainerFactory.StoreStatus = .normal
    var storageUsage: ClipboardRepository.StorageUsage?

    func record(_ result: CaptureCoordinator.Result) {
        switch result {
        case .stored(.inserted, _):
            capturedCount += 1
            lastCaptureAt = Date()
        case .stored(.updated, _):
            duplicateCount += 1
            lastCaptureAt = Date()
        case .skipped(let reason):
            recordSkip(reason)
        case .failed:
            failedCount += 1
        }
    }

    func recordSkip(_ reason: SkipReason) {
        skipCounts[reason, default: 0] += 1
        lastSkipReason = reason
    }

    func recordPanelOpen(_ duration: Duration) {
        lastPanelOpenDuration = duration
        Log.app.info("Panel opened in \(Self.milliseconds(duration), privacy: .public) ms")
    }

    static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1_000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    func recordRetention(removed: Int) {
        retentionRemovedCount += removed
    }

    var storeStatusDescription: String {
        switch storeStatus {
        case .normal: "Normal"
        case .inMemory: "In memory (not persisted)"
        case .recovered(let backup): "Recovered — previous store moved to \(backup)"
        }
    }

    /// Plain-text report suitable for bug reports. Contains no clipboard content.
    func report(settings: SettingsStore, monitorRunning: Bool, interval: TimeInterval, access: PasteboardAccessStatus) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var lines = [
            "\(Brand.displayName) \(Brand.version)",
            "macOS \(os)",
            "Launched: \(launchedAt.formatted(date: .abbreviated, time: .standard))",
            "Monitoring: \(settings.isMonitoringPaused ? "paused" : (monitorRunning ? "running" : "stopped")), interval \(interval)s",
            "Pasteboard access: \(access.rawValue)",
            "Store: \(storeStatusDescription)",
            "Captured this session: \(capturedCount), duplicates: \(duplicateCount), failed: \(failedCount)",
            "Retention removed this session: \(retentionRemovedCount)",
            "Last panel open: \(lastPanelOpenDuration.map { "\(Self.milliseconds($0)) ms" } ?? "—")",
        ]
        if let usage = storageUsage {
            lines.append(
                "Items: \(usage.itemCount) (pinned \(usage.pinnedCount)), storage: db \(usage.databaseBytes) B, blobs \(usage.blobBytes) B, thumbnails \(usage.thumbnailBytes) B"
            )
        }
        let skips = SkipReason.allCases.compactMap { reason in skipCounts[reason].map { "\(reason.rawValue)=\($0)" } }
        lines.append("Skipped: " + (skips.isEmpty ? "none" : skips.joined(separator: ", ")))
        lines.append(
            "Settings: maxItems=\(settings.maxItems), maxStorageMB=\(settings.maxStorageMB), retention=\(settings.retention.rawValue), sensitiveDetection=\(settings.sensitiveDetectionEnabled), exclusions=\(settings.excludedApplications.count)"
        )
        return lines.joined(separator: "\n")
    }
}
