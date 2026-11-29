import Foundation

/// Content-addressed file storage for large payloads.
///
/// Files are named by the SHA-256 of their contents, or by a keyed HMAC for encrypted content
/// (`PayloadCipher.blobKey`), so identical payloads are stored once. Writes are atomic and files
/// are created with owner-only permissions. Encryption happens in the repository, before writing.
final class BlobStore: Sendable {
    enum BlobError: Error {
        case invalidKey
    }

    let directory: URL

    init(directory: URL) throws {
        self.directory = directory
        try StorageLocation.createPrivateDirectory(at: directory)
    }

    /// Stores `data` and returns its key. Writing the same bytes twice is a no-op.
    @discardableResult
    func write(_ data: Data) throws -> String {
        let key = ContentHasher.sha256Hex(data)
        let url = try fileURL(for: key)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { return key }

        try StorageLocation.createPrivateDirectory(at: url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: StorageLocation.filePermissions)], ofItemAtPath: url.path)
        return key
    }

    /// Stores `data` under a caller-chosen key (keyed names for encrypted content). Existing files are kept.
    func write(_ data: Data, key: String) throws {
        let url = try fileURL(for: key)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: url.path) { return }
        try StorageLocation.createPrivateDirectory(at: url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: StorageLocation.filePermissions)], ofItemAtPath: url.path)
    }

    func read(_ key: String) throws -> Data {
        try Data(contentsOf: fileURL(for: key), options: [.mappedIfSafe])
    }

    func contains(_ key: String) -> Bool {
        guard let url = try? fileURL(for: key) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func size(of key: String) -> Int {
        guard let url = try? fileURL(for: key),
            let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
        else { return 0 }
        return size
    }

    func delete(_ key: String) {
        guard let url = try? fileURL(for: key) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Every key currently on disk.
    func allKeys() -> Set<String> {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        var keys = Set<String>()
        for case let url as URL in enumerator where Self.isValidKey(url.lastPathComponent) {
            keys.insert(url.lastPathComponent)
        }
        return keys
    }

    var totalSize: Int { StorageLocation.allocatedSize(of: directory) }

    func removeAll() {
        for key in allKeys() { delete(key) }
    }

    private func fileURL(for key: String) throws -> URL {
        guard Self.isValidKey(key) else { throw BlobError.invalidKey }
        return directory.appending(path: String(key.prefix(2)), directoryHint: .isDirectory).appending(path: key)
    }

    /// Keys are lowercase hex SHA-256 digests; anything else is rejected (no path traversal).
    static func isValidKey(_ key: String) -> Bool {
        key.count == 64 && key.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
