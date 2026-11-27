import XCTest

@testable import ClipStack

/// Secret-shaped test values are assembled at runtime so no token-like literal is stored in the repository.
final class SensitiveContentDetectorTests: XCTestCase {
    private let detector = SensitiveContentDetector()
    private typealias Finding = SensitiveContentDetector.Finding

    private func repeated(_ unit: String, _ count: Int) -> String { String(repeating: unit, count: count) }

    func testDetectsPrivateKeys() {
        let header = "-----BEGIN " + "RSA PRIVATE KEY-----"
        XCTAssertEqual(detector.detect(in: "\(header)\nMIIEow...\n-----END RSA PRIVATE KEY-----"), .privateKey)
        XCTAssertEqual(detector.detect(in: "-----BEGIN " + "OPENSSH PRIVATE KEY-----\nabc"), .privateKey)
        XCTAssertEqual(detector.detect(in: "-----BEGIN " + "PRIVATE KEY-----"), .privateKey)
    }

    func testDetectsProviderTokens() {
        let cases: [(String, Finding)] = [
            ("AKIA" + repeated("Z", 16), .awsAccessKey),
            ("token: ghp_" + repeated("a1B2", 9), .githubToken),
            ("github_pat_" + repeated("x9", 20), .githubToken),
            ("glpat-" + repeated("q", 20), .gitlabToken),
            ("xoxb-" + repeated("1234", 4), .slackToken),
            ("sk_live_" + repeated("Ab1", 8), .stripeKey),
            ("AIza" + repeated("B", 35), .googleAPIKey),
            ("sk-ant-api03-" + repeated("Zx", 20), .anthropicKey),
            ("sk-proj-" + repeated("Qw9", 16), .openAIKey),
            (
                "eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0NTY3ODkwIn0" + ".dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
                .jsonWebToken
            ),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(detector.detect(in: text), expected, "Expected \(expected) for a \(text.count)-character sample")
        }
    }

    func testDetectsCardNumbers() {
        // Well-known test numbers from payment providers' documentation.
        XCTAssertEqual(detector.detect(in: "Card: 4111 1111 1111 1111"), .creditCard)
        XCTAssertEqual(detector.detect(in: "5555-5555-5555-4444"), .creditCard)
        XCTAssertEqual(detector.detect(in: "378282246310005"), .creditCard)
        XCTAssertEqual(detector.detect(in: "6011111111111117"), .creditCard)
    }

    func testIgnoresNumbersThatAreNotCards() {
        XCTAssertNil(detector.detect(in: "4111 1111 1111 1112"), "Fails Luhn")
        XCTAssertNil(detector.detect(in: "Order 1234567890123456"), "Unknown issuer prefix")
        XCTAssertNil(detector.detect(in: "+1 555 123 4567"))
        XCTAssertNil(detector.detect(in: "Version 3.14159265358979"))
        XCTAssertNil(detector.detect(in: "2026-11-27 10:15:00"))
    }

    func testDetectsHighEntropyToken() {
        XCTAssertEqual(detector.detect(in: "aZ3kP9qL2xW8vN5mR7tY1uB4cD6eF0gH"), .highEntropySecret)
    }

    func testIgnoresOrdinaryContent() {
        let samples = [
            "The quick brown fox jumps over the lazy dog.",
            "https://example.com/some/long/path?with=query&and=more",
            "/Users/someone/Documents/Projects/Report-Final-2026.pdf",
            "9fceb02d0ae598e95dc970b74767f19372d61af8",  // git commit hash
            "123e4567-e89b-12d3-a456-426614174000",  // UUID
            "thisIsAVeryLongVariableNameForTesting",
            "func application(_ application: NSApplication) -> Bool { true }",
            "someone@example.com",
            "sk-short",
        ]
        for sample in samples {
            XCTAssertNil(detector.detect(in: sample), "False positive for a \(sample.count)-character sample")
        }
    }

    func testLuhn() {
        XCTAssertTrue(SensitiveContentDetector.passesLuhn([4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]))
        XCTAssertFalse(SensitiveContentDetector.passesLuhn([4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2]))
    }

    func testLargeTextIsScannedWithinBudget() {
        let large = String(repeating: "lorem ipsum dolor sit amet ", count: 200_000)
        let start = ContinuousClock.now
        XCTAssertNil(detector.detect(in: large))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
    }
}
