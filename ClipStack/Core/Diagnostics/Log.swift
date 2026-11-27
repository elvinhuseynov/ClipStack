import OSLog

/// Unified logging categories.
///
/// Privacy rule: never log clipboard content, previews, file names or URLs.
/// Log only kinds, counts, sizes, durations and reason codes. Bundle identifiers
/// are logged with `.private` privacy.
enum Log {
    private static let subsystem = Brand.bundleIdentifier

    static let app = Logger(subsystem: subsystem, category: "app")
    static let monitor = Logger(subsystem: subsystem, category: "monitor")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let storage = Logger(subsystem: subsystem, category: "storage")
    static let privacy = Logger(subsystem: subsystem, category: "privacy")
    static let retention = Logger(subsystem: subsystem, category: "retention")
}
