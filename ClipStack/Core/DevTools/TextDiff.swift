import Foundation

/// Line-based comparison of two texts (Myers' algorithm), for the Compare tool.
enum TextDiff {
    struct Options: Equatable, Sendable {
        var ignoreWhitespace = false
        var ignoreCase = false
    }

    struct Line: Equatable, Sendable, Identifiable {
        enum Kind: Equatable, Sendable {
            case equal, inserted, deleted
        }

        let id: Int
        let kind: Kind
        /// 1-based line number in the left (old) text.
        let oldNumber: Int?
        /// 1-based line number in the right (new) text.
        let newNumber: Int?
        let text: String
    }

    struct Result: Equatable, Sendable {
        let lines: [Line]
        var insertions: Int { lines.count { $0.kind == .inserted } }
        var deletions: Int { lines.count { $0.kind == .deleted } }
        var isIdentical: Bool { insertions == 0 && deletions == 0 }
        /// True when the texts were too different to align precisely; the changed middle is shown as replaced.
        let isApproximate: Bool
    }

    /// Edit distance beyond which the middle section is shown as a block replacement (bounds time and memory).
    static let maxEditDistance = 2_000

    static func compare(_ old: String, _ new: String, options: Options = Options()) -> Result {
        let oldLines = splitLines(old)
        let newLines = splitLines(new)
        var table: [String: Int] = [:]
        let oldKeys = keys(oldLines, options: options, table: &table)
        let newKeys = keys(newLines, options: options, table: &table)

        // Common prefix and suffix are cheap and make typical edits fast.
        var prefix = 0
        while prefix < oldKeys.count, prefix < newKeys.count, oldKeys[prefix] == newKeys[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < oldKeys.count - prefix, suffix < newKeys.count - prefix,
            oldKeys[oldKeys.count - 1 - suffix] == newKeys[newKeys.count - 1 - suffix]
        {
            suffix += 1
        }
        let oldMiddle = Array(oldKeys[prefix..<(oldKeys.count - suffix)])
        let newMiddle = Array(newKeys[prefix..<(newKeys.count - suffix)])

        var operations: [Operation] = Array(repeating: .equal, count: prefix)
        let middle = myers(oldMiddle, newMiddle)
        operations +=
            middle ?? (Array(repeating: .delete, count: oldMiddle.count) + Array(repeating: .insert, count: newMiddle.count))
        operations += Array(repeating: .equal, count: suffix)

        var lines: [Line] = []
        lines.reserveCapacity(operations.count)
        var oldIndex = 0
        var newIndex = 0
        for operation in operations {
            switch operation {
            case .equal:
                lines.append(
                    Line(
                        id: lines.count, kind: .equal, oldNumber: oldIndex + 1, newNumber: newIndex + 1, text: newLines[newIndex])
                )
                oldIndex += 1
                newIndex += 1
            case .delete:
                lines.append(
                    Line(id: lines.count, kind: .deleted, oldNumber: oldIndex + 1, newNumber: nil, text: oldLines[oldIndex]))
                oldIndex += 1
            case .insert:
                lines.append(
                    Line(id: lines.count, kind: .inserted, oldNumber: nil, newNumber: newIndex + 1, text: newLines[newIndex]))
                newIndex += 1
            }
        }
        return Result(lines: lines, isApproximate: middle == nil)
    }

    static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
        }
        if text.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    // MARK: Private

    private enum Operation: Equatable {
        case equal, delete, insert
    }

    /// Lines mapped to integers; lines that are equal under the options share a number.
    private static func keys(_ lines: [String], options: Options, table: inout [String: Int]) -> [Int] {
        lines.map { line in
            var normalized = line
            if options.ignoreWhitespace { normalized = normalized.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            if options.ignoreCase { normalized = normalized.lowercased() }
            if let key = table[normalized] { return key }
            let key = table.count
            table[normalized] = key
            return key
        }
    }

    /// Myers' O((N+M)·D) shortest edit script. Returns `nil` if D exceeds `maxEditDistance`.
    private static func myers(_ a: [Int], _ b: [Int]) -> [Operation]? {
        let n = a.count
        let m = b.count
        if n == 0 { return Array(repeating: .insert, count: m) }
        if m == 0 { return Array(repeating: .delete, count: n) }
        let maxD = min(n + m, maxEditDistance)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []

        for d in 0...maxD {
            // Only the diagonals reachable at this step are kept, so memory is O(D²).
            trace.append(Array(v[(offset - d - 1)...(offset + d + 1)]))
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n, y >= m {
                    return backtrack(trace: trace, finalV: v, d: d, n: n, m: m, offset: offset)
                }
                k += 2
            }
        }
        return nil
    }

    private static func backtrack(trace: [[Int]], finalV: [Int], d: Int, n: Int, m: Int, offset: Int) -> [Operation] {
        var operations: [Operation] = []
        var x = n
        var y = m
        for step in stride(from: d, to: 0, by: -1) {
            // trace[step] holds v[offset-step-1 ... offset+step+1] as it was before step `step`.
            let snapshot = trace[step]
            func value(_ k: Int) -> Int { snapshot[k + step + 1] }
            let k = x - y
            let previousK: Int
            if k == -step || (k != step && value(k - 1) < value(k + 1)) {
                previousK = k + 1
            } else {
                previousK = k - 1
            }
            let previousX = value(previousK)
            let previousY = previousX - previousK
            while x > previousX, y > previousY {
                operations.append(.equal)
                x -= 1
                y -= 1
            }
            if x == previousX {
                operations.append(.insert)
            } else {
                operations.append(.delete)
            }
            x = previousX
            y = previousY
        }
        while x > 0, y > 0 {
            operations.append(.equal)
            x -= 1
            y -= 1
        }
        return operations.reversed()
    }
}
