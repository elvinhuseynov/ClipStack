import Foundation
import SQLite3

/// Compacts the SQLite store (`VACUUM`) so that payloads rewritten in encrypted form do not linger
/// in free pages or the write-ahead log.
///
/// SQLite reuses freed pages but does not erase them, so after the one-off encryption of existing
/// history the old plain bytes could remain in the file. Compaction must not run while SwiftData has
/// the store open, so it is requested with a marker file and performed at the next launch, before
/// the container opens.
enum StoreCompactor {
    static func markerURL(for storeURL: URL) -> URL {
        URL(fileURLWithPath: storeURL.path + ".compact")
    }

    static func requestCompaction(storeURL: URL) {
        let marker = markerURL(for: storeURL)
        FileManager.default.createFile(
            atPath: marker.path, contents: Data(),
            attributes: [.posixPermissions: NSNumber(value: StorageLocation.filePermissions)])
    }

    static func isCompactionRequested(storeURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: markerURL(for: storeURL).path)
    }

    /// Runs a requested compaction. Returns true if the store was compacted.
    @discardableResult
    static func compactIfRequested(storeURL: URL) -> Bool {
        guard isCompactionRequested(storeURL: storeURL) else { return false }
        let compacted = compact(storeURL: storeURL)
        // A failed compaction is not retried forever; the next encryption pass requests it again.
        try? FileManager.default.removeItem(at: markerURL(for: storeURL))
        return compacted
    }

    /// Checkpoints the write-ahead log, rebuilds the database without free pages, and truncates the log.
    @discardableResult
    static func compact(storeURL: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return false }
        var database: OpaquePointer?
        guard sqlite3_open_v2(storeURL.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return false
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 2_000)
        let result = sqlite3_exec(
            database, "PRAGMA wal_checkpoint(TRUNCATE); VACUUM; PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        if result != SQLITE_OK {
            Log.storage.error("Store compaction failed (SQLite \(result, privacy: .public))")
            return false
        }
        Log.storage.info("Store compacted")
        return true
    }
}
