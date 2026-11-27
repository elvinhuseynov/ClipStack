import Foundation

/// On-disk layout of ClipStack's local data.
///
/// ```
/// ~/Library/Application Support/<bundle id>/      (0700)
///     History.store (+ -wal, -shm)                SwiftData / SQLite metadata
///     Blobs/ab/abcdef…                            large payloads, content-addressed (0600)
///     Thumbnails/cd/cdef01…                       image thumbnails (0600)
/// ```
struct StorageLocation: Sendable {
    let root: URL

    var storeURL: URL { root.appending(path: "History.store") }
    var blobsDirectory: URL { root.appending(path: "Blobs", directoryHint: .isDirectory) }
    var thumbnailsDirectory: URL { root.appending(path: "Thumbnails", directoryHint: .isDirectory) }

    /// Owner-only permissions for directories and files.
    static let directoryPermissions: Int16 = 0o700
    static let filePermissions: Int16 = 0o600

    /// The default location in the user's Application Support directory.
    static func applicationSupport(bundleIdentifier: String = Brand.bundleIdentifier) throws -> StorageLocation {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let location = StorageLocation(root: base.appending(path: bundleIdentifier, directoryHint: .isDirectory))
        try location.prepare()
        return location
    }

    /// Creates the directory tree with owner-only permissions.
    func prepare() throws {
        for directory in [root, blobsDirectory, thumbnailsDirectory] {
            try Self.createPrivateDirectory(at: directory)
        }
    }

    static func createPrivateDirectory(at url: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: directoryPermissions)])
        // Tighten permissions on directories created by earlier versions or other means.
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: directoryPermissions)], ofItemAtPath: url.path)
    }

    /// Total size in bytes of the files under `url`.
    static func allocatedSize(of url: URL) -> Int {
        guard
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        else { return 0 }
        var total = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += values?.totalFileAllocatedSize ?? 0 }
        }
        return total
    }

    /// Size of the database and its write-ahead log.
    var databaseSize: Int {
        ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let path = storeURL.path + suffix
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
            return total + size
        }
    }
}
