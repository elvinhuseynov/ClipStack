import Foundation
import SwiftData

/// Version 5 of the persistent schema (Milestone 6): encryption at rest.
///
/// Migration from V4 is lightweight (two defaulted flags). Payloads written before V5 are plain
/// (`isSealed == false`); the repository encrypts them in the background after migration.
enum SchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [ClipboardItem.self, ClipboardRepresentation.self, ClipboardCollection.self]
    }

    /// Metadata for one clipboard history entry.
    ///
    /// Payload bytes live in `representations`; large payloads are stored as files in
    /// the blob store and referenced by key.
    @Model
    final class ClipboardItem {
        @Attribute(.unique) var id: UUID = UUID()
        var createdAt: Date = Date.distantPast
        /// Most recent time this content was copied. History is ordered by this value.
        var lastCopiedAt: Date = Date.distantPast
        var copyCount: Int = 1
        /// Identity hash of the primary content, used for duplicate detection.
        var contentHash: String = ""
        var kindRaw: String = ContentKind.text.rawValue
        /// Truncated text used for previews.
        var previewText: String = ""
        /// Lower-cased, capped plain text used for search.
        var searchText: String = ""
        var sourceBundleID: String?
        var sourceAppName: String?
        /// Pinned items are permanent: retention and Clear History never remove them.
        var isPinned: Bool = false
        /// Manual order of pinned items (ascending). `nil` when not pinned.
        var pinOrder: Double?
        /// Optional user-provided title, shown instead of the content's first line.
        var customTitle: String?
        /// Lower-cased `customTitle`, searched together with `searchText`.
        var titleSearchText: String = ""
        /// Lower-cased title and content (`titleSearchText` + `searchText`): the field search matches against.
        var searchIndex: String = ""
        /// Lower-cased source app name and bundle identifier, for `app:` search.
        var sourceSearchText: String = ""
        /// Text recognised in an image (on-device Vision), shown in the preview and indexed in `searchText`.
        var recognizedText: String?
        /// `OCRStatus` raw value. Only meaningful for images.
        var ocrStatus: Int = 0
        /// Created by the user in the snippet editor rather than copied.
        var isSnippet: Bool = false
        /// `SnippetCategory` raw value for snippets; empty for copied items. Added in V4.
        var snippetCategoryRaw: String = ""
        /// Approximate bytes used by this item (inline data, blobs and thumbnail).
        var totalBytes: Int = 0
        var imageWidth: Int?
        var imageHeight: Int?
        var fileCount: Int = 0
        var fileNames: [String] = []
        var urlHost: String?
        var detectedLanguage: String?
        var hasRichText: Bool = false
        var thumbnailKey: String?
        /// The thumbnail file is an encrypted envelope (`PayloadCipher`). Added in V5.
        var thumbnailSealed: Bool = false

        @Relationship(deleteRule: .cascade, inverse: \ClipboardRepresentation.item)
        var representations: [ClipboardRepresentation] = []

        /// Collections this item belongs to. Items in any collection are permanent, like pins.
        @Relationship(deleteRule: .nullify)
        var collections: [ClipboardCollection] = []

        init(id: UUID = UUID(), createdAt: Date, contentHash: String, kind: ContentKind) {
            self.id = id
            self.createdAt = createdAt
            self.lastCopiedAt = createdAt
            self.contentHash = contentHash
            self.kindRaw = kind.rawValue
        }

        var kind: ContentKind { ContentKind(rawValue: kindRaw) ?? .text }
    }

    /// A user-defined, named group of items (Milestone 4).
    @Model
    final class ClipboardCollection {
        @Attribute(.unique) var id: UUID = UUID()
        var name: String = ""
        /// Manual display order (ascending).
        var order: Double = 0
        var createdAt: Date = Date.distantPast

        @Relationship(deleteRule: .nullify, inverse: \ClipboardItem.collections)
        var items: [ClipboardItem] = []

        init(id: UUID = UUID(), name: String, order: Double, createdAt: Date = Date()) {
            self.id = id
            self.name = name
            self.order = order
            self.createdAt = createdAt
        }
    }

    /// One stored pasteboard representation of a clipboard item.
    @Model
    final class ClipboardRepresentation {
        /// Index of the pasteboard item this representation belongs to.
        var itemIndex: Int = 0
        /// Order of this representation within its pasteboard item.
        var order: Int = 0
        var typeIdentifier: String = ""
        var byteCount: Int = 0
        /// Small payloads are stored inline in the database.
        var inlineData: Data?
        /// Large payloads are stored in the blob store under this key.
        var blobKey: String?
        /// The payload (inline or blob) is an encrypted envelope (`PayloadCipher`). Added in V5.
        var isSealed: Bool = false
        var item: ClipboardItem?

        init(
            itemIndex: Int, order: Int, typeIdentifier: String, byteCount: Int, inlineData: Data?, blobKey: String?,
            isSealed: Bool = false
        ) {
            self.itemIndex = itemIndex
            self.order = order
            self.typeIdentifier = typeIdentifier
            self.byteCount = byteCount
            self.inlineData = inlineData
            self.blobKey = blobKey
            self.isSealed = isSealed
        }
    }
}
