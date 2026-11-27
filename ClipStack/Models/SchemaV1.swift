import Foundation
import SwiftData

/// Version 1 of the persistent schema.
///
/// Every persisted model lives inside a `VersionedSchema` from day one, so future
/// changes can be expressed as migration stages in `ClipStackMigrationPlan`.
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [ClipboardItem.self, ClipboardRepresentation.self]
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
        var isPinned: Bool = false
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

        @Relationship(deleteRule: .cascade, inverse: \ClipboardRepresentation.item)
        var representations: [ClipboardRepresentation] = []

        init(id: UUID = UUID(), createdAt: Date, contentHash: String, kind: ContentKind) {
            self.id = id
            self.createdAt = createdAt
            self.lastCopiedAt = createdAt
            self.contentHash = contentHash
            self.kindRaw = kind.rawValue
        }

        var kind: ContentKind { ContentKind(rawValue: kindRaw) ?? .text }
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
        var item: ClipboardItem?

        init(itemIndex: Int, order: Int, typeIdentifier: String, byteCount: Int, inlineData: Data?, blobKey: String?) {
            self.itemIndex = itemIndex
            self.order = order
            self.typeIdentifier = typeIdentifier
            self.byteCount = byteCount
            self.inlineData = inlineData
            self.blobKey = blobKey
        }
    }
}

typealias ClipboardItem = SchemaV1.ClipboardItem
typealias ClipboardRepresentation = SchemaV1.ClipboardRepresentation

enum ClipStackMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
