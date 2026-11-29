import Foundation

/// Options for the regex tool, mapped to `NSRegularExpression` (ICU syntax).
struct RegexOptions: OptionSet, Sendable, Hashable {
    let rawValue: Int

    static let ignoreCase = RegexOptions(rawValue: 1 << 0)
    /// `^` and `$` match at line breaks.
    static let anchorsMatchLines = RegexOptions(rawValue: 1 << 1)
    /// `.` also matches line breaks.
    static let dotMatchesLineBreaks = RegexOptions(rawValue: 1 << 2)

    var expressionOptions: NSRegularExpression.Options {
        var options: NSRegularExpression.Options = []
        if contains(.ignoreCase) { options.insert(.caseInsensitive) }
        if contains(.anchorsMatchLines) { options.insert(.anchorsMatchLines) }
        if contains(.dotMatchesLineBreaks) { options.insert(.dotMatchesLineSeparators) }
        return options
    }
}

/// One match: the whole range and its capture groups (UTF-16 ranges, for text views).
struct RegexMatch: Equatable, Sendable {
    let range: NSRange
    /// Capture groups 1…n; `nil` for a group that did not participate.
    let groups: [NSRange?]

    func text(in source: String) -> String {
        (source as NSString).substring(with: range)
    }

    func groupText(_ index: Int, in source: String) -> String? {
        guard index < groups.count, let range = groups[index] else { return nil }
        return (source as NSString).substring(with: range)
    }
}

struct RegexPatternError: Error, Equatable, Sendable {
    let message: String
}

/// A compiled pattern. `NSRegularExpression` is immutable and thread-safe.
struct RegexPattern: @unchecked Sendable {
    let source: String
    let options: RegexOptions
    private let expression: NSRegularExpression

    /// Matching one text stops after this long, so a pathological pattern cannot hang the tool.
    static let timeLimit: Duration = .milliseconds(500)

    init(_ source: String, options: RegexOptions = []) throws(RegexPatternError) {
        guard !source.isEmpty else { throw RegexPatternError(message: "Enter a pattern") }
        do {
            expression = try NSRegularExpression(pattern: source, options: options.expressionOptions)
        } catch {
            throw RegexPatternError(message: Self.describe(error, pattern: source))
        }
        self.source = source
        self.options = options
    }

    var captureGroupCount: Int { expression.numberOfCaptureGroups }

    /// Up to `limit` matches in `text`. Empty matches are skipped (they highlight nothing).
    func matches(in text: String, limit: Int = 1_000) -> [RegexMatch] {
        var results: [RegexMatch] = []
        let clock = ContinuousClock()
        let deadline = clock.now + Self.timeLimit
        let whole = NSRange(location: 0, length: (text as NSString).length)
        expression.enumerateMatches(in: text, options: [.reportProgress], range: whole) { result, _, stop in
            if clock.now > deadline {
                stop.pointee = true
                return
            }
            guard let result, result.range.length > 0 else { return }
            let groups: [NSRange?] = (0..<expression.numberOfCaptureGroups).map { index in
                let range = result.range(at: index + 1)
                return range.location == NSNotFound ? nil : range
            }
            results.append(RegexMatch(range: result.range, groups: groups))
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }

    func replacing(in text: String, with template: String) -> String {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        return expression.stringByReplacingMatches(in: text, range: whole, withTemplate: template)
    }

    private static func describe(_ error: Error, pattern: String) -> String {
        // ICU errors carry little detail; point out the most common causes.
        var open = 0
        var escaped = false
        var inClass = false
        for character in pattern {
            if escaped {
                escaped = false
                continue
            }
            switch character {
            case "\\": escaped = true
            case "[": inClass = true
            case "]": inClass = false
            case "(" where !inClass: open += 1
            case ")" where !inClass: open -= 1
            default: break
            }
        }
        if escaped { return "The pattern ends with an unfinished escape (\\)" }
        if inClass { return "A character class ([…]) is not closed" }
        if open > 0 { return "A group is not closed: missing ')'" }
        if open < 0 { return "Unmatched ')'" }
        return "Invalid regular expression"
    }
}

/// A one-line excerpt around a match, for result lists.
struct RegexExcerpt: Equatable, Sendable {
    let text: String
    /// The match within `text` (UTF-16).
    let highlight: NSRange

    static func make(text source: String, match: NSRange, context: Int = 40, maxMatchLength: Int = 120) -> RegexExcerpt {
        let string = source as NSString
        let start = max(match.location - context, 0)
        let matchLength = min(match.length, maxMatchLength)
        let end = min(match.location + matchLength + context, string.length)
        let range = string.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        var excerpt = string.substring(with: range)
        var highlightStart = match.location - range.location
        // One line: line breaks become spaces (same length, so the highlight stays aligned).
        excerpt = excerpt.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        excerpt = excerpt.replacingOccurrences(of: "\t", with: " ")
        if range.location > 0 {
            excerpt = "…" + excerpt
            highlightStart += 1
        }
        if range.location + range.length < string.length { excerpt += "…" }
        return RegexExcerpt(text: excerpt, highlight: NSRange(location: highlightStart, length: matchLength))
    }
}

/// History search results.
struct RegexSearchResult: Sendable {
    struct Hit: Sendable, Identifiable {
        let item: ClipboardItemSummary
        let matchCount: Int
        let excerpt: RegexExcerpt
        var id: UUID { item.id }
    }

    let hits: [Hit]
    let scannedCount: Int
    /// The result limit was reached; older items were not searched.
    let isTruncated: Bool
}
