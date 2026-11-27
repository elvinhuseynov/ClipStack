import XCTest

@testable import ClipStack

final class ClipboardClassifierTests: XCTestCase {
    private let classifier = ClipboardClassifier()

    private func classify(_ text: String) -> Classification? {
        classifier.classify(Fixtures.text(text))
    }

    func testPlainProseIsText() throws {
        let result = try XCTUnwrap(
            classify("Remember to buy milk. If it rains, for example, take the umbrella and return by six."))
        XCTAssertEqual(result.kind, .text)
        XCTAssertNil(result.detectedLanguage)
    }

    func testMultilineProseWithCodeLikeWordsIsText() throws {
        let prose = """
            Meeting notes:
            We will import the new data for the quarter and select a vendor from the list.
            If the budget allows, let the team decide which function to prioritise.
            """
        XCTAssertEqual(try XCTUnwrap(classify(prose)).kind, .text)
    }

    func testURLIsLinkWithHostOnly() throws {
        let result = try XCTUnwrap(classify("https://www.example.com/path?q=1"))
        XCTAssertEqual(result.kind, .link)
        XCTAssertEqual(result.urlHost, "example.com")
    }

    func testMailtoIsLink() throws {
        let result = try XCTUnwrap(classify("mailto:someone@example.org"))
        XCTAssertEqual(result.kind, .link)
        XCTAssertEqual(result.urlHost, "example.org")
    }

    func testSentenceContainingURLIsNotLink() throws {
        XCTAssertEqual(try XCTUnwrap(classify("See https://example.com for details")).kind, .text)
    }

    func testUnsupportedSchemeIsNotLink() throws {
        XCTAssertNotEqual(try XCTUnwrap(classify("javascript:alert(1)")).kind, .link)
    }

    func testJSONIsCode() throws {
        let result = try XCTUnwrap(classify(#"{"name": "ClipStack", "items": [1, 2, 3]}"#))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.json.rawValue)
    }

    func testSwiftIsCode() throws {
        let code = """
            import SwiftUI

            struct ContentView: View {
                let title: String
                var body: some View {
                    Text(title)
                }
            }
            """
        let result = try XCTUnwrap(classify(code))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.swift.rawValue)
    }

    func testPythonIsCode() throws {
        let code = """
            from pathlib import Path

            def load(path: str) -> list:
                with open(path) as handle:
                    return handle.readlines()
            """
        let result = try XCTUnwrap(classify(code))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.python.rawValue)
    }

    func testSQLIsCode() throws {
        let result = try XCTUnwrap(classify("SELECT id, name FROM users WHERE active = 1 ORDER BY name;"))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.sql.rawValue)
    }

    func testJavaScriptIsCode() throws {
        let code = """
            const total = items.reduce((sum, item) => sum + item.price, 0);
            console.log(total);
            """
        let result = try XCTUnwrap(classify(code))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.javascript.rawValue)
    }

    func testShellScriptIsCode() throws {
        let code = """
            #!/bin/bash
            set -euo pipefail
            echo "Building"
            xcodebuild -scheme App build
            """
        let result = try XCTUnwrap(classify(code))
        XCTAssertEqual(result.kind, .code)
        XCTAssertEqual(result.detectedLanguage, CodeLanguage.shell.rawValue)
    }

    func testRichTextIsRichText() throws {
        let result = try XCTUnwrap(classifier.classify(Fixtures.richText("Hello bold world")))
        XCTAssertEqual(result.kind, .richText)
        XCTAssertTrue(result.hasRichText)
        XCTAssertEqual(result.plainText, "Hello bold world")
    }

    func testHTMLOnlyExtractsText() throws {
        let items = [[PasteboardRepresentation(type: PasteboardTypes.html, data: Data("<p>Hello <b>there</b></p>".utf8))]]
        let result = try XCTUnwrap(classifier.classify(items))
        XCTAssertEqual(result.plainText, "Hello there")
        XCTAssertEqual(result.kind, .richText)
    }

    func testImageOnlyIsImageWithDimensions() throws {
        let items = [[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(width: 120, height: 80))]]
        let result = try XCTUnwrap(classifier.classify(items))
        XCTAssertEqual(result.kind, .image)
        XCTAssertEqual(result.imageWidth, 120)
        XCTAssertEqual(result.imageHeight, 80)
    }

    func testImageWithTextIsClassifiedByText() throws {
        let items = [
            [
                PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data("Cell A1".utf8)),
                PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image()),
            ]
        ]
        XCTAssertEqual(try XCTUnwrap(classifier.classify(items)).kind, .text)
    }

    func testFilesAreFileKind() throws {
        let result = try XCTUnwrap(classifier.classify(Fixtures.files(["/tmp/a.txt", "/tmp/b.pdf"])))
        XCTAssertEqual(result.kind, .file)
        XCTAssertEqual(result.fileNames, ["a.txt", "b.pdf"])
        XCTAssertEqual(result.fileURLs.count, 2)
    }

    func testEmptyAndWhitespaceProduceNoClassification() {
        XCTAssertNil(classifier.classify([]))
        XCTAssertNil(classify("   \n  "))
    }

    func testPreviewIsTruncated() throws {
        let long = String(repeating: "a", count: ClipboardClassifier.previewLimit + 500)
        let result = try XCTUnwrap(classify(long))
        XCTAssertEqual(result.previewText.count, ClipboardClassifier.previewLimit)
        XCTAssertEqual(result.plainText?.count, long.count)
    }

    func testSearchTextIsLowercased() throws {
        XCTAssertEqual(try XCTUnwrap(classify("Hello WORLD")).searchText, "hello world")
    }
}

extension ClipboardClassifierTests {
    func testSQLLookingProseIsText() throws {
        for prose in [
            "Please delete from the shared folder anything older than June.",
            "Insert into the report a short summary of the findings.",
            "Select the best option from the list below.",
        ] {
            XCTAssertEqual(try XCTUnwrap(classify(prose)).kind, .text, prose)
        }
    }

    func testSQLStatementsAreCode() throws {
        for statement in [
            "INSERT INTO users (id, name) VALUES (1, 'a');",
            "delete from sessions where expires_at < now();",
            "CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY);",
            "select * from orders",
        ] {
            XCTAssertEqual(try XCTUnwrap(classify(statement)).detectedLanguage, CodeLanguage.sql.rawValue, statement)
        }
    }
}
