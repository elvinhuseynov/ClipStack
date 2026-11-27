import AppKit

/// `PasteboardProviding` backed by an `NSPasteboard` (the general pasteboard by default).
@MainActor
final class SystemPasteboard: PasteboardProviding {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int { pasteboard.changeCount }

    func itemTypes() -> [[String]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { $0.types.map(\.rawValue) }
    }

    func data(forType type: String, itemIndex: Int) -> Data? {
        guard let items = pasteboard.pasteboardItems, items.indices.contains(itemIndex) else { return nil }
        return items[itemIndex].data(forType: NSPasteboard.PasteboardType(type))
    }

    @discardableResult
    func write(items: [[PasteboardRepresentation]]) -> Int {
        let pasteboardItems = items.map { representations in
            let item = NSPasteboardItem()
            for representation in representations {
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            return item
        }
        pasteboard.clearContents()
        if !pasteboardItems.isEmpty {
            pasteboard.writeObjects(pasteboardItems)
        }
        return pasteboard.changeCount
    }

    var accessStatus: PasteboardAccessStatus {
        if #available(macOS 15.4, *) {
            switch pasteboard.accessBehavior {
            case .default: return .notDetermined
            case .ask: return .ask
            case .alwaysAllow: return .allowed
            case .alwaysDeny: return .denied
            @unknown default: return .notDetermined
            }
        }
        return .unrestricted
    }
}
