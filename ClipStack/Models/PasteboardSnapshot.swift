import Foundation

/// One representation (UTI + bytes) of one pasteboard item.
struct PasteboardRepresentation: Sendable, Hashable {
    let type: String
    let data: Data
}

/// Best-effort description of the application a clipboard change came from.
struct SourceApplication: Sendable, Hashable, Codable {
    var bundleID: String?
    var name: String?
}

/// An immutable copy of the supported pasteboard contents at one change count.
///
/// `items` preserves the pasteboard's item structure: each element is one
/// `NSPasteboardItem` with the representations that were captured for it.
struct PasteboardSnapshot: Sendable {
    let changeCount: Int
    let items: [[PasteboardRepresentation]]
    let source: SourceApplication?
    let capturedAt: Date

    var totalBytes: Int {
        items.reduce(0) { total, item in total + item.reduce(0) { $0 + $1.data.count } }
    }

    var isEmpty: Bool { items.allSatisfy(\.isEmpty) }
}
