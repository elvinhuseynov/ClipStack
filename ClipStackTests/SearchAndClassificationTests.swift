import XCTest

@testable import ClipStack

final class SearchQueryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)  // fixed reference time
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func parse(_ text: String) -> SearchQuery {
        SearchQuery.parse(text, now: now, calendar: calendar)
    }

    func testWordsAndPhrases() {
        XCTAssertEqual(parse("Hello  World").terms, ["hello", "world"])
        XCTAssertEqual(parse("\"exact phrase\" other").terms, ["exact phrase", "other"])
        XCTAssertEqual(parse("“curly quotes”").terms, ["curly quotes"])
        XCTAssertTrue(parse("   ").isEmpty)
        XCTAssertEqual(parse("same same").terms, ["same"], "Duplicates collapse")
    }

    func testExtraWordsNarrowTheLastTerm() {
        XCTAssertEqual(parse("a b c d e f").terms, ["a", "b", "c", "d e f"])
    }

    func testFilterTokens() {
        let query = parse("app:Safari type:image is:pinned invoice")
        XCTAssertEqual(query.app, "safari")
        XCTAssertEqual(query.kinds, [.image])
        XCTAssertTrue(query.pinnedOnly)
        XCTAssertEqual(query.terms, ["invoice"])
        XCTAssertTrue(query.hasFilterTokens)
    }

    func testTypeAliases() {
        XCTAssertEqual(parse("type:url").kinds, [.link])
        XCTAssertEqual(parse("type:text").kinds, [.text, .richText])
        XCTAssertEqual(parse("type:colour").kinds, [.color])
        XCTAssertEqual(parse("type:code type:link").kinds, [.code, .link])
        XCTAssertEqual(parse("type:banana").terms, ["type:banana"], "Unknown types are searched as words")
    }

    func testUnknownKeysAndURLsAreWords() {
        XCTAssertEqual(parse("https://example.com").terms, ["https://example.com"])
        XCTAssertEqual(parse("note:todo").terms, ["note:todo"])
        XCTAssertEqual(parse("app:").terms, ["app:"])
    }

    func testDates() throws {
        let absolute = parse("after:2026-11-01 before:2026-11-20")
        XCTAssertEqual(absolute.after, calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        XCTAssertEqual(absolute.before, calendar.date(from: DateComponents(year: 2026, month: 11, day: 20)))

        let today = calendar.startOfDay(for: now)
        XCTAssertEqual(parse("after:today").after, today)
        XCTAssertEqual(parse("since:yesterday").after, calendar.date(byAdding: .day, value: -1, to: today))
        XCTAssertEqual(parse("after:7d").after, calendar.date(byAdding: .day, value: -7, to: today))
        XCTAssertEqual(parse("after:2h").after, calendar.date(byAdding: .hour, value: -2, to: now))
        XCTAssertEqual(parse("before:someday").terms, ["before:someday"])
    }
}

final class ColorAndLinkClassificationTests: XCTestCase {
    private func kind(_ text: String) -> ContentKind? {
        ClipboardClassifier().classify(Fixtures.text(text))?.kind
    }

    func testColorLiterals() throws {
        XCTAssertEqual(kind("#4A7AF6"), .color)
        XCTAssertEqual(kind(" #fff "), .color)
        XCTAssertEqual(kind("#4a7af680"), .color)
        XCTAssertEqual(kind("rgb(74, 122, 246)"), .color)
        XCTAssertEqual(kind("rgba(74,122,246,0.5)"), .color)
        XCTAssertEqual(kind("rgb(74 122 246 / 50%)"), .color)
        XCTAssertEqual(kind("hsl(222, 90%, 63%)"), .color)

        let color = try XCTUnwrap(ColorValue.parse("#4A7AF6"))
        XCTAssertEqual(color.hexString, "#4A7AF6")
        XCTAssertEqual(try XCTUnwrap(ColorValue.parse("#FFF")).hexString, "#FFFFFF")
        XCTAssertEqual(try XCTUnwrap(ColorValue.parse("hsl(0, 100%, 50%)")).hexString, "#FF0000")
        XCTAssertEqual(try XCTUnwrap(ColorValue.parse("rgba(255, 0, 0, 0.5)")).hexString, "#FF000080")
    }

    func testNotColors() {
        XCTAssertNotEqual(kind("#123"), .color, "Issue numbers are not colours")
        XCTAssertNotEqual(kind("#12345"), .color)
        XCTAssertNotEqual(kind("#hashtag"), .color)
        XCTAssertNotEqual(kind("rgb(300, 0, 0)"), .color)
        XCTAssertNotEqual(kind("Use #4A7AF6 for buttons"), .color)
    }

    func testBareEmailsAndDomainsAreLinks() throws {
        let email = try XCTUnwrap(ClipboardClassifier().classify(Fixtures.text("someone@example.com")))
        XCTAssertEqual(email.kind, .link)
        XCTAssertEqual(email.urlHost, "example.com")

        let domain = try XCTUnwrap(ClipboardClassifier().classify(Fixtures.text("www.apple.com/mac")))
        XCTAssertEqual(domain.kind, .link)
        XCTAssertEqual(domain.urlHost, "apple.com")
        XCTAssertEqual(kind("github.io"), .link)
    }

    func testFileNamesAreNotLinks() {
        for text in ["notes.txt", "main.swift", "index.html", "README.md", "v1.2.3", "a@b", "@mention"] {
            XCTAssertNotEqual(kind(text), .link, text)
        }
    }

    func testOneLineShellCommandIsCode() {
        XCTAssertEqual(kind("git commit -m \"Fix crash\""), .code)
    }
}
