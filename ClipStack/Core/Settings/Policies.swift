import Foundation

enum RetentionPeriod: String, CaseIterable, Codable, Sendable, Identifiable {
    case day, week, month, quarter, year, forever

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .day: "1 Day"
        case .week: "1 Week"
        case .month: "1 Month"
        case .quarter: "3 Months"
        case .year: "1 Year"
        case .forever: "Forever"
        }
    }

    /// Maximum age of an item, or `nil` for no age limit.
    var maxAge: TimeInterval? {
        let day: TimeInterval = 86_400
        switch self {
        case .day: return day
        case .week: return day * 7
        case .month: return day * 30
        case .quarter: return day * 90
        case .year: return day * 365
        case .forever: return nil
        }
    }
}

enum DuplicateHandling: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Copying existing content again moves it to the top of history.
    case moveToTop
    /// Copying existing content again leaves it where it is.
    case keepOriginalPosition

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .moveToTop: "Move to top"
        case .keepOriginalPosition: "Keep original position"
        }
    }
}

struct ExcludedApplication: Codable, Hashable, Sendable, Identifiable {
    var bundleID: String
    var name: String

    var id: String { bundleID }
}

/// Settings the capture pipeline needs, as a Sendable snapshot.
struct CapturePolicy: Sendable, Equatable {
    var isPaused: Bool
    var excludedBundleIDs: Set<String>
    var detectSensitiveContent: Bool
    var maxCaptureBytes: Int
    var duplicateHandling: DuplicateHandling

    static let `default` = CapturePolicy(
        isPaused: false,
        excludedBundleIDs: Set(DefaultExclusions.applications.map(\.bundleID)),
        detectSensitiveContent: true,
        maxCaptureBytes: 50 * 1024 * 1024,
        duplicateHandling: .moveToTop
    )
}

/// Settings the retention pass needs, as a Sendable snapshot.
struct RetentionPolicy: Sendable, Equatable {
    /// Maximum number of items not protected by `preservePinned`.
    var maxItems: Int
    /// Maximum age of items not protected by `preservePinned`, or `nil`.
    var maxAge: TimeInterval?
    /// Maximum bytes used by items not protected by `preservePinned`.
    var maxBytes: Int
    /// When true, pinned items are never removed by retention and do not count against limits.
    var preservePinned: Bool
}
