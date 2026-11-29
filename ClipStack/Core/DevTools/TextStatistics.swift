import Foundation

/// Character, word, line and byte counts for a text.
struct TextStatistics: Equatable, Sendable {
    /// User-perceived characters (grapheme clusters).
    let characters: Int
    let words: Int
    /// Number of lines; a trailing line break does not start a new line. Empty text has 0 lines.
    let lines: Int
    /// UTF-8 bytes.
    let bytes: Int
    /// Characters in the longest line.
    let longestLine: Int

    init(_ text: String) {
        characters = text.count
        bytes = text.utf8.count
        var lineCount = 0
        var longest = 0
        var current = 0
        var wordCount = 0
        var inWord = false
        for character in text {
            if character.isNewline {
                lineCount += 1
                longest = max(longest, current)
                current = 0
            } else {
                current += 1
            }
            if character.isWhitespace || character.isNewline {
                inWord = false
            } else if !inWord {
                inWord = true
                wordCount += 1
            }
        }
        if current > 0 || (lineCount == 0 && !text.isEmpty) { lineCount += 1 }
        longest = max(longest, current)
        lines = lineCount
        words = wordCount
        longestLine = longest
    }

    /// "1,204 characters · 180 words · 32 lines"
    var summary: String {
        "\(characters.formatted()) \(characters == 1 ? "character" : "characters") · \(words.formatted()) \(words == 1 ? "word" : "words") · \(lines.formatted()) \(lines == 1 ? "line" : "lines")"
    }

    /// Adds bytes and the longest line, for the developer tools.
    var detailedSummary: String {
        summary + " · \(Int64(bytes).formatted(.byteCount(style: .memory))) · longest line \(longestLine.formatted())"
    }
}
