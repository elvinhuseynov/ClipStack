import SwiftData

/// The current schema version. App code uses these aliases, never a versioned type directly.
typealias CurrentSchema = SchemaV2
typealias ClipboardItem = CurrentSchema.ClipboardItem
typealias ClipboardRepresentation = CurrentSchema.ClipboardRepresentation

/// Ordered list of schema versions and how to migrate between them.
///
/// To change the schema: copy the latest `SchemaVn` to `SchemaVn+1`, change the copy,
/// point `CurrentSchema` at it, and add a stage here. Never edit a released version.
enum ClipStackMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)]
    }
}
