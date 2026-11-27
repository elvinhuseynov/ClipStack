import AppKit
import ImageIO

/// The result of classifying captured pasteboard contents.
struct Classification: Sendable, Equatable {
    var kind: ContentKind
    /// Full plain text for textual kinds.
    var plainText: String?
    var previewText: String
    var searchText: String
    var urlHost: String?
    var detectedLanguage: String?
    var fileURLs: [URL] = []
    var imageType: String?
    var imageWidth: Int?
    var imageHeight: Int?
    var hasRichText: Bool = false

    var fileNames: [String] { fileURLs.map(\.lastPathComponent) }
}

/// Classifies pasteboard contents into a `ContentKind` and extracts preview/search metadata.
///
/// Pure and thread-safe: it never touches the pasteboard, the network or the main thread.
struct ClipboardClassifier: Sendable {
    static let previewLimit = 2_000
    static let searchLimit = 50_000

    func classify(_ items: [[PasteboardRepresentation]]) -> Classification? {
        let all = items.flatMap { $0 }
        guard !all.isEmpty else { return nil }

        let fileURLs = items.compactMap { item in
            item.first { $0.type == PasteboardTypes.fileURL }.flatMap { Self.fileURL(from: $0.data) }
        }
        if !fileURLs.isEmpty {
            let names = fileURLs.map(\.lastPathComponent).joined(separator: "\n")
            return Classification(
                kind: .file,
                plainText: nil,
                previewText: Self.truncate(names, to: Self.previewLimit),
                searchText: Self.truncate(fileURLs.map(\.path).joined(separator: "\n"), to: Self.searchLimit).lowercased(),
                fileURLs: fileURLs
            )
        }

        let plainText = Self.plainText(from: items)
        let image = all.first { PasteboardTypes.imageTypes.contains($0.type) }

        guard let text = plainText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            guard let image else { return nil }
            let size = Self.imageDimensions(of: image.data)
            return Classification(
                kind: .image,
                plainText: nil,
                previewText: "",
                searchText: "",
                imageType: image.type,
                imageWidth: size?.width,
                imageHeight: size?.height
            )
        }

        let hasRichText = all.contains { [PasteboardTypes.rtf, PasteboardTypes.rtfd, PasteboardTypes.html].contains($0.type) }
        var classification = Classification(
            kind: .text,
            plainText: text,
            previewText: Self.truncate(text, to: Self.previewLimit),
            searchText: Self.truncate(text, to: Self.searchLimit).lowercased(),
            hasRichText: hasRichText
        )

        if let host = Self.linkHost(for: text) {
            classification.kind = .link
            classification.urlHost = host
        } else if ColorValue.parse(text) != nil {
            classification.kind = .color
        } else if let host = Self.bareLinkHost(for: text) {
            classification.kind = .link
            classification.urlHost = host
        } else if let language = CodeDetector.detect(text) {
            classification.kind = .code
            classification.detectedLanguage = language.rawValue
        } else if hasRichText {
            classification.kind = .richText
        }
        return classification
    }

    // MARK: Text extraction

    /// Best plain-text form of the contents: plain text, else RTF, else HTML with tags stripped.
    static func plainText(from items: [[PasteboardRepresentation]]) -> String? {
        let all = items.flatMap { $0 }
        let strings = items.compactMap { item -> String? in
            item.first { $0.type == PasteboardTypes.plainText }.flatMap { String(data: $0.data, encoding: .utf8) }
        }
        if !strings.isEmpty { return strings.joined(separator: "\n") }

        if let url = all.first(where: { $0.type == PasteboardTypes.url }), let string = String(data: url.data, encoding: .utf8) {
            return string
        }
        // NSAttributedString's RTF importer is safe off the main thread; its HTML importer is not.
        if let rtf = all.first(where: { $0.type == PasteboardTypes.rtf }),
            let attributed = NSAttributedString(rtf: rtf.data, documentAttributes: nil)
        {
            return attributed.string
        }
        if let html = all.first(where: { $0.type == PasteboardTypes.html }), let source = String(data: html.data, encoding: .utf8)
        {
            return stripHTML(source)
        }
        return nil
    }

    static func stripHTML(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "<br\\s*/?>|</p>|</div>|</li>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"]
        for (entity, replacement) in entities { text = text.replacingOccurrences(of: entity, with: replacement) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Links

    static let linkSchemes: Set<String> = ["http", "https", "mailto", "ftp", "sftp", "ssh"]

    /// The host (or address) if `text` is exactly one URL with a supported scheme. No network access.
    static func linkHost(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4_096, !trimmed.contains(where: { $0.isWhitespace }),
            let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(), linkSchemes.contains(scheme)
        else { return nil }

        if scheme == "mailto" {
            let address = components.path
            return address.contains("@") ? address.split(separator: "@").last.map(String.init) : nil
        }
        guard let host = components.host, !host.isEmpty, host.contains(".") || host == "localhost" else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Common top-level domains, so "example.com" is a link but "notes.txt" or "main.swift" is not.
    static let commonTopLevelDomains: Set<String> = [
        "com", "org", "net", "io", "dev", "app", "co", "ai", "edu", "gov", "me", "info", "biz", "xyz", "tech",
        "cloud", "site", "online", "blog", "uk", "de", "fr", "es", "it", "nl", "ru", "az", "tr", "us", "ca", "au",
        "jp", "cn", "in", "br", "ch", "se", "no", "pl", "eu",
    ]

    /// Host for a bare email address ("name@example.com") or scheme-less domain ("www.apple.com/mac").
    static func bareLinkHost(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.count <= 512, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }

        if let at = trimmed.firstIndex(of: "@") {
            let local = trimmed[..<at]
            let domain = String(trimmed[trimmed.index(after: at)...])
            guard !local.isEmpty, !local.contains("/"), isDomain(domain) else { return nil }
            return domain
        }
        let hostPart = String(trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        guard isDomain(hostPart) else { return nil }
        return hostPart.hasPrefix("www.") ? String(hostPart.dropFirst(4)) : hostPart
    }

    private static func isDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, commonTopLevelDomains.contains(String(tld)) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    // MARK: Files

    static func fileURL(from data: Data) -> URL? {
        if let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL { return url }
        if let string = String(data: data, encoding: .utf8), let url = URL(string: string), url.isFileURL { return url }
        return nil
    }

    // MARK: Images

    /// Pixel dimensions read from image metadata, without decoding the image.
    static func imageDimensions(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }

    static func truncate(_ text: String, to limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) : text
    }
}
