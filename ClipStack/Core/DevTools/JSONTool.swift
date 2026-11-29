import Foundation

/// A parsed JSON value that keeps the source's member order and literal spelling.
///
/// Strings and numbers keep their original text, so formatting never changes escapes or
/// number precision (unlike a round trip through `JSONSerialization`, which also reorders keys).
indirect enum JSONValue: Equatable, Sendable {
    struct Member: Equatable, Sendable {
        /// The key literal including its quotes, as written.
        let rawKey: String
        let value: JSONValue
        /// The decoded key, used for sorting and duplicate detection.
        var key: String { JSONTool.decodeStringLiteral(rawKey) ?? rawKey }
    }

    case object([Member])
    case array([JSONValue])
    /// The literal including its quotes.
    case string(String)
    /// The literal as written.
    case number(String)
    case bool(Bool)
    case null
}

/// Where and why a document is not valid JSON. `line` and `column` are 1-based; the column counts characters.
struct JSONSyntaxError: Error, Equatable, Sendable {
    let message: String
    let line: Int
    let column: Int
    /// UTF-16 offset of the error, for selecting it in a text view.
    let utf16Offset: Int

    var description: String { "Line \(line), column \(column): \(message)" }
}

/// Output layout for `JSONTool.format`.
struct JSONFormatStyle: Equatable, Sendable {
    enum Indent: String, CaseIterable, Identifiable, Sendable {
        case twoSpaces, fourSpaces, tab, minified

        var id: String { rawValue }

        var title: String {
            switch self {
            case .twoSpaces: "2 Spaces"
            case .fourSpaces: "4 Spaces"
            case .tab: "Tabs"
            case .minified: "Minified"
            }
        }

        var unit: String? {
            switch self {
            case .twoSpaces: "  "
            case .fourSpaces: "    "
            case .tab: "\t"
            case .minified: nil
            }
        }
    }

    var indent: Indent = .twoSpaces
    var sortKeys = false

    static let pretty = JSONFormatStyle()
    static let minified = JSONFormatStyle(indent: .minified)
}

/// Facts about a valid document, shown next to the validation result.
struct JSONSummary: Equatable, Sendable {
    var objects = 0
    var arrays = 0
    var keys = 0
    var maxDepth = 0
    /// Keys that appear more than once in the same object (valid JSON, but usually a mistake).
    var duplicateKeys: [String] = []

    var description: String {
        var parts = ["\(keys.formatted()) \(keys == 1 ? "key" : "keys")", "depth \(maxDepth)"]
        if arrays > 0 { parts.insert("\(arrays.formatted()) \(arrays == 1 ? "array" : "arrays")", at: 1) }
        return parts.joined(separator: " · ")
    }
}

/// JSON validation and formatting (RFC 8259), offline and order-preserving.
enum JSONTool {
    /// Deeper documents are rejected rather than risking a stack overflow.
    static let maxDepth = 512

    static func parse(_ text: String) throws(JSONSyntaxError) -> JSONValue {
        var parser = Parser(text: text)
        return try parser.parseDocument()
    }

    static func format(_ text: String, style: JSONFormatStyle = .pretty) throws(JSONSyntaxError) -> String {
        format(try parse(text), style: style)
    }

    static func format(_ value: JSONValue, style: JSONFormatStyle) -> String {
        var output = ""
        write(value, style: style, level: 0, into: &output)
        return output
    }

    static func summary(of value: JSONValue) -> JSONSummary {
        var summary = JSONSummary()
        var duplicates: [String] = []
        func visit(_ value: JSONValue, depth: Int) {
            switch value {
            case .object(let members):
                summary.objects += 1
                summary.keys += members.count
                summary.maxDepth = max(summary.maxDepth, depth + 1)
                var seen = Set<String>()
                for member in members {
                    if !seen.insert(member.key).inserted, !duplicates.contains(member.key) { duplicates.append(member.key) }
                    visit(member.value, depth: depth + 1)
                }
            case .array(let elements):
                summary.arrays += 1
                summary.maxDepth = max(summary.maxDepth, depth + 1)
                elements.forEach { visit($0, depth: depth + 1) }
            default:
                break
            }
        }
        visit(value, depth: 0)
        summary.duplicateKeys = duplicates
        return summary
    }

    /// True when text looks like it is meant to be JSON (starts with `{` or `[`).
    static func looksLikeJSON(_ text: String) -> Bool {
        guard let first = text.first(where: { !$0.isWhitespace }) else { return false }
        return first == "{" || first == "["
    }

    // MARK: Writing

    private static func write(_ value: JSONValue, style: JSONFormatStyle, level: Int, into output: inout String) {
        let unit = style.indent.unit
        func newline(_ level: Int) {
            guard let unit else { return }
            output += "\n" + String(repeating: unit, count: level)
        }
        switch value {
        case .object(let members):
            guard !members.isEmpty else {
                output += "{}"
                return
            }
            let ordered = style.sortKeys ? members.sorted { $0.key < $1.key } : members
            output += "{"
            for (index, member) in ordered.enumerated() {
                newline(level + 1)
                output += member.rawKey
                output += unit == nil ? ":" : ": "
                write(member.value, style: style, level: level + 1, into: &output)
                if index < ordered.count - 1 { output += "," }
            }
            newline(level)
            output += "}"
        case .array(let elements):
            guard !elements.isEmpty else {
                output += "[]"
                return
            }
            output += "["
            for (index, element) in elements.enumerated() {
                newline(level + 1)
                write(element, style: style, level: level + 1, into: &output)
                if index < elements.count - 1 { output += "," }
            }
            newline(level)
            output += "]"
        case .string(let literal), .number(let literal):
            output += literal
        case .bool(let flag):
            output += flag ? "true" : "false"
        case .null:
            output += "null"
        }
    }

    // MARK: String literals

    /// Decodes a string literal (with quotes). Returns `nil` if it is malformed.
    static func decodeStringLiteral(_ literal: String) -> String? {
        let scalars = Array(literal.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\"", scalars.last == "\"" else { return nil }
        var result = String.UnicodeScalarView()
        var index = 1
        let end = scalars.count - 1
        while index < end {
            let scalar = scalars[index]
            guard scalar == "\\" else {
                result.append(scalar)
                index += 1
                continue
            }
            index += 1
            guard index < end else { return nil }
            switch scalars[index] {
            case "\"": result.append("\"")
            case "\\": result.append("\\")
            case "/": result.append("/")
            case "b": result.append("\u{08}")
            case "f": result.append("\u{0C}")
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "u":
                guard let high = hexValue(scalars, from: index + 1, end: end) else { return nil }
                index += 4
                if (0xD800...0xDBFF).contains(high), index + 2 < end, scalars[index + 1] == "\\", scalars[index + 2] == "u",
                    let low = hexValue(scalars, from: index + 3, end: end), (0xDC00...0xDFFF).contains(low)
                {
                    let combined = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
                    result.append(Unicode.Scalar(UInt32(combined)) ?? "\u{FFFD}")
                    index += 6
                } else {
                    result.append(Unicode.Scalar(UInt32(high)) ?? "\u{FFFD}")
                }
            default:
                return nil
            }
            index += 1
        }
        return String(result)
    }

    private static func hexValue(_ scalars: [Unicode.Scalar], from start: Int, end: Int) -> Int? {
        guard start + 4 <= end else { return nil }
        var value = 0
        for scalar in scalars[start..<(start + 4)] {
            guard let digit = Int(String(scalar), radix: 16) else { return nil }
            value = value * 16 + digit
        }
        return value
    }

    // MARK: Parser

    /// Recursive-descent parser over UTF-8 bytes with precise error positions.
    private struct Parser {
        let text: String
        let bytes: [UInt8]
        var position = 0
        var depth = 0

        init(text: String) {
            self.text = text
            self.bytes = Array(text.utf8)
        }

        mutating func parseDocument() throws(JSONSyntaxError) -> JSONValue {
            skipWhitespace()
            // A byte-order mark is tolerated (common in files saved by Windows editors).
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
                position = 3
                skipWhitespace()
            }
            guard position < bytes.count else { throw error("The text is empty") }
            let value = try parseValue()
            skipWhitespace()
            guard position >= bytes.count else {
                throw error("Unexpected content after the end of the JSON value")
            }
            return value
        }

        private mutating func parseValue() throws(JSONSyntaxError) -> JSONValue {
            guard position < bytes.count else { throw error("Unexpected end of text; a value is missing") }
            switch bytes[position] {
            case UInt8(ascii: "{"): return try parseObject()
            case UInt8(ascii: "["): return try parseArray()
            case UInt8(ascii: "\""): return .string(try parseString())
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try parseNumber())
            case UInt8(ascii: "t"): return try parseLiteral("true", .bool(true))
            case UInt8(ascii: "f"): return try parseLiteral("false", .bool(false))
            case UInt8(ascii: "n"): return try parseLiteral("null", .null)
            case UInt8(ascii: "'"): throw error("Strings must use double quotes")
            case UInt8(ascii: "}"), UInt8(ascii: "]"): throw error("A value is missing before '\(character(at: position))'")
            default: throw error("Unexpected character '\(character(at: position))'")
            }
        }

        private mutating func parseObject() throws(JSONSyntaxError) -> JSONValue {
            try enter()
            position += 1  // {
            var members: [JSONValue.Member] = []
            skipWhitespace()
            if peek(UInt8(ascii: "}")) {
                position += 1
                depth -= 1
                return .object([])
            }
            while true {
                skipWhitespace()
                guard position < bytes.count else { throw error("Unexpected end of text; the object is not closed with '}'") }
                switch bytes[position] {
                case UInt8(ascii: "\""): break
                case UInt8(ascii: "}"): throw error("Trailing comma before '}' is not allowed")
                case UInt8(ascii: "'"): throw error("Keys must use double quotes")
                default: throw error("Expected a key in double quotes")
                }
                let key = try parseString()
                skipWhitespace()
                guard peek(UInt8(ascii: ":")) else { throw error("Expected ':' after the key \(key)") }
                position += 1
                skipWhitespace()
                let value = try parseValue()
                members.append(JSONValue.Member(rawKey: key, value: value))
                skipWhitespace()
                guard position < bytes.count else { throw error("Unexpected end of text; the object is not closed with '}'") }
                if bytes[position] == UInt8(ascii: ",") {
                    position += 1
                    continue
                }
                if bytes[position] == UInt8(ascii: "}") {
                    position += 1
                    depth -= 1
                    return .object(members)
                }
                throw error("Expected ',' or '}' after an object member")
            }
        }

        private mutating func parseArray() throws(JSONSyntaxError) -> JSONValue {
            try enter()
            position += 1  // [
            var elements: [JSONValue] = []
            skipWhitespace()
            if peek(UInt8(ascii: "]")) {
                position += 1
                depth -= 1
                return .array([])
            }
            while true {
                skipWhitespace()
                if peek(UInt8(ascii: "]")) { throw error("Trailing comma before ']' is not allowed") }
                elements.append(try parseValue())
                skipWhitespace()
                guard position < bytes.count else { throw error("Unexpected end of text; the array is not closed with ']'") }
                if bytes[position] == UInt8(ascii: ",") {
                    position += 1
                    continue
                }
                if bytes[position] == UInt8(ascii: "]") {
                    position += 1
                    depth -= 1
                    return .array(elements)
                }
                throw error("Expected ',' or ']' after an array element")
            }
        }

        /// Returns the literal including quotes.
        private mutating func parseString() throws(JSONSyntaxError) -> String {
            let start = position
            position += 1  // opening quote
            while position < bytes.count {
                let byte = bytes[position]
                switch byte {
                case UInt8(ascii: "\""):
                    position += 1
                    return String(decoding: bytes[start..<position], as: UTF8.self)
                case UInt8(ascii: "\\"):
                    position += 1
                    guard position < bytes.count else { break }
                    switch bytes[position] {
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"), UInt8(ascii: "b"), UInt8(ascii: "f"),
                        UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"):
                        position += 1
                    case UInt8(ascii: "u"):
                        for offset in 1...4 {
                            guard position + offset < bytes.count, isHexDigit(bytes[position + offset]) else {
                                position += offset
                                throw error("Invalid \\u escape: four hexadecimal digits are required")
                            }
                        }
                        position += 5
                    default:
                        throw error("Invalid escape sequence '\\\(character(at: position))'")
                    }
                case 0x00..<0x20:
                    throw error(
                        byte == 0x0A
                            ? "Unterminated string (line break inside a string)" : "Control characters must be escaped in strings"
                    )
                default:
                    position += 1
                }
            }
            position = start
            throw error("Unterminated string")
        }

        private mutating func parseNumber() throws(JSONSyntaxError) -> String {
            let start = position
            if peek(UInt8(ascii: "-")) { position += 1 }
            guard position < bytes.count, isDigit(bytes[position]) else { throw error("Invalid number: a digit is expected") }
            if bytes[position] == UInt8(ascii: "0") {
                position += 1
                if position < bytes.count, isDigit(bytes[position]) { throw error("Numbers must not have leading zeros") }
            } else {
                while position < bytes.count, isDigit(bytes[position]) { position += 1 }
            }
            if peek(UInt8(ascii: ".")) {
                position += 1
                guard position < bytes.count, isDigit(bytes[position]) else {
                    throw error("Invalid number: a digit is expected after '.'")
                }
                while position < bytes.count, isDigit(bytes[position]) { position += 1 }
            }
            if peek(UInt8(ascii: "e")) || peek(UInt8(ascii: "E")) {
                position += 1
                if peek(UInt8(ascii: "+")) || peek(UInt8(ascii: "-")) { position += 1 }
                guard position < bytes.count, isDigit(bytes[position]) else {
                    throw error("Invalid number: the exponent has no digits")
                }
                while position < bytes.count, isDigit(bytes[position]) { position += 1 }
            }
            return String(decoding: bytes[start..<position], as: UTF8.self)
        }

        private mutating func parseLiteral(_ word: String, _ value: JSONValue) throws(JSONSyntaxError) -> JSONValue {
            let expected = Array(word.utf8)
            guard bytes.count - position >= expected.count, Array(bytes[position..<(position + expected.count)]) == expected
            else {
                throw error("Unexpected word; expected '\(word)'")
            }
            position += expected.count
            return value
        }

        private mutating func enter() throws(JSONSyntaxError) {
            depth += 1
            guard depth <= JSONTool.maxDepth else { throw error("Nesting is deeper than \(JSONTool.maxDepth) levels") }
        }

        private mutating func skipWhitespace() {
            while position < bytes.count {
                switch bytes[position] {
                case 0x20, 0x09, 0x0A, 0x0D: position += 1
                default: return
                }
            }
        }

        private func peek(_ byte: UInt8) -> Bool {
            position < bytes.count && bytes[position] == byte
        }

        private func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }

        private func isHexDigit(_ byte: UInt8) -> Bool {
            isDigit(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
                || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte)
        }

        /// The (possibly multi-byte) character starting at a byte offset, for messages.
        private func character(at offset: Int) -> String {
            let prefix = String(decoding: bytes[offset..<min(offset + 4, bytes.count)], as: UTF8.self)
            return prefix.first.map(String.init) ?? "?"
        }

        private func error(_ message: String) -> JSONSyntaxError {
            let offset = min(position, bytes.count)
            var line = 1
            var lineStart = 0
            for index in 0..<offset where bytes[index] == 0x0A {
                line += 1
                lineStart = index + 1
            }
            let column = String(decoding: bytes[lineStart..<offset], as: UTF8.self).count + 1
            let utf16Offset = String(decoding: bytes[0..<offset], as: UTF8.self).utf16.count
            return JSONSyntaxError(message: message, line: line, column: column, utf16Offset: utf16Offset)
        }
    }
}
