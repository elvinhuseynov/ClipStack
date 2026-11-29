import CryptoKit
import Foundation

/// Encrypts stored clipboard payloads (Milestone 6, D37).
///
/// Envelope: `magic (4) | version (1) | flags (1) | AES-GCM combined (nonce 12 | ciphertext | tag 16)`.
/// The 6-byte header is authenticated as associated data, so flags cannot be altered. Payloads that
/// compress well (TIFF images, RTF, HTML, long text) are LZFSE-compressed before encryption.
///
/// Two subkeys are derived from the master key with HKDF: one encrypts, the other names blob files
/// (HMAC-SHA256), so file names no longer reveal the SHA-256 of their content.
struct PayloadCipher: Sendable {
    enum CipherError: Error, Equatable {
        /// Not an envelope, or an unsupported version.
        case invalidFormat
        /// Authentication failed: wrong key, or the data was damaged or altered.
        case authenticationFailed
        case compressionFailed
    }

    static let magic: [UInt8] = [0x00, 0x43, 0x53, 0xE1]  // "\0CS" + 0xE1
    static let version: UInt8 = 1
    static let headerLength = 6
    /// Payloads smaller than this are not worth compressing.
    static let compressionThreshold = 1_024

    private enum Flag {
        static let compressed: UInt8 = 1 << 0
    }

    private let encryptionKey: SymmetricKey
    private let namingKey: SymmetricKey

    init(masterKey: SymmetricKey) {
        let salt = Data("app.clipstack.payload".utf8)
        encryptionKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey, salt: salt, info: Data("encryption v1".utf8), outputByteCount: 32)
        namingKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey, salt: salt, info: Data("naming v1".utf8), outputByteCount: 32)
    }

    /// Encrypts `data`, compressing it first when that saves at least 10%.
    func seal(_ data: Data) throws -> Data {
        var flags: UInt8 = 0
        var plaintext = data
        if data.count >= Self.compressionThreshold,
            let compressed = try? (data as NSData).compressed(using: .lzfse) as Data,
            compressed.count < data.count * 9 / 10
        {
            plaintext = compressed
            flags |= Flag.compressed
        }
        let header = Data(Self.magic + [Self.version, flags])
        let box = try AES.GCM.seal(plaintext, using: encryptionKey, authenticating: header)
        guard let combined = box.combined else { throw CipherError.invalidFormat }
        return header + combined
    }

    func open(_ envelope: Data) throws -> Data {
        guard envelope.count >= Self.headerLength + 28, Self.isEnvelope(envelope) else { throw CipherError.invalidFormat }
        let start = envelope.startIndex
        guard envelope[start + 4] == Self.version else { throw CipherError.invalidFormat }
        let flags = envelope[start + 5]
        let header = envelope.prefix(Self.headerLength)
        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.dropFirst(Self.headerLength))
            plaintext = try AES.GCM.open(box, using: encryptionKey, authenticating: header)
        } catch {
            throw CipherError.authenticationFailed
        }
        guard flags & Flag.compressed != 0 else { return plaintext }
        do {
            return try (plaintext as NSData).decompressed(using: .lzfse) as Data
        } catch {
            throw CipherError.compressionFailed
        }
    }

    /// A file name for sealed content: HMAC-SHA256 of the plaintext (same content → same name).
    func blobKey(for data: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: data, using: namingKey).map { String(format: "%02x", $0) }.joined()
    }

    static func isEnvelope(_ data: Data) -> Bool {
        data.count >= headerLength && data.prefix(4).elementsEqual(magic)
    }

    static func randomKey() -> SymmetricKey { SymmetricKey(size: .bits256) }
}

/// Where the master key comes from. The live app uses the Keychain; tests use memory.
protocol StorageKeyProviding: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
}

/// The master key in the login Keychain: a generic password readable only by ClipStack, never
/// synchronised, available after the first unlock.
struct KeychainKeyStore: StorageKeyProviding {
    enum KeyStoreError: Error, Equatable, CustomStringConvertible {
        case unavailable(OSStatus)
        case invalidKey

        var description: String {
            switch self {
            case .unavailable(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "error"
                return "Keychain unavailable (\(status): \(message))"
            case .invalidKey:
                return "The stored key has the wrong length"
            }
        }
    }

    let service: String
    let account: String

    init(service: String = Brand.bundleIdentifier + ".storage-key", account: String = "history") {
        self.service = service
        self.account = account
    }

    /// Reads the key, or creates one if none exists. Any other Keychain error is thrown, never
    /// answered with a new key: a temporarily locked Keychain must not make existing data unreadable.
    func loadOrCreateKey() throws -> SymmetricKey {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == 32 else { throw KeyStoreError.invalidKey }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return try createKey()
        default:
            throw KeyStoreError.unavailable(status)
        }
    }

    /// Removes the key (uninstall, tests). Data encrypted with it becomes unreadable.
    func deleteKey() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private func createKey() throws -> SymmetricKey {
        let key = PayloadCipher.randomKey()
        var attributes = baseQuery
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecAttrLabel as String] = "\(Brand.displayName) history encryption key"
        attributes[kSecAttrDescription as String] = "Encrypts clipboard history stored on this Mac"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.unavailable(status) }
        return key
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}

/// A fixed key held in memory (tests, demo mode).
struct InMemoryKeyStore: StorageKeyProviding {
    let key: SymmetricKey

    init(key: SymmetricKey = PayloadCipher.randomKey()) {
        self.key = key
    }

    func loadOrCreateKey() throws -> SymmetricKey { key }
}
