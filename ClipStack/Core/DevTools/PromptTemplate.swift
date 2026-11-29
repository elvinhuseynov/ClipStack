import Foundation

/// A prompt with `{{placeholders}}`, filled in before copying.
///
/// Placeholder names may contain letters, digits, spaces, `_`, `-` and `.`; surrounding spaces are
/// ignored (`{{ topic }}` and `{{topic}}` are the same placeholder).
struct PromptTemplate: Equatable, Sendable {
    let text: String
    /// Unique placeholder names in order of first appearance.
    let placeholders: [String]

    private static let expression = try! NSRegularExpression(
        pattern: #"\{\{\s*([\p{L}\p{N}_.\-](?:[\p{L}\p{N}_ .\-]{0,38}[\p{L}\p{N}_.\-])?)\s*\}\}"#)

    init(_ text: String) {
        self.text = text
        var names: [String] = []
        let nsText = text as NSString
        for match in Self.expression.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let name = nsText.substring(with: match.range(at: 1))
            if !names.contains(name) { names.append(name) }
        }
        placeholders = names
    }

    var hasPlaceholders: Bool { !placeholders.isEmpty }

    /// Replaces each placeholder with its value. Placeholders without a (non-empty) value are kept as written.
    func filled(with values: [String: String]) -> String {
        let nsText = text as NSString
        var result = ""
        var cursor = 0
        for match in Self.expression.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let name = nsText.substring(with: match.range(at: 1))
            if let value = values[name], !value.isEmpty {
                result += value
            } else {
                result += nsText.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }
}
