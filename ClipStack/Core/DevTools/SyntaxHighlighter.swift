import Foundation

/// A highlighted span of source text (UTF-16 range).
struct SyntaxToken: Equatable, Sendable {
    enum Kind: String, Sendable, CaseIterable {
        case keyword, string, number, comment, type, function, key, tag, attribute, variable, literal
    }

    let range: NSRange
    let kind: Kind
}

/// Lightweight, offline syntax highlighting.
///
/// A single-pass lexer per language family (comments, strings, numbers, keywords, types, calls),
/// not a parser: good enough to make code readable in previews and the developer tools, and fast
/// enough to run on every keystroke for typical snippets. Text beyond `maxLength` is not highlighted.
enum SyntaxHighlighter {
    static let maxLength = 200_000

    static func tokens(in text: String, language: CodeLanguage) -> [SyntaxToken] {
        let characters = Array(text.utf16.prefix(maxLength))
        switch language {
        case .html:
            var lexer = MarkupLexer(characters: characters)
            return lexer.run()
        default:
            var lexer = Lexer(characters: characters, spec: LanguageSpec.spec(for: language))
            return lexer.run()
        }
    }

    // MARK: Language rules

    struct LanguageSpec: Sendable {
        var lineComments: [String] = []
        var blockComment: (open: String, close: String)?
        var quotes: Set<UInt16> = [0x22, 0x27]  // " '
        /// Quotes whose strings may span lines.
        var multilineQuotes: Set<UInt16> = [0x60]  // `
        var keywords: Set<String> = []
        var literals: Set<String> = ["true", "false", "null", "nil", "None", "True", "False"]
        var caseInsensitive = false
        /// Capitalised identifiers are types (Swift, Java, Go …).
        var capitalizedTypes = true
        /// `$NAME` / `${…}` variables (shell, PHP-like).
        var dollarVariables = false
        /// `@attribute` (Swift), decorators (Python).
        var atAttributes = false
        /// A string followed by `:` is a key (JSON).
        var stringKeys = false
        /// `identifier:` is a key / property (CSS, YAML-like).
        var identifierKeys = false

        static func spec(for language: CodeLanguage) -> LanguageSpec {
            switch language {
            case .json:
                return LanguageSpec(quotes: [0x22], multilineQuotes: [], keywords: [], capitalizedTypes: false, stringKeys: true)
            case .swift:
                return LanguageSpec(
                    lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22], multilineQuotes: [],
                    keywords: Keywords.swift, atAttributes: true)
            case .python:
                return LanguageSpec(
                    lineComments: ["#"], quotes: [0x22, 0x27], multilineQuotes: [], keywords: Keywords.python, atAttributes: true)
            case .javascript, .typescript:
                return LanguageSpec(
                    lineComments: ["//"], blockComment: ("/*", "*/"), keywords: Keywords.javascript, atAttributes: true)
            case .shell:
                return LanguageSpec(
                    lineComments: ["#"], quotes: [0x22, 0x27], multilineQuotes: [0x60], keywords: Keywords.shell,
                    capitalizedTypes: false, dollarVariables: true)
            case .sql:
                return LanguageSpec(
                    lineComments: ["--"], blockComment: ("/*", "*/"), quotes: [0x27, 0x22], multilineQuotes: [],
                    keywords: Keywords.sql, literals: ["null", "true", "false"], caseInsensitive: true,
                    capitalizedTypes: false)
            case .css:
                return LanguageSpec(
                    blockComment: ("/*", "*/"), multilineQuotes: [], keywords: ["important", "media", "import", "keyframes"],
                    capitalizedTypes: false, atAttributes: true, identifierKeys: true)
            case .go:
                return LanguageSpec(lineComments: ["//"], blockComment: ("/*", "*/"), keywords: Keywords.go)
            case .rust:
                return LanguageSpec(
                    lineComments: ["//"], blockComment: ("/*", "*/"), quotes: [0x22], multilineQuotes: [], keywords: Keywords.rust
                )
            case .java:
                return LanguageSpec(
                    lineComments: ["//"], blockComment: ("/*", "*/"), multilineQuotes: [], keywords: Keywords.java,
                    atAttributes: true)
            case .c:
                return LanguageSpec(
                    lineComments: ["//"], blockComment: ("/*", "*/"), multilineQuotes: [], keywords: Keywords.c,
                    capitalizedTypes: false)
            case .ruby:
                return LanguageSpec(lineComments: ["#"], keywords: Keywords.ruby, literals: ["true", "false", "nil"])
            case .html:
                return LanguageSpec()
            }
        }
    }

    // MARK: General lexer

    private struct Lexer {
        let characters: [UInt16]
        let spec: LanguageSpec
        var tokens: [SyntaxToken] = []
        var index = 0
        private let lineComments: [[UInt16]]
        private let blockOpen: [UInt16]?
        private let blockClose: [UInt16]?

        init(characters: [UInt16], spec: LanguageSpec) {
            self.characters = characters
            self.spec = spec
            lineComments = spec.lineComments.map { Array($0.utf16) }
            blockOpen = spec.blockComment.map { Array($0.open.utf16) }
            blockClose = spec.blockComment.map { Array($0.close.utf16) }
        }

        mutating func run() -> [SyntaxToken] {
            while index < characters.count {
                let character = characters[index]
                if let open = blockOpen, let close = blockClose, matches(open, at: index) {
                    let start = index
                    index += open.count
                    while index < characters.count, !matches(close, at: index) { index += 1 }
                    index = min(index + close.count, characters.count)
                    add(start, .comment)
                } else if let comment = lineComments.first(where: { matches($0, at: index) }),
                    !(comment == [0x23] && isShebangOrHashInWord(at: index))
                {
                    let start = index
                    while index < characters.count, characters[index] != 0x0A { index += 1 }
                    add(start, .comment)
                } else if spec.quotes.contains(character) || spec.multilineQuotes.contains(character) {
                    lexString(quote: character)
                } else if spec.dollarVariables, character == 0x24 {  // $
                    lexVariable()
                } else if spec.atAttributes, character == 0x40, index + 1 < characters.count,
                    isIdentifierStart(characters[index + 1])
                {
                    let start = index
                    index += 1
                    while index < characters.count, isIdentifierPart(characters[index]) { index += 1 }
                    add(start, .attribute)
                } else if isDigit(character) || (character == 0x23 && spec.identifierKeys) {  // number, or #hex in CSS
                    if index > 0, isIdentifierPart(characters[index - 1]) {
                        index += 1
                        continue
                    }
                    let start = index
                    index += 1
                    while index < characters.count, isNumberPart(characters[index]) { index += 1 }
                    add(start, .number)
                } else if isIdentifierStart(character) {
                    lexIdentifier()
                } else {
                    index += 1
                }
            }
            return tokens
        }

        private mutating func lexString(quote: UInt16) {
            let start = index
            let multiline = spec.multilineQuotes.contains(quote) || isTripleQuote(at: index)
            let triple = isTripleQuote(at: index)
            index += triple ? 3 : 1
            while index < characters.count {
                let character = characters[index]
                if character == 0x5C {  // backslash escape
                    index += 2
                    continue
                }
                if triple {
                    if isTripleQuote(at: index), characters[index] == quote {
                        index += 3
                        break
                    }
                } else if character == quote {
                    index += 1
                    break
                }
                if character == 0x0A, !multiline { break }
                index += 1
            }
            index = min(index, characters.count)
            var kind: SyntaxToken.Kind = .string
            if spec.stringKeys, nextNonSpace(from: index) == 0x3A { kind = .key }  // :
            add(start, kind)
        }

        private mutating func lexVariable() {
            let start = index
            index += 1
            if index < characters.count, characters[index] == 0x7B {  // ${…}
                while index < characters.count, characters[index] != 0x7D, characters[index] != 0x0A { index += 1 }
                index = min(index + 1, characters.count)
            } else {
                while index < characters.count, isIdentifierPart(characters[index]) || isSpecialShellVariable(characters[index]) {
                    index += 1
                    if isSpecialShellVariable(characters[index - 1]) { break }
                }
            }
            if index - start > 1 { add(start, .variable) }
        }

        private mutating func lexIdentifier() {
            let start = index
            while index < characters.count, isIdentifierPart(characters[index]) { index += 1 }
            let word = String(decoding: characters[start..<index], as: UTF16.self)
            let lookup = spec.caseInsensitive ? word.lowercased() : word
            if spec.keywords.contains(lookup) {
                add(start, .keyword)
            } else if spec.literals.contains(spec.caseInsensitive ? lookup : word) {
                add(start, .literal)
            } else if spec.identifierKeys, nextNonSpace(from: index) == 0x3A {
                add(start, .key)
            } else if nextNonSpace(from: index) == 0x28 {  // (
                add(start, .function)
            } else if spec.capitalizedTypes, let first = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first)
            {
                add(start, .type)
            }
        }

        // MARK: Helpers

        private mutating func add(_ start: Int, _ kind: SyntaxToken.Kind) {
            guard index > start else { return }
            tokens.append(SyntaxToken(range: NSRange(location: start, length: index - start), kind: kind))
        }

        private func matches(_ sequence: [UInt16], at position: Int) -> Bool {
            guard position + sequence.count <= characters.count else { return false }
            for (offset, value) in sequence.enumerated() where characters[position + offset] != value { return false }
            return true
        }

        private func isTripleQuote(at position: Int) -> Bool {
            guard position + 2 < characters.count else { return false }
            let character = characters[position]
            return (character == 0x22 || character == 0x27) && characters[position + 1] == character
                && characters[position + 2] == character
        }

        /// In shell, `#` starts a comment only at the start of a word (`a#b` and `$#` are not comments).
        private func isShebangOrHashInWord(at position: Int) -> Bool {
            guard position > 0 else { return false }
            let previous = characters[position - 1]
            return !(previous == 0x20 || previous == 0x09 || previous == 0x0A || previous == 0x3B)
        }

        private func nextNonSpace(from position: Int) -> UInt16? {
            var cursor = position
            while cursor < characters.count, characters[cursor] == 0x20 || characters[cursor] == 0x09 { cursor += 1 }
            return cursor < characters.count ? characters[cursor] : nil
        }

        private func isDigit(_ character: UInt16) -> Bool { character >= 0x30 && character <= 0x39 }

        private func isNumberPart(_ character: UInt16) -> Bool {
            isDigit(character) || character == 0x2E || character == 0x5F || (character >= 0x41 && character <= 0x46)
                || (character >= 0x61 && character <= 0x7A) || character == 0x25  // hex digits, x, e, units, %
        }

        private func isIdentifierStart(_ character: UInt16) -> Bool {
            (character >= 0x41 && character <= 0x5A) || (character >= 0x61 && character <= 0x7A) || character == 0x5F
                || character > 0x7F
        }

        private func isIdentifierPart(_ character: UInt16) -> Bool {
            isIdentifierStart(character) || isDigit(character) || (spec.identifierKeys && character == 0x2D)
        }

        private func isSpecialShellVariable(_ character: UInt16) -> Bool {
            // $? $# $@ $* $! $$ $0-9
            [0x3F, 0x23, 0x40, 0x2A, 0x21, 0x24].contains(character)
        }
    }

    // MARK: Markup

    /// HTML / XML: comments, tag names, attribute names and attribute values.
    private struct MarkupLexer {
        let characters: [UInt16]
        var tokens: [SyntaxToken] = []
        var index = 0

        mutating func run() -> [SyntaxToken] {
            while index < characters.count {
                if matches("<!--") {
                    let start = index
                    while index < characters.count, !matches("-->") { index += 1 }
                    index = min(index + 3, characters.count)
                    tokens.append(SyntaxToken(range: NSRange(location: start, length: index - start), kind: .comment))
                } else if characters[index] == 0x3C {  // <
                    lexTag()
                } else {
                    index += 1
                }
            }
            return tokens
        }

        private mutating func lexTag() {
            index += 1
            if index < characters.count, characters[index] == 0x2F || characters[index] == 0x21 || characters[index] == 0x3F {
                index += 1
            }
            let nameStart = index
            while index < characters.count, isNamePart(characters[index]) { index += 1 }
            guard index > nameStart else { return }
            tokens.append(SyntaxToken(range: NSRange(location: nameStart, length: index - nameStart), kind: .tag))
            while index < characters.count, characters[index] != 0x3E {  // >
                let character = characters[index]
                if character == 0x22 || character == 0x27 {
                    let start = index
                    index += 1
                    while index < characters.count, characters[index] != character { index += 1 }
                    index = min(index + 1, characters.count)
                    tokens.append(SyntaxToken(range: NSRange(location: start, length: index - start), kind: .string))
                } else if isNamePart(character) {
                    let start = index
                    while index < characters.count, isNamePart(characters[index]) { index += 1 }
                    tokens.append(SyntaxToken(range: NSRange(location: start, length: index - start), kind: .attribute))
                } else if character == 0x3C {
                    return  // malformed: a new tag starts
                } else {
                    index += 1
                }
            }
            index = min(index + 1, characters.count)
        }

        private func matches(_ string: String) -> Bool {
            let sequence = Array(string.utf16)
            guard index + sequence.count <= characters.count else { return false }
            return Array(characters[index..<(index + sequence.count)]) == sequence
        }

        private func isNamePart(_ character: UInt16) -> Bool {
            (character >= 0x41 && character <= 0x5A) || (character >= 0x61 && character <= 0x7A)
                || (character >= 0x30 && character <= 0x39) || character == 0x2D || character == 0x5F || character == 0x3A
                || character == 0x2E
        }
    }

    // MARK: Keywords

    private enum Keywords {
        static let swift: Set<String> = [
            "actor", "as", "associatedtype", "async", "await", "break", "case", "catch", "class", "continue", "default",
            "defer", "deinit", "do", "else", "enum", "extension", "fallthrough", "fileprivate", "final", "for", "func",
            "guard", "if", "import", "in", "init", "inout", "internal", "is", "lazy", "let", "mutating", "nonisolated",
            "open", "operator", "override", "private", "protocol", "public", "repeat", "rethrows", "return", "self",
            "Self", "some", "any", "static", "struct", "subscript", "super", "switch", "throw", "throws", "try", "typealias",
            "var", "weak", "where", "while", "consuming", "borrowing", "sending",
        ]
        static let python: Set<String> = [
            "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif", "else", "except",
            "finally", "for", "from", "global", "if", "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass",
            "raise", "return", "try", "while", "with", "yield", "self", "match", "case",
        ]
        static let javascript: Set<String> = [
            "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete", "do",
            "else", "export", "extends", "finally", "for", "from", "function", "if", "import", "in", "instanceof", "interface",
            "let", "new", "of", "return", "static", "super", "switch", "this", "throw", "try", "type", "typeof", "var",
            "void", "while", "with", "yield", "enum", "implements", "private", "public", "protected", "readonly", "as",
            "undefined",
        ]
        static let shell: Set<String> = [
            "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in", "function",
            "return", "export", "local", "readonly", "unset", "source", "alias", "sudo", "cd", "echo", "exit", "set", "eval",
            "exec", "trap", "shift",
        ]
        static let sql: Set<String> = [
            "select", "from", "where", "and", "or", "not", "insert", "into", "values", "update", "set", "delete", "create",
            "table", "view", "index", "drop", "alter", "add", "column", "primary", "key", "foreign", "references", "join",
            "inner", "left", "right", "outer", "full", "cross", "on", "as", "group", "by", "order", "having", "limit",
            "offset", "distinct", "union", "all", "case", "when", "then", "else", "end", "in", "is", "like", "ilike",
            "between", "exists", "asc", "desc", "with", "returning", "default", "unique", "constraint", "if", "begin",
            "commit", "rollback", "transaction", "count", "sum", "avg", "min", "max", "coalesce", "cast", "varchar", "text",
            "integer", "int", "bigint", "boolean", "timestamp", "date", "serial", "uuid", "jsonb", "json", "using", "over",
            "partition", "window", "lateral", "upsert", "conflict", "do", "nothing", "truncate", "grant", "revoke",
        ]
        static let go: Set<String> = [
            "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for", "func", "go",
            "goto", "if", "import", "interface", "map", "package", "range", "return", "select", "struct", "switch", "type",
            "var", "string", "int", "int64", "bool", "error", "byte", "rune", "float64", "any",
        ]
        static let rust: Set<String> = [
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern", "fn", "for", "if",
            "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "self", "Self", "static",
            "struct", "super", "trait", "type", "unsafe", "use", "where", "while",
        ]
        static let java: Set<String> = [
            "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class", "const", "continue",
            "default", "do", "double", "else", "enum", "extends", "final", "finally", "float", "for", "if", "implements",
            "import", "instanceof", "int", "interface", "long", "new", "package", "private", "protected", "public",
            "return", "short", "static", "super", "switch", "synchronized", "this", "throw", "throws", "try", "var", "void",
            "volatile", "while", "record", "val", "fun", "override", "when", "object",
        ]
        static let c: Set<String> = [
            "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum", "extern",
            "float", "for", "goto", "if", "inline", "int", "long", "register", "return", "short", "signed", "sizeof",
            "static", "struct", "switch", "typedef", "union", "unsigned", "void", "volatile", "while", "class",
            "namespace", "template", "typename", "public", "private", "protected", "virtual", "new", "delete", "include",
            "define", "nullptr", "bool", "auto",
        ]
        static let ruby: Set<String> = [
            "alias", "and", "begin", "break", "case", "class", "def", "defined?", "do", "else", "elsif", "end", "ensure",
            "for", "if", "in", "module", "next", "not", "or", "redo", "rescue", "retry", "return", "self", "super", "then",
            "undef", "unless", "until", "when", "while", "yield", "require", "attr_accessor", "puts",
        ]
    }
}
