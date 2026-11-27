import AppKit

/// The system's pasteboard access policy for this app (macOS 15.4+).
enum PasteboardAccessStatus: String, Sendable {
    /// Before macOS 15.4, or the system has not asked yet.
    case notDetermined
    /// The system asks the user when ClipStack reads the clipboard.
    case ask
    case allowed
    case denied
    /// macOS older than 15.4: no per-app pasteboard access control.
    case unrestricted

    var displayName: String {
        switch self {
        case .notDetermined: "Not yet requested"
        case .ask: "Ask each time"
        case .allowed: "Always allowed"
        case .denied: "Denied"
        case .unrestricted: "Not restricted by this macOS version"
        }
    }

    /// Whether automatic capture can work without the user answering prompts.
    var isHealthy: Bool { self == .allowed || self == .unrestricted }
}

/// Abstraction over a pasteboard, so the monitor can be tested without touching
/// the user's real clipboard.
@MainActor
protocol PasteboardProviding: AnyObject {
    /// Incremented by the system on every change. Reading it never reads content.
    var changeCount: Int { get }

    /// The available types of every pasteboard item, in item order. Reads no payload data.
    func itemTypes() -> [[String]]

    /// Reads one representation of one item.
    func data(forType type: String, itemIndex: Int) -> Data?

    /// Replaces the pasteboard contents. Returns the resulting change count.
    @discardableResult
    func write(items: [[PasteboardRepresentation]]) -> Int

    var accessStatus: PasteboardAccessStatus { get }
}
