import Foundation

/// Writes stored clipboard items back to a pasteboard.
///
/// Every write carries ClipStack's self-generated marker, and the resulting change count is
/// registered with the monitor, so restoring an item never creates a new history entry.
@MainActor
final class PasteboardWriter {
    private let pasteboard: PasteboardProviding
    private weak var monitor: ClipboardMonitor?

    init(pasteboard: PasteboardProviding, monitor: ClipboardMonitor?) {
        self.pasteboard = pasteboard
        self.monitor = monitor
    }

    /// Restores every stored representation of every pasteboard item.
    @discardableResult
    func write(_ items: [[PasteboardRepresentation]]) -> Bool {
        guard !items.isEmpty else { return false }
        var marked = items
        marked[0].append(PasteboardRepresentation(type: PasteboardTypes.selfGenerated, data: Data()))
        // Monitor polling runs on the main actor too, so no poll can observe the change before it is registered.
        let changeCount = pasteboard.write(items: marked)
        monitor?.registerSelfGeneratedChange(changeCount)
        return true
    }

    /// Writes only the plain-text form of the items.
    @discardableResult
    func writePlainText(from items: [[PasteboardRepresentation]]) -> Bool {
        guard let text = ClipboardClassifier.plainText(from: items) else { return false }
        return write([[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]])
    }
}
