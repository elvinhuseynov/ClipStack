import Foundation

@testable import ClipStack

/// In-memory pasteboard for tests. Records every payload read so tests can prove
/// that skipped content was never read.
@MainActor
final class MockPasteboard: PasteboardProviding {
    var changeCount = 100
    var items: [[PasteboardRepresentation]] = []
    var accessStatus: PasteboardAccessStatus = .allowed
    private(set) var dataReads: [String] = []

    /// Simulates another application copying `items`.
    func simulateCopy(_ items: [[PasteboardRepresentation]]) {
        self.items = items
        changeCount += 1
    }

    func simulateCopy(text: String, extraTypes: [String] = []) {
        var representations = [PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(text.utf8))]
        representations += extraTypes.map { PasteboardRepresentation(type: $0, data: Data()) }
        simulateCopy([representations])
    }

    func resetReads() { dataReads.removeAll() }

    func itemTypes() -> [[String]] {
        items.map { $0.map(\.type) }
    }

    func data(forType type: String, itemIndex: Int) -> Data? {
        dataReads.append(type)
        guard items.indices.contains(itemIndex) else { return nil }
        return items[itemIndex].first { $0.type == type }?.data
    }

    @discardableResult
    func write(items: [[PasteboardRepresentation]]) -> Int {
        self.items = items
        changeCount += 1
        return changeCount
    }
}
