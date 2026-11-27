import Foundation

enum CodeLanguage: String, Sendable, CaseIterable {
    case json, swift, python, javascript, typescript, shell, sql, html, css, go, rust, java, c, ruby

    var displayName: String {
        switch self {
        case .json: "JSON"
        case .swift: "Swift"
        case .python: "Python"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .shell: "Shell"
        case .sql: "SQL"
        case .html: "HTML"
        case .css: "CSS"
        case .go: "Go"
        case .rust: "Rust"
        case .java: "Java"
        case .c: "C"
        case .ruby: "Ruby"
        }
    }
}

/// Basic, offline heuristics that decide whether text is source code and guess its language.
///
/// Intentionally simple: it scores language-specific constructs and the "shape" of the text.
/// It is a classification hint for previews, not a parser.
enum CodeDetector {
    private struct Signal: Sendable {
        let language: CodeLanguage
        let weight: Int
        let expression: NSRegularExpression
    }

    private static func signal(
        _ language: CodeLanguage, _ weight: Int, _ pattern: String, caseInsensitive: Bool = false
    )
        -> Signal
    {
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if caseInsensitive { options.insert(.caseInsensitive) }
        // Patterns are constants; a failure is a programming error caught by unit tests.
        return Signal(
            language: language, weight: weight, expression: try! NSRegularExpression(pattern: pattern, options: options))
    }

    private static let signals: [Signal] = [
        // Swift
        signal(.swift, 3, #"^\s*import (SwiftUI|Foundation|UIKit|AppKit|Combine|SwiftData)\s*$"#),
        signal(.swift, 3, #"\bfunc\s+\w+\s*(<[^>]*>)?\s*\([^)]*\)\s*(async\s+)?(throws\s+)?(->\s*[\w<>\[\]?.]+\s*)?\{"#),
        signal(.swift, 2, #"\bguard\s+.+\belse\s*\{"#),
        signal(.swift, 2, #"^\s*(let|var)\s+\w+\s*:\s*[A-Z]\w*"#),
        signal(.swift, 2, #"^\s*(struct|enum|protocol|extension)\s+\w+.*\{\s*$"#),
        signal(.swift, 2, #"@(MainActor|State|Published|Observable|objc)\b"#),
        // Python
        signal(.python, 3, #"^\s*def\s+\w+\s*\(.*\)\s*(->\s*[\w\[\], .]+)?:\s*$"#),
        signal(.python, 3, #"^\s*from\s+[\w.]+\s+import\s+\w+"#),
        signal(.python, 2, #"^\s*class\s+\w+(\(.*\))?:\s*$"#),
        signal(.python, 2, #"^\s*(if|elif|for|while|with|try|except)\b.*:\s*$"#),
        signal(.python, 2, #"\bprint\(|\bself\.\w+|__name__\s*==\s*['"]__main__['"]"#),
        // JavaScript / TypeScript
        signal(.javascript, 3, #"\bconsole\.(log|error|warn)\("#),
        signal(.javascript, 2, #"^\s*(const|let|var)\s+\w+\s*=\s*"#),
        signal(.javascript, 2, #"\bfunction\s*\w*\s*\([^)]*\)\s*\{"#),
        signal(.javascript, 2, #"\([^)]*\)\s*=>\s*[{(]?"#),
        signal(.javascript, 2, #"^\s*(import .+ from ['"]|export (default |const |function ))"#),
        signal(.javascript, 1, #"\brequire\(['"]"#),
        signal(.typescript, 3, #"^\s*(export\s+)?(interface|type)\s+\w+\s*(=|\{)"#),
        signal(.typescript, 3, #":\s*(string|number|boolean|void|unknown|any)(\[\])?\s*[;,)=]"#),
        // Shell
        signal(.shell, 4, #"^#!\s*/(usr/)?bin/(env\s+)?(ba|z|fi)?sh\b"#),
        signal(
            .shell, 2,
            #"^\s*(\$\s+)?(sudo|brew|git|npm|npx|yarn|pnpm|pip3?|cd|ls|echo|export|curl|wget|grep|chmod|chown|mkdir|rm|mv|cp|docker|kubectl|xcodebuild|swift|make|ssh|scp|tar|cat|sed|awk)\s+\S"#
        ),
        signal(.shell, 2, #"\s(\|\||&&|\|)\s+\w|\s-{1,2}[a-zA-Z][\w-]*(=\S+)?(\s|$)"#),
        signal(.shell, 1, #"\$\{?\w+\}?"#),
        // SQL
        // Uppercase keywords are a strong signal; lowercase needs an SQL-shaped column list.
        signal(.sql, 4, #"\bSELECT\s+(DISTINCT\s+)?[\w*."`()]+(\s*,\s*[\w*."`()]+)*\s+FROM\s+[\w."`]+"#),
        signal(
            .sql, 4, #"\bselect\s+(\*|[\w.]+(\s*,\s*[\w.]+)+|[\w.]+)\s+from\s+[\w.]+\s*(where|join|order|group|limit|;|$)"#,
            caseInsensitive: true),
        signal(.sql, 4, #"\binsert\s+into\s+[\w."`]+\s*(\(|values\b|select\b)"#, caseInsensitive: true),
        signal(.sql, 4, #"\bdelete\s+from\s+[\w."`]+\s*(where\b|;|$)"#, caseInsensitive: true),
        signal(
            .sql, 4,
            #"\b(create|alter|drop)\s+(table|index|view)\s+(if\s+(not\s+)?exists\s+)?[\w."`]+\s*(\(|;|$|add\b|rename\b)"#,
            caseInsensitive: true),
        signal(.sql, 3, #"\bupdate\s+\w+\s+set\b"#, caseInsensitive: true),
        signal(.sql, 1, #"\b(where|join|group\s+by|order\s+by|limit)\b"#, caseInsensitive: true),
        // HTML / XML
        signal(.html, 4, #"<!DOCTYPE html|<html[\s>]"#, caseInsensitive: true),
        signal(
            .html, 2, #"</?(div|span|body|head|section|p|a|ul|li|table|tr|td|button|input|script|style)(\s[^>]*)?>"#,
            caseInsensitive: true),
        signal(.html, 2, #"<\?xml\s+version="#),
        // CSS
        signal(.css, 3, #"^\s*([.#]?[\w-]+(\s*[,>+~]\s*[.#]?[\w-]+)*|@media[^{]*)\s*\{\s*$"#),
        signal(.css, 2, #"^\s*[a-z-]+\s*:\s*[^;{}]+;\s*$"#),
        // Go
        signal(.go, 4, #"^\s*package\s+\w+\s*$"#),
        signal(.go, 3, #"\bfunc\s+(\(\w+\s+\*?\w+\)\s+)?\w+\([^)]*\)\s*[\w()*\[\], ]*\{"#),
        signal(.go, 2, #"\w+\s*:=\s*"#),
        signal(.go, 2, #"\bfmt\.\w+\("#),
        // Rust
        signal(.rust, 3, #"\bfn\s+\w+\s*(<[^>]*>)?\s*\([^)]*\)\s*(->\s*[^{]+)?\{"#),
        signal(.rust, 3, #"\blet\s+mut\s+\w+"#),
        signal(.rust, 2, #"\b(impl|pub\s+fn|use\s+\w+::|println!|match\s+\w+\s*\{)"#),
        // Java
        signal(.java, 3, #"\bpublic\s+(static\s+)?(final\s+)?(class|void|int|String)\b"#),
        signal(.java, 2, #"\bSystem\.out\.println\("#),
        // C / C++
        signal(.c, 4, #"^\s*#include\s*[<"][\w./]+[>"]"#),
        signal(.c, 2, #"\bint\s+main\s*\("#),
        signal(.c, 1, #"\b(printf|malloc|sizeof)\s*\("#),
        // Ruby
        signal(.ruby, 3, #"^\s*def\s+\w+[?!]?(\(.*\))?\s*$"#),
        signal(.ruby, 2, #"^\s*end\s*$"#),
        signal(.ruby, 2, #"\bputs\s+|\.each\s+do\s*\|"#),
    ]

    /// Maximum characters inspected; large text is classified from its beginning.
    static let sampleLimit = 20_000

    static func detect(_ text: String) -> CodeLanguage? {
        let sample = String(text.prefix(sampleLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.count >= 2 else { return nil }
        if isJSON(sample, fullTextLength: text.utf8.count) { return .json }

        let range = NSRange(sample.startIndex..., in: sample)
        var scores: [CodeLanguage: Int] = [:]
        for signal in signals {
            let matches = min(signal.expression.numberOfMatches(in: sample, range: range), 3)
            if matches > 0 { scores[signal.language, default: 0] += signal.weight * matches }
        }
        // TypeScript is a superset of JavaScript: JavaScript evidence supports it too.
        if let typeScript = scores[.typescript], typeScript > 0 {
            scores[.typescript] = typeScript + (scores[.javascript] ?? 0)
        }
        guard let (language, score) = scores.max(by: { $0.value < $1.value }) else { return nil }

        let lines = sample.split(separator: "\n", omittingEmptySubsequences: true)
        let structure = structuralRatio(lines)
        let threshold: Int
        if lines.count <= 1 {
            threshold = 4
        } else if structure >= 0.3 {
            threshold = 3
        } else {
            threshold = 5
        }
        return score >= threshold ? language : nil
    }

    /// Fraction of lines that look structurally like code (indentation, terminators, braces).
    static func structuralRatio(_ lines: [Substring]) -> Double {
        guard !lines.isEmpty else { return 0 }
        let codeLike = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let last = trimmed.last else { return false }
            return line.hasPrefix("    ") || line.hasPrefix("\t") || ";{}),:".contains(last) || trimmed.hasPrefix("//")
                || trimmed.hasPrefix("#") || trimmed == "}"
        }
        return Double(codeLike.count) / Double(lines.count)
    }

    private static func isJSON(_ sample: String, fullTextLength: Int) -> Bool {
        guard let first = sample.first, let last = sample.last,
            (first == "{" && last == "}") || (first == "[" && last == "]")
        else { return false }
        guard sample.count > 2 else { return false }
        // When the sample is the whole text, validate it; for very large text, trust its shape.
        if fullTextLength <= sampleLimit {
            return (try? JSONSerialization.jsonObject(with: Data(sample.utf8))) != nil
        }
        return sample.contains("\":")
    }
}
