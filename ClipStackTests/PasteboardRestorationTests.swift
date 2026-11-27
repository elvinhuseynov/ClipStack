import AppKit
import XCTest

@testable import ClipStack

/// Exercises the real `NSPasteboard` code path using a uniquely named, private pasteboard.
/// The user's general clipboard is never touched.
@MainActor
final class PasteboardRestorationTests: XCTestCase {
    private func withPrivatePasteboard(_ body: (NSPasteboard, SystemPasteboard) throws -> Void) rethrows {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipStackTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        try body(pasteboard, SystemPasteboard(pasteboard: pasteboard))
    }

    func testRoundTripPreservesItemsAndRepresentations() {
        withPrivatePasteboard { _, system in
            let image = Fixtures.image()
            let items: [[PasteboardRepresentation]] = [
                Fixtures.richText("Hello")[0],
                [PasteboardRepresentation(type: PasteboardTypes.png, data: image)],
            ]
            system.write(items: items)

            let types = system.itemTypes()
            XCTAssertEqual(types.count, 2)
            XCTAssertTrue(types[0].contains(PasteboardTypes.rtf))
            XCTAssertEqual(system.data(forType: PasteboardTypes.plainText, itemIndex: 0), Data("Hello".utf8))
            XCTAssertEqual(system.data(forType: PasteboardTypes.png, itemIndex: 1), image)
            XCTAssertNil(system.data(forType: PasteboardTypes.png, itemIndex: 5))
        }
    }

    func testStoredItemRestoresThroughWriterWithoutRecapture() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository(inlineThreshold: 8)
        let original = Fixtures.richText("Restore me")
        let id = try await repository.upsert(Fixtures.record(original), duplicateHandling: .moveToTop).id

        let restored = try await repository.pasteboardItems(for: id)
        XCTAssertEqual(restored, original)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ClipStackTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let system = SystemPasteboard(pasteboard: pasteboard)
        let monitor = ClipboardMonitor(pasteboard: system, policy: { .testDefault }, frontmostApplication: { nil })
        let writer = PasteboardWriter(pasteboard: system, monitor: monitor)
        XCTAssertTrue(writer.write(restored))

        XCTAssertEqual(pasteboard.string(forType: .string), "Restore me")
        XCTAssertNotNil(pasteboard.data(forType: .rtf))
        XCTAssertNotNil(pasteboard.data(forType: .html))
        XCTAssertTrue(pasteboard.types?.contains(NSPasteboard.PasteboardType(PasteboardTypes.selfGenerated)) ?? false)
        XCTAssertEqual(monitor.poll(), .skipped(.selfGenerated))
    }

    func testPlainTextWriteDropsFormatting() {
        withPrivatePasteboard { pasteboard, system in
            let writer = PasteboardWriter(pasteboard: system, monitor: nil)
            XCTAssertTrue(writer.writePlainText(from: Fixtures.richText("Plain please")))
            XCTAssertEqual(pasteboard.string(forType: .string), "Plain please")
            XCTAssertNil(pasteboard.data(forType: .rtf))
        }
    }

    func testPrivatePasteboardAccessIsNotRestricted() {
        withPrivatePasteboard { _, system in
            // Only the general pasteboard is subject to the macOS 15.4+ access prompt.
            XCTAssertNotEqual(system.accessStatus, .denied)
        }
    }
}
