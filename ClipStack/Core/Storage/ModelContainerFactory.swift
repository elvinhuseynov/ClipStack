import Foundation
import SwiftData

/// Creates the SwiftData container, with basic recovery from an unreadable store.
enum ModelContainerFactory {
    enum StoreStatus: Sendable, Equatable {
        case normal
        /// The previous store could not be opened and was moved aside; a fresh store was created.
        case recovered(backupFileName: String)
        case inMemory
    }

    static var schema: Schema { Schema(versionedSchema: CurrentSchema.self) }

    static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: ClipStackMigrationPlan.self, configurations: [configuration])
    }

    static func makeContainer(at storeURL: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        let container = try ModelContainer(
            for: schema, migrationPlan: ClipStackMigrationPlan.self, configurations: [configuration])
        restrictPermissions(storeURL: storeURL)
        return container
    }

    /// Opens the store at `storeURL`. If it cannot be opened (corruption, incompatible schema),
    /// the store files are renamed with a timestamp suffix rather than deleted, and a new store is created.
    static func makeContainerRecoveringIfNeeded(at storeURL: URL) throws -> (ModelContainer, StoreStatus) {
        StoreCompactor.compactIfRequested(storeURL: storeURL)
        do {
            return (try makeContainer(at: storeURL), .normal)
        } catch {
            Log.storage.error("Store failed to open; moving it aside. Error: \(String(describing: error), privacy: .public)")
            let backupName = try moveStoreAside(storeURL)
            return (try makeContainer(at: storeURL), .recovered(backupFileName: backupName))
        }
    }

    private static func moveStoreAside(_ storeURL: URL) throws -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let stamp = formatter.string(from: Date())
        let backupBase = storeURL.deletingPathExtension().lastPathComponent + "-unreadable-\(stamp)." + storeURL.pathExtension
        let fileManager = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let destination = storeURL.deletingLastPathComponent().appending(path: backupBase + suffix)
            try fileManager.moveItem(at: source, to: destination)
        }
        return backupBase
    }

    private static func restrictPermissions(storeURL: URL) {
        for suffix in ["", "-wal", "-shm"] {
            let path = storeURL.path + suffix
            guard FileManager.default.fileExists(atPath: path) else { continue }
            try? FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: StorageLocation.filePermissions)], ofItemAtPath: path)
        }
    }
}
