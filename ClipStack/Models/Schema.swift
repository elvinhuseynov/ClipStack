import SwiftData

/// The current schema version. App code uses these aliases, never a versioned type directly.
typealias CurrentSchema = SchemaV5
typealias ClipboardItem = CurrentSchema.ClipboardItem
typealias ClipboardRepresentation = CurrentSchema.ClipboardRepresentation
typealias ClipboardCollection = CurrentSchema.ClipboardCollection

/// Ordered list of schema versions and how to migrate between them.
///
/// To change the schema: copy the latest `SchemaVn` to `SchemaVn+1`, change the copy,
/// point `CurrentSchema` at it, and add a stage here. Never edit a released version.
enum ClipStackMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self, SchemaV5.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
            .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
            .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self),
            .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self),
        ]
    }
}

/// Text-recognition state of an image item (`ClipboardItem.ocrStatus`).
enum OCRStatus: Int, Sendable {
    /// Not processed yet (new images, and images migrated from V2).
    case pending = 0
    case done = 1
    /// Not indexed: recognition failed, found nothing, or the text looked sensitive.
    case skipped = 2
}
