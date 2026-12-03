import CommonCrypto
import Compression
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// A portable copy of clipboard history: Settings › History › Export… and Import….
///
/// Holds the content of each item (every stored pasteboard representation, decrypted) and what the
/// user organised: pins and their order, titles, snippets, collections and recognised text. Derived
/// data (previews, search text, thumbnails) is rebuilt on import, so an archive stays valid when
/// those change. Storage encryption keys never leave the Mac; a password can protect the file instead.
struct HistoryArchive: Codable, Sendable, Equatable {
    static let currentFormatVersion = 1

    enum Scope: String, Sendable, CaseIterable {
        /// Every item in history.
        case everything
        /// Only permanent items: pinned items (snippets included) and items in collections.
        case permanentOnly
    }

    struct Collection: Codable, Sendable, Equatable {
        var id: UUID
        var name: String
        var order: Double
    }

    struct Representation: Codable, Sendable, Equatable {
        var type: String
        var data: Data
    }

    struct Item: Codable, Sendable, Equatable {
        var createdAt: Date
        var lastCopiedAt: Date
        var copyCount: Int
        var sourceBundleID: String?
        var sourceAppName: String?
        var isPinned: Bool
        var pinOrder: Double?
        var customTitle: String?
        /// `SnippetCategory` raw value for snippets; `nil` for copied items.
        var snippetCategory: String?
        var recognizedText: String?
        var collectionIDs: [UUID]
        /// Pasteboard items, each with its representations in order.
        var pasteboardItems: [[Representation]]

        var isPermanent: Bool { isPinned || !collectionIDs.isEmpty }
    }

    var formatVersion = Self.currentFormatVersion
    var exportedAt: Date
    var appVersion: String
    var collections: [Collection]
    var items: [Item]

    var pinnedCount: Int { items.filter(\.isPinned).count }
    var snippetCount: Int { items.filter { $0.snippetCategory != nil }.count }

    /// Items that the retention setting would remove soon after import: neither pinned nor collected,
    /// and last copied longer ago than `maxAge`.
    func expiringCount(maxAge: TimeInterval?, now: Date = Date()) -> Int {
        guard let maxAge else { return 0 }
        let cutoff = now.addingTimeInterval(-maxAge)
        return items.filter { !$0.isPermanent && $0.lastCopiedAt < cutoff }.count
    }
}

/// What an import did.
struct ImportSummary: Sendable, Equatable {
    /// New items added to history.
    var inserted = 0
    /// Items whose content was already in history; their pins, titles and collections were merged.
    var merged = 0
    /// Items that could not be read (unsupported or empty content).
    var skipped = 0
    /// Items that became pinned.
    var pinned = 0
    var collectionsCreated = 0
}

/// The `.clipstack` file format.
///
/// `magic (10) | version (1) | flags (1) | length (8, big-endian) | salt (16) + iterations (4) | body` (encrypted)
/// `magic (10) | version (1) | flags (1) | length (8, big-endian) | SHA-256 of body (32) | body` (no password)
///
/// The body is the archive as a binary property list, LZFSE-compressed when that helps; `length` is
/// its uncompressed size. With a password, the body is sealed with AES-256-GCM using a key derived
/// with PBKDF2-HMAC-SHA256, and the whole header is authenticated, so no field can be altered.
/// Without one, a checksum detects damage (not tampering: anyone can rewrite an unencrypted file).
enum HistoryArchiveFile {
    enum FileError: Error, Equatable {
        /// Not a ClipStack export.
        case notAnArchive
        /// Made by a newer version of ClipStack.
        case unsupportedVersion
        case passwordRequired
        /// Wrong password, or the file was damaged or altered.
        case wrongPassword
        case damaged
    }

    static let fileExtension = "clipstack"
    static var contentType: UTType { UTType(filenameExtension: fileExtension, conformingTo: .data) ?? .data }

    static let magic = Array("CLIPSTACK".utf8) + [0x1A]
    static let version: UInt8 = 1
    static let defaultIterations: UInt32 = 600_000
    static let minimumPasswordLength = 8

    private enum Flag {
        static let encrypted: UInt8 = 1 << 0
        static let compressed: UInt8 = 1 << 1
    }

    private static let baseHeaderLength = 20
    private static let saltLength = 16
    private static let digestLength = 32
    /// Refuses absurd sizes and iteration counts in a damaged or hostile file before allocating or deriving.
    private static let maxUncompressedLength: UInt64 = 16 << 30
    private static let maxCompressionRatio: UInt64 = 5_000
    private static let iterationRange: ClosedRange<UInt32> = 10_000...10_000_000

    static func encode(_ archive: HistoryArchive, password: String?, iterations: UInt32 = defaultIterations) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let plain = try encoder.encode(archive)
        var flags: UInt8 = 0
        var body = plain
        if let compressed = compress(plain), compressed.count < plain.count * 9 / 10 {
            body = compressed
            flags |= Flag.compressed
        }
        var header = Data(magic + [version])
        guard let password else {
            header.append(flags)
            header.append(bigEndian: UInt64(plain.count))
            header.append(contentsOf: SHA256.hash(data: body))
            return header + body
        }
        flags |= Flag.encrypted
        header.append(flags)
        header.append(bigEndian: UInt64(plain.count))
        var salt = Data(count: saltLength)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, saltLength, $0.baseAddress!) }
        guard status == errSecSuccess else { throw FileError.damaged }
        header.append(salt)
        header.append(bigEndian: iterations)
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let box = try AES.GCM.seal(body, using: key, authenticating: header)
        guard let combined = box.combined else { throw FileError.damaged }
        return header + combined
    }

    /// Whether the file needs a password. Throws if it is not a ClipStack export.
    static func isEncrypted(_ data: Data) throws -> Bool {
        try header(of: data).flags & Flag.encrypted != 0
    }

    static func decode(_ data: Data, password: String?) throws -> HistoryArchive {
        let header = try header(of: data)
        var body = data.dropFirst(header.length)
        if header.flags & Flag.encrypted != 0 {
            guard let password, !password.isEmpty else { throw FileError.passwordRequired }
            guard let salt = header.salt, let iterations = header.iterations else { throw FileError.damaged }
            let key = try deriveKey(password: password, salt: salt, iterations: iterations)
            do {
                let box = try AES.GCM.SealedBox(combined: body)
                body = try AES.GCM.open(box, using: key, authenticating: data.prefix(header.length))[...]
            } catch {
                throw FileError.wrongPassword
            }
        } else {
            guard let digest = header.digest, SHA256.hash(data: body).elementsEqual(digest) else { throw FileError.damaged }
        }
        let plain: Data
        if header.flags & Flag.compressed != 0 {
            guard header.uncompressedLength <= maxUncompressedLength,
                header.uncompressedLength <= UInt64(body.count) * maxCompressionRatio + 1_048_576,
                let decompressed = decompress(Data(body), length: Int(header.uncompressedLength))
            else { throw FileError.damaged }
            plain = decompressed
        } else {
            guard UInt64(body.count) == header.uncompressedLength else { throw FileError.damaged }
            plain = Data(body)
        }
        let archive: HistoryArchive
        do {
            archive = try PropertyListDecoder().decode(HistoryArchive.self, from: plain)
        } catch {
            throw FileError.damaged
        }
        guard archive.formatVersion <= HistoryArchive.currentFormatVersion else { throw FileError.unsupportedVersion }
        return archive
    }

    // MARK: Header

    private struct Header {
        var flags: UInt8
        var uncompressedLength: UInt64
        var salt: Data?
        var iterations: UInt32?
        /// SHA-256 of the body (files without a password).
        var digest: Data?
        var length: Int
    }

    private static func header(of data: Data) throws -> Header {
        let bytes = [UInt8](data.prefix(baseHeaderLength + max(saltLength + 4, digestLength)))
        guard bytes.count >= baseHeaderLength, bytes.prefix(magic.count).elementsEqual(magic) else {
            throw FileError.notAnArchive
        }
        guard bytes[magic.count] <= version else { throw FileError.unsupportedVersion }
        let flags = bytes[magic.count + 1]
        let length = bytes[12..<20].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard flags & Flag.encrypted != 0 else {
            let full = baseHeaderLength + digestLength
            guard bytes.count >= full else { throw FileError.damaged }
            return Header(
                flags: flags, uncompressedLength: length, digest: Data(bytes[baseHeaderLength..<full]), length: full)
        }
        let full = baseHeaderLength + saltLength + 4
        guard bytes.count >= full else { throw FileError.damaged }
        let salt = Data(bytes[baseHeaderLength..<(baseHeaderLength + saltLength)])
        let iterations = bytes[(full - 4)..<full].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard iterationRange.contains(iterations) else { throw FileError.damaged }
        return Header(flags: flags, uncompressedLength: length, salt: salt, iterations: iterations, length: full)
    }

    // MARK: Key derivation and compression

    static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        // Normalised, so the same password typed on another keyboard layout or Mac gives the same key.
        let password = password.precomposedStringWithCanonicalMapping
        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &derived, derived.count)
        }
        guard status == kCCSuccess else { throw FileError.damaged }
        return SymmetricKey(data: derived)
    }

    private static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 4_096
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard written > 0 else { return nil }
        output.count = written
        return output
    }

    private static func decompress(_ data: Data, length: Int) -> Data? {
        guard length > 0, !data.isEmpty else { return nil }
        var output = Data(count: length)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, length,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_LZFSE)
            }
        }
        return written == length ? output : nil
    }
}

extension Data {
    fileprivate mutating func append<Value: FixedWidthInteger>(bigEndian value: Value) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
