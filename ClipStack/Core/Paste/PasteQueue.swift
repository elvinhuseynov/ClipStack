import Foundation
import Observation

/// An ordered list of items to paste one after another ("paste stack").
///
/// The user queues items in the panel, then presses the queue shortcut (⌃⌘V by default) in any
/// app to paste the next one. Kept in memory only: a queue is a short-lived task, not history.
@MainActor
@Observable
final class PasteQueue {
    struct Entry: Identifiable, Sendable, Equatable {
        /// Unique per queue position, so the same item can be queued twice.
        let id = UUID()
        let itemID: UUID
        let title: String
        let kind: ContentKind

        init(itemID: UUID, title: String, kind: ContentKind) {
            self.itemID = itemID
            self.title = title
            self.kind = kind
        }

        init(_ summary: ClipboardItemSummary) {
            self.init(itemID: summary.id, title: summary.menuTitle, kind: summary.kind)
        }
    }

    private(set) var entries: [Entry] = []
    /// Index of the next entry to paste.
    private(set) var position = 0
    /// Called after every change (used to register or unregister the queue shortcut).
    @ObservationIgnored var onChange: (() -> Void)?

    var isActive: Bool { position < entries.count }
    var remaining: Int { max(entries.count - position, 0) }
    var next: Entry? { isActive ? entries[position] : nil }

    /// Replaces the queue.
    func start(_ entries: [Entry]) {
        self.entries = entries
        position = 0
        onChange?()
    }

    /// Adds to the end of the active queue, or starts a new one if the previous queue is finished.
    func append(_ newEntries: [Entry]) {
        if isActive {
            entries.append(contentsOf: newEntries)
        } else {
            entries = newEntries
            position = 0
        }
        onChange?()
    }

    /// Returns the next entry and moves past it, with its 1-based number and the queue length.
    func advance() -> (entry: Entry, number: Int, total: Int)? {
        guard isActive else { return nil }
        let entry = entries[position]
        position += 1
        defer { onChange?() }
        return (entry, position, entries.count)
    }

    func clear() {
        entries = []
        position = 0
        onChange?()
    }
}
