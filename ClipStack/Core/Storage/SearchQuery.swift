import Foundation

/// A parsed search string.
///
/// Free words must all match (AND), in content or title. Supported filters:
///
/// | Token | Meaning |
/// |---|---|
/// | `"two words"` | exact phrase |
/// | `app:safari` | source application name or bundle ID contains "safari" |
/// | `type:image` | kind: `text`, `rich`, `code`, `link`/`url`, `image`/`img`, `file`, `color` |
/// | `is:pinned` | pinned items only |
/// | `is:snippet` | snippets only; `is:command`, `is:sql`, `is:prompt` for one category |
/// | `after:2026-11-01`, `before:2026-11-20` | last copied after / before a date |
/// | `after:7d`, `after:today`, `after:yesterday` | relative dates |
///
/// Unknown `key:value` tokens (such as URLs) are treated as ordinary words.
struct SearchQuery: Sendable, Equatable {
    /// Lower-cased words or phrases; at most `maxTerms`.
    var terms: [String] = []
    var app: String?
    var kinds: [ContentKind] = []
    var pinnedOnly = false
    var snippetsOnly = false
    /// Restricts results to snippets of one category.
    var snippetCategory: SnippetCategory?
    var after: Date?
    var before: Date?

    static let maxTerms = 4

    var isEmpty: Bool {
        terms.isEmpty && app == nil && kinds.isEmpty && !pinnedOnly && !snippetsOnly && after == nil && before == nil
    }

    var hasFilterTokens: Bool {
        app != nil || !kinds.isEmpty || pinnedOnly || snippetsOnly || after != nil || before != nil
    }

    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> SearchQuery {
        var query = SearchQuery()
        for token in tokenize(text) {
            if token.quoted {
                query.append(term: token.text)
                continue
            }
            let parts = token.text.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, !parts[1].isEmpty else {
                query.append(term: token.text)
                continue
            }
            let (key, value) = (parts[0].lowercased(), parts[1].lowercased())
            switch key {
            case "app", "from":
                query.app = value
            case "type", "kind":
                if let kinds = kinds(for: value) {
                    for kind in kinds where !query.kinds.contains(kind) { query.kinds.append(kind) }
                } else {
                    query.append(term: token.text)
                }
            case "is" where value == "pinned":
                query.pinnedOnly = true
            case "is" where value == "snippet" || value == "snippets":
                query.snippetsOnly = true
            case "is" where Self.snippetCategory(for: value) != nil:
                query.snippetsOnly = true
                query.snippetCategory = Self.snippetCategory(for: value)
            case "after", "since":
                if let date = date(value, now: now, calendar: calendar) {
                    query.after = date
                } else {
                    query.append(term: token.text)
                }
            case "before", "until":
                if let date = date(value, now: now, calendar: calendar) {
                    query.before = date
                } else {
                    query.append(term: token.text)
                }
            default:
                query.append(term: token.text)
            }
        }
        return query
    }

    private mutating func append(term: String) {
        let normalized = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, !terms.contains(normalized) else { return }
        if terms.count < Self.maxTerms {
            terms.append(normalized)
        } else {
            // Beyond the limit, extra words narrow the last term instead of being dropped silently.
            terms[terms.count - 1] += " " + normalized
        }
    }

    private static func snippetCategory(for value: String) -> SnippetCategory? {
        switch value {
        case "command", "commands", "cmd", "shell": .command
        case "sql", "query": .sql
        case "prompt", "prompts": .prompt
        default: nil
        }
    }

    private static func kinds(for value: String) -> [ContentKind]? {
        switch value {
        case "text", "txt": [.text, .richText]
        case "rich", "richtext", "rtf": [.richText]
        case "code": [.code]
        case "link", "url", "links": [.link]
        case "image", "img", "images", "screenshot": [.image]
        case "file", "files": [.file]
        case "color", "colour", "colors": [.color]
        default: nil
        }
    }

    private static func date(_ value: String, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch value {
        case "today": return today
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
        default: break
        }
        if let last = value.last, let amount = Int(value.dropLast()), amount >= 0 {
            switch last {
            case "h": return calendar.date(byAdding: .hour, value: -amount, to: now)
            case "d": return calendar.date(byAdding: .day, value: -amount, to: today)
            case "w": return calendar.date(byAdding: .day, value: -7 * amount, to: today)
            case "m": return calendar.date(byAdding: .month, value: -amount, to: today)
            default: break
            }
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private struct Token {
        let text: String
        let quoted: Bool
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var inQuotes = false
        func flush(quoted: Bool) {
            if !current.isEmpty { tokens.append(Token(text: current, quoted: quoted)) }
            current = ""
        }
        for character in text {
            if character == "\"" || character == "“" || character == "”" {
                flush(quoted: inQuotes)
                inQuotes.toggle()
            } else if character.isWhitespace && !inQuotes {
                flush(quoted: false)
            } else {
                current.append(character)
            }
        }
        flush(quoted: inQuotes)
        return tokens
    }
}
