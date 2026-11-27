import XCTest

@testable import ClipStack

final class ContentHasherTests: XCTestCase {
    private func hash(_ items: [[PasteboardRepresentation]]) throws -> String {
        let classification = try XCTUnwrap(ClipboardClassifier().classify(items))
        return ContentHasher.identityHash(for: classification, items: items)
    }

    func testSHA256MatchesKnownVector() {
        XCTAssertEqual(
            ContentHasher.sha256Hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSameTextWithDifferentRepresentationsHasSameIdentity() throws {
        XCTAssertEqual(try hash(Fixtures.text("Hello world")), try hash(Fixtures.richText("Hello world")))
    }

    func testLineEndingAndSurroundingWhitespaceAreNormalised() throws {
        XCTAssertEqual(try hash(Fixtures.text("a\r\nb")), try hash(Fixtures.text("a\nb\n")))
    }

    func testDifferentTextHasDifferentIdentity() throws {
        XCTAssertNotEqual(try hash(Fixtures.text("Hello")), try hash(Fixtures.text("hello")))
    }

    func testImagesHashByBytes() throws {
        let first = [[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: 0.1))]]
        let same = [[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: 0.1))]]
        let other = [[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: 0.9))]]
        XCTAssertEqual(try hash(first), try hash(same))
        XCTAssertNotEqual(try hash(first), try hash(other))
        XCTAssertTrue(try hash(first).hasPrefix("image:"))
    }

    func testFileIdentityIgnoresOrder() throws {
        XCTAssertEqual(try hash(Fixtures.files(["/tmp/a", "/tmp/b"])), try hash(Fixtures.files(["/tmp/b", "/tmp/a"])))
    }

    func testKindsUseSeparateNamespaces() throws {
        XCTAssertNotEqual(try hash(Fixtures.text("/tmp/a")), try hash(Fixtures.files(["/tmp/a"])))
    }
}
