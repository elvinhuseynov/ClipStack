import Foundation

/// A Sendable, read-only view of a clipboard item for the user interface.
///
/// The UI never holds SwiftData models directly; it receives summaries from the
/// repository actor. This keeps persistence isolated and makes UI state cheap to diff.
struct ClipboardItemSummary: Sendable, Identifiable, Hashable {
    let id: UUID
    let kind: ContentKind
    let previewText: String
    let sourceBundleID: String?
    let sourceAppName: String?
    let createdAt: Date
    let lastCopiedAt: Date
    let copyCount: Int
    let isPinned: Bool
    let pinOrder: Double?
    let customTitle: String?
    let isSnippet: Bool
    /// The snippet's category; `nil` for copied items.
    let snippetCategory: SnippetCategory?
    let hasRecognizedText: Bool
    let collectionIDs: [UUID]
    let totalBytes: Int
    let imageWidth: Int?
    let imageHeight: Int?
    let fileCount: Int
    let fileNames: [String]
    let urlHost: String?
    let detectedLanguage: String?
    let hasRichText: Bool
    let thumbnailKey: String?
}

extension ClipboardItemSummary {
    init(_ item: ClipboardItem) {
        self.init(
            id: item.id,
            kind: item.kind,
            previewText: item.previewText,
            sourceBundleID: item.sourceBundleID,
            sourceAppName: item.sourceAppName,
            createdAt: item.createdAt,
            lastCopiedAt: item.lastCopiedAt,
            copyCount: item.copyCount,
            isPinned: item.isPinned,
            pinOrder: item.pinOrder,
            customTitle: item.customTitle,
            isSnippet: item.isSnippet,
            snippetCategory: item.isSnippet ? (SnippetCategory(rawValue: item.snippetCategoryRaw) ?? .text) : nil,
            hasRecognizedText: !(item.recognizedText ?? "").isEmpty,
            collectionIDs: item.collections.map(\.id),
            totalBytes: item.totalBytes,
            imageWidth: item.imageWidth,
            imageHeight: item.imageHeight,
            fileCount: item.fileCount,
            fileNames: item.fileNames,
            urlHost: item.urlHost,
            detectedLanguage: item.detectedLanguage,
            hasRichText: item.hasRichText,
            thumbnailKey: item.thumbnailKey
        )
    }

    /// A short single-line title suitable for menus: the custom title if set, else derived from content.
    var menuTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        switch kind {
        case .image:
            if let imageWidth, let imageHeight { return "Image — \(imageWidth) × \(imageHeight)" }
            return "Image"
        case .file:
            if fileCount > 1 { return "\(fileNames.first ?? "File") + \(fileCount - 1) more" }
            return fileNames.first ?? "File"
        default:
            let line = previewText.split(whereSeparator: \.isNewline).first.map(String.init) ?? previewText
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.count > 60 ? String(trimmed.prefix(60)) + "…" : trimmed
        }
    }

    var hasCustomTitle: Bool { !(customTitle ?? "").isEmpty }

    /// Permanent items (pinned, or in a collection) are never removed by retention or Clear History.
    var isPermanent: Bool { isPinned || !collectionIDs.isEmpty }
}
