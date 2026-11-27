import Foundation

/// The category filters shown in the panel, in display order.
enum HistoryFilter: String, CaseIterable, Sendable, Identifiable {
    case all, pinned, text, code, link, image, file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .pinned: "Pinned"
        case .text: "Text"
        case .code: "Code"
        case .link: "Links"
        case .image: "Images"
        case .file: "Files"
        }
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .pinned: "pin"
        case .text: ContentKind.text.symbolName
        case .code: ContentKind.code.symbolName
        case .link: ContentKind.link.symbolName
        case .image: ContentKind.image.symbolName
        case .file: ContentKind.file.symbolName
        }
    }

    /// Kind raw values matched by this filter; empty means any kind.
    var kindRawValues: [String] {
        switch self {
        case .all, .pinned: []
        case .text: [ContentKind.text.rawValue, ContentKind.richText.rawValue, ContentKind.color.rawValue]
        case .code: [ContentKind.code.rawValue]
        case .link: [ContentKind.link.rawValue]
        case .image: [ContentKind.image.rawValue]
        case .file: [ContentKind.file.rawValue]
        }
    }

    /// The next (or previous) filter, wrapping around.
    func cycled(by offset: Int) -> HistoryFilter {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[((index + offset) % all.count + all.count) % all.count]
    }
}

/// What the panel asks the repository for.
struct HistoryQuery: Sendable, Equatable {
    var filter: HistoryFilter = .all
    /// Raw search text; see `SearchQuery` for the supported syntax.
    var search: String = ""
    /// Restricts results to one collection (combined with `filter` and `search`).
    var collectionID: UUID?

    /// Lower-cased, trimmed search text.
    var normalizedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var parsedSearch: SearchQuery { SearchQuery.parse(search) }

    static let pinned = HistoryQuery(filter: .pinned)

    static func collection(_ id: UUID) -> HistoryQuery { HistoryQuery(collectionID: id) }
}

/// A collection as shown in menus, the panel and Settings.
struct CollectionSummary: Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let order: Double
    let itemCount: Int
}

/// Everything the expanded preview shows for one item.
struct ItemDetail: Sendable {
    let summary: ClipboardItemSummary
    /// Full plain text for textual kinds (capped for display).
    let fullText: String?
    let fileURLs: [URL]
    let recognizedText: String?
    let collectionNames: [String]
}
