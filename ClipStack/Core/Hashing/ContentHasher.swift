import CryptoKit
import Foundation

/// Computes identity hashes for duplicate detection and content-addressed storage.
enum ContentHasher {
    /// Hash identifying the *primary content* of a capture, independent of which extra
    /// representations the source application provided.
    ///
    /// - Text-based kinds share one namespace, so the same text copied as rich text from a
    ///   browser and as plain text from a terminal is treated as the same item.
    /// - Images hash the stored image bytes.
    /// - Files hash the sorted file paths (files are referenced, not copied).
    static func identityHash(for classification: Classification, items: [[PasteboardRepresentation]]) -> String {
        switch classification.kind {
        case .file:
            let paths = classification.fileURLs.map(\.standardizedFileURL.path).sorted().joined(separator: "\n")
            return "file:" + sha256Hex(Data(paths.utf8))
        case .image:
            let image = items.flatMap { $0 }.first { PasteboardTypes.imageTypes.contains($0.type) }
            return "image:" + sha256Hex(image?.data ?? Data())
        case .text, .richText, .code, .link, .color:
            return "text:" + sha256Hex(Data(normalizedText(classification.plainText ?? "").utf8))
        }
    }

    /// Normalises line endings and surrounding whitespace for comparison.
    static func normalizedText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
