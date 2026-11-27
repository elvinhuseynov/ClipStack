import Foundation

/// Heuristic detection of secrets in copied text.
///
/// This reduces the chance that common secrets are persisted. It cannot guarantee that
/// all sensitive information is recognised, and it can occasionally flag harmless text.
struct SensitiveContentDetector: Sendable {
    enum Finding: String, Sendable, CaseIterable {
        case privateKey
        case awsAccessKey
        case githubToken
        case gitlabToken
        case slackToken
        case stripeKey
        case googleAPIKey
        case openAIKey
        case anthropicKey
        case jsonWebToken
        case creditCard
        case highEntropySecret
    }

    /// Only the first part of very large text is scanned, to bound CPU cost.
    static let maxScannedUTF16Length = 256 * 1024

    private struct Rule: Sendable {
        let finding: Finding
        let expression: NSRegularExpression
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are compile-time constants; failure is a programming error.
        try! NSRegularExpression(pattern: pattern, options: [])
    }

    private static let rules: [Rule] = [
        Rule(finding: .privateKey, expression: regex(#"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----"#)),
        Rule(finding: .awsAccessKey, expression: regex(#"\b(?:AKIA|ASIA|AGPA|AIDA|AROA)[0-9A-Z]{16}\b"#)),
        Rule(finding: .githubToken, expression: regex(#"\b(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{22,255})\b"#)),
        Rule(finding: .gitlabToken, expression: regex(#"\bglpat-[A-Za-z0-9_\-]{20,}\b"#)),
        Rule(finding: .slackToken, expression: regex(#"\bxox[abposr]-[A-Za-z0-9-]{10,}\b"#)),
        Rule(finding: .stripeKey, expression: regex(#"\b(?:sk|rk)_live_[A-Za-z0-9]{16,}\b"#)),
        Rule(finding: .googleAPIKey, expression: regex(#"\bAIza[0-9A-Za-z_\-]{35}\b"#)),
        Rule(finding: .anthropicKey, expression: regex(#"\bsk-ant-[A-Za-z0-9_\-]{20,}"#)),
        Rule(finding: .openAIKey, expression: regex(#"\bsk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_\-]{32,}"#)),
        Rule(
            finding: .jsonWebToken,
            expression: regex(#"\beyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#)
        ),
    ]

    private static let cardCandidate = regex(#"(?<![\d.])\d(?:[ \-]?\d){12,18}(?![\d.])"#)
    private static let uuid = regex(#"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#)
    private static let hex = regex(#"^(?:0x)?[0-9a-fA-F]+$"#)

    /// Returns the first finding in `text`, or `nil` if none of the heuristics match.
    func detect(in text: String) -> Finding? {
        let scanned = Self.prefix(of: text)
        let range = NSRange(scanned.startIndex..., in: scanned)

        for rule in Self.rules where rule.expression.firstMatch(in: scanned, range: range) != nil {
            return rule.finding
        }
        if containsCreditCardNumber(scanned, range: range) { return .creditCard }
        if isHighEntropySecret(scanned) { return .highEntropySecret }
        return nil
    }

    // MARK: Credit cards

    private func containsCreditCardNumber(_ text: String, range: NSRange) -> Bool {
        let matches = Self.cardCandidate.matches(in: text, range: range)
        for match in matches.prefix(50) {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            let candidate = text[swiftRange]
            // Separators must be consistent ("4111 1111 1111 1111" or "4111-1111-…"), not mixed.
            if candidate.contains(" ") && candidate.contains("-") { continue }
            let digits = candidate.compactMap(\.wholeNumberValue)
            if Self.isPlausibleCardNumber(digits) { return true }
        }
        return false
    }

    static func isPlausibleCardNumber(_ digits: [Int]) -> Bool {
        guard (13...19).contains(digits.count), hasKnownIssuerPrefix(digits) else { return false }
        return passesLuhn(digits)
    }

    static func passesLuhn(_ digits: [Int]) -> Bool {
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset.isMultiple(of: 2) {
                sum += digit
            } else {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            }
        }
        return sum.isMultiple(of: 10)
    }

    private static func hasKnownIssuerPrefix(_ digits: [Int]) -> Bool {
        func prefix(_ length: Int) -> Int {
            digits.prefix(length).reduce(0) { $0 * 10 + $1 }
        }
        let count = digits.count
        switch digits.first {
        case 4:  // Visa
            return count == 13 || count == 16 || count == 19
        case 5:  // Mastercard 51–55
            return (51...55).contains(prefix(2)) && count == 16
        case 2:  // Mastercard 2221–2720
            return (2221...2720).contains(prefix(4)) && count == 16
        case 3:  // Amex 34/37, Diners 300–305/36/38, JCB 3528–3589
            let two = prefix(2)
            if two == 34 || two == 37 { return count == 15 }
            if two == 36 || two == 38 || (300...305).contains(prefix(3)) { return (14...19).contains(count) }
            if (3528...3589).contains(prefix(4)) { return (16...19).contains(count) }
            return false
        case 6:  // Discover 6011/644–649/65, UnionPay 62
            let two = prefix(2)
            if prefix(4) == 6011 || two == 65 || (644...649).contains(prefix(3)) || two == 62 {
                return (16...19).contains(count)
            }
            return false
        default:
            return false
        }
    }

    // MARK: High-entropy tokens

    /// Flags a lone token (the entire copied text) that looks like a random secret.
    /// Deliberately conservative: ignores anything with whitespace, URLs, paths, UUIDs and hex hashes.
    private func isHighEntropySecret(_ text: String) -> Bool {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (24...512).contains(token.count),
            !token.contains(where: { $0.isWhitespace }),
            !token.contains("://"),
            !token.hasPrefix("/"), !token.hasPrefix("~"), !token.hasPrefix("."),
            !token.contains("@")
        else { return false }

        let range = NSRange(token.startIndex..., in: token)
        if Self.uuid.firstMatch(in: token, range: range) != nil { return false }
        if Self.hex.firstMatch(in: token, range: range) != nil { return false }

        var classes = 0
        if token.contains(where: { $0.isLowercase }) { classes += 1 }
        if token.contains(where: { $0.isUppercase }) { classes += 1 }
        if token.contains(where: { $0.isNumber }) { classes += 1 }
        if token.contains(where: { "+/=_-".contains($0) }) { classes += 1 }
        guard classes >= 3 else { return false }

        // Long, mostly-alphabetic identifiers (camelCase names) have low digit density.
        let digitCount = token.filter(\.isNumber).count
        guard Double(digitCount) / Double(token.count) >= 0.1 else { return false }

        return Self.shannonEntropy(token) >= 4.0
    }

    static func shannonEntropy(_ text: String) -> Double {
        var frequencies: [Character: Int] = [:]
        for character in text { frequencies[character, default: 0] += 1 }
        let length = Double(text.count)
        return frequencies.values.reduce(0) { entropy, count in
            let probability = Double(count) / length
            return entropy - probability * log2(probability)
        }
    }

    private static func prefix(of text: String) -> String {
        let utf16 = text.utf16
        guard utf16.count > maxScannedUTF16Length else { return text }
        let end = utf16.index(utf16.startIndex, offsetBy: maxScannedUTF16Length)
        return String(text[..<(end.samePosition(in: text) ?? text.endIndex)])
    }
}
