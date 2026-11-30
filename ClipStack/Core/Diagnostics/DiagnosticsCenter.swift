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
    /// Panel opens this session (the welcome guide waits for the first one).
    private(set) var panelOpenCount = 0
    var storeStatus: ModelContainerFactory.StoreStatus = .normal
    var encryptionStatus: EncryptionStatus = .notApplicable
    /// Payloads still waiting to be encrypted (after an upgrade), if known.
    var pendingEncryption: Int?
    /// Items that could not be read (damaged, missing or undecryptable payloads) this session.
    private(set) var unreadableCount = 0
    private(set) var lastStorageError: String?

    enum EncryptionStatus: Equatable, Sendable {
        case enabled
        case unavailable(String)
        /// In-memory fallback storage.
        case notApplicable

        var description: String {
            switch self {
            case .enabled: "On (AES-256-GCM, key in the Keychain)"
            case .unavailable(let reason): "Off — \(reason)"
            case .notApplicable: "Not applicable (history kept in memory)"
            }
        }
    }

    /// Records a storage failure (never content: only the error's type and code).
    func recordStorageError(_ error: Error, unreadable: Bool = false) {
        if unreadable { unreadableCount += 1 }
        lastStorageError = Self.describe(error)
    }

    nonisolated static func describe(_ error: Error) -> String {
        switch error {
        case ClipboardRepository.PayloadError.damaged: "Stored data is damaged or was encrypted with another key"
        case ClipboardRepository.PayloadError.missing: "A stored file is missing"
        case ClipboardRepository.PayloadError.keyUnavailable: "The encryption key is not available"
        case ClipboardRepository.RepositoryError.itemNotFound: "The item no longer exists"
        default:
            if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == NSFileWriteOutOfSpaceError {
                "The disk is full"
            } else {
                "\(type(of: error)) (\((error as NSError).code))"
            }
        }
    }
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
        case .failed(let error):
            failedCount += 1
            if let error { lastStorageError = Self.describe(error) }
        }
    }

    func recordSkip(_ reason: SkipReason) {
        skipCounts[reason, default: 0] += 1
        lastSkipReason = reason
    }

    func recordPanelOpen(_ duration: Duration) {
        lastPanelOpenDuration = duration
        panelOpenCount += 1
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
            "Encryption: \(encryptionStatus.description)\(pendingEncryption.map { $0 > 0 ? ", \($0) payloads pending" : "" } ?? "")",
            "Unreadable items this session: \(unreadableCount)\(lastStorageError.map { ", last storage error: \($0)" } ?? "")",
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
