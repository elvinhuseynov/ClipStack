import AppKit
import CoreGraphics
import XCTest

@testable import ClipStack

// MARK: - Copy text from an image

final class ImageTextTests: XCTestCase {
    private func imageRecord(_ seed: CGFloat = 0.3) -> CaptureRecord {
        Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: seed))]])
    }

    func testStoredTextIsUsedWithoutRecognisingAgain() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let id = try await repository.upsert(imageRecord(), duplicateHandling: .moveToTop).id
        try await repository.setRecognizedText("Invoice 4711", id: id)

        let text = try await ImageTextReader.text(of: id, repository: repository) { _ in
            XCTFail("Stored text should be used")
            return nil
        }
        XCTAssertEqual(text, "Invoice 4711")
    }

    func testPendingOrSkippedImagesAreRecognisedOnDemandWithoutStoring() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let pending = try await repository.upsert(imageRecord(0.1), duplicateHandling: .moveToTop).id
        let skipped = try await repository.upsert(imageRecord(0.6), duplicateHandling: .moveToTop).id
        try await repository.setRecognizedText(nil, id: skipped)  // e.g. sensitive, or nothing found earlier

        for id in [pending, skipped] {
            let text = try await ImageTextReader.text(of: id, repository: repository) { data in
                XCTAssertFalse(data.isEmpty)
                return "on demand"
            }
            XCTAssertEqual(text, "on demand")
            let stored = try await repository.recognizedText(id: id)
            XCTAssertNil(stored.text, "On-demand text is copied, not stored")
        }
    }

    func testRealImageTextIsRecognised() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let png = Fixtures.textImage("Order 2048 shipped")
        let record = Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: png)]])
        let id = try await repository.upsert(record, duplicateHandling: .moveToTop).id
        let text = try await ImageTextReader.text(of: id, repository: repository)
        XCTAssertTrue(text?.lowercased().contains("shipped") == true)
    }

    func testTextItemsHaveNoImageText() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let id = try await repository.upsert(Fixtures.textRecord("plain"), duplicateHandling: .moveToTop).id
        let text = try await ImageTextReader.text(of: id, repository: repository) { _ in "unexpected" }
        XCTAssertNil(text)
    }

    func testCopiedTextMessageCountsLines() {
        XCTAssertEqual(AppEnvironment.copiedTextMessage("one line"), "Text copied")
        XCTAssertEqual(AppEnvironment.copiedTextMessage("a\nb\n\nc"), "Text copied (3 lines)")
    }

    @MainActor
    func testPanelCopiesTextOnlyForImages() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let older = Fixtures.textRecord("text", at: Date().addingTimeInterval(-60))
        _ = try await repository.upsert(older, duplicateHandling: .moveToTop)
        _ = try await repository.upsert(imageRecord(), duplicateHandling: .moveToTop)
        let model = PanelViewModel(repository: repository)
        await model.reload().value
        var copied: [ClipboardItemSummary] = []
        model.onCopyImageText = { copied.append($0) }

        XCTAssertEqual(model.selectedItem?.kind, .image)
        model.copyTextOfSelected()
        XCTAssertEqual(copied.map(\.kind), [.image])

        model.moveSelection(by: 1)
        XCTAssertEqual(model.selectedItem?.kind, .text)
        model.copyTextOfSelected()
        XCTAssertEqual(copied.count, 1, "Text items are not handled by Copy Text")
        XCTAssertNotNil(model.notice)
        await model.settle()
    }
}

// MARK: - Screen text capture

final class ScreenRegionTests: XCTestCase {
    func testSourceRectUsesTopLeftOriginOnTheMainDisplay() {
        let region = ScreenRegion(
            rect: CGRect(x: 100, y: 700, width: 200, height: 50), screenFrame: CGRect(x: 0, y: 0, width: 1_440, height: 900),
            displayID: 1, scale: 2)
        XCTAssertEqual(region.sourceRect, CGRect(x: 100, y: 150, width: 200, height: 50))
        XCTAssertEqual(region.pixelWidth, 400)
        XCTAssertEqual(region.pixelHeight, 100)
        XCTAssertTrue(region.isUsable)
    }

    func testSourceRectOnAnOffsetSecondaryDisplay() {
        let screen = CGRect(x: 1_440, y: -200, width: 1_920, height: 1_080)
        let region = ScreenRegion(
            rect: CGRect(x: 1_500, y: 0, width: 100, height: 100), screenFrame: screen, displayID: 2, scale: 1)
        XCTAssertEqual(region.sourceRect, CGRect(x: 60, y: 780, width: 100, height: 100), "Top edge 880 − selection top 100")
        XCTAssertEqual(region.pixelWidth, 100)
    }

    func testSelectionIsClippedToItsDisplayAndTinyOnesAreRejected() {
        let screen = CGRect(x: 0, y: 0, width: 1_000, height: 800)
        let clipped = ScreenRegion(
            rect: CGRect(x: 900, y: 700, width: 300, height: 300), screenFrame: screen, displayID: 1, scale: 2)
        XCTAssertEqual(clipped.sourceRect, CGRect(x: 900, y: 0, width: 100, height: 100))

        let click = ScreenRegion(rect: CGRect(x: 10, y: 10, width: 2, height: 1), screenFrame: screen, displayID: 1, scale: 2)
        XCTAssertFalse(click.isUsable)
        let outside = ScreenRegion(
            rect: CGRect(x: 2_000, y: 10, width: 50, height: 50), screenFrame: screen, displayID: 1, scale: 2)
        XCTAssertEqual(outside.sourceRect, .zero)
        XCTAssertFalse(outside.isUsable)
    }

    func testRecognitionWorksOnDecodedImages() throws {
        let data = Fixtures.textImage("Capture this text")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let text = try XCTUnwrap(TextRecognizer.recognizeText(in: image))
        XCTAssertTrue(text.lowercased().contains("capture"))
    }
}

@MainActor
final class ScreenTextSettingsTests: XCTestCase {
    func testScreenTextIsOptInAndPersists() {
        let name = "ClipStackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = SettingsStore(defaults: defaults)
        XCTAssertFalse(settings.screenTextEnabled, "Needs Screen Recording permission, so it is off by default")
        XCTAssertEqual(settings.screenTextHotkey, .screenTextDefault)
        XCTAssertEqual(Hotkey.screenTextDefault.displayString, "⇧⌘2")

        var changes: [SettingsStore.Change] = []
        settings.onChange = { changes.append($0) }
        settings.screenTextEnabled = true
        let custom = Hotkey(keyCode: 17, modifiers: [.command, .option], key: "T")
        settings.screenTextHotkey = custom
        XCTAssertEqual(changes.count, 2)

        let reopened = SettingsStore(defaults: defaults)
        XCTAssertTrue(reopened.screenTextEnabled)
        XCTAssertEqual(reopened.screenTextHotkey, custom)

        reopened.resetToDefaults()
        XCTAssertFalse(SettingsStore(defaults: defaults).screenTextEnabled)
        XCTAssertEqual(SettingsStore(defaults: defaults).screenTextHotkey, .screenTextDefault)
    }
}

// MARK: - Export file format

final class HistoryArchiveFileTests: XCTestCase {
    /// Fewer PBKDF2 iterations than real exports, to keep the suite fast; the format stores the count.
    private let iterations: UInt32 = 10_000

    private func sampleArchive(text: String = String(repeating: "Quarterly report ", count: 200)) -> HistoryArchive {
        HistoryArchive(
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "0.1.0 (3)",
            collections: [HistoryArchive.Collection(id: UUID(), name: "Work", order: 1)],
            items: [
                HistoryArchive.Item(
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                    lastCopiedAt: Date(timeIntervalSince1970: 1_700_000_500),
                    copyCount: 3, sourceBundleID: "com.apple.Notes", sourceAppName: "Notes", isPinned: true, pinOrder: 1,
                    customTitle: "Report", snippetCategory: nil, recognizedText: nil, collectionIDs: [],
                    pasteboardItems: [[HistoryArchive.Representation(type: PasteboardTypes.plainText, data: Data(text.utf8))]])
            ])
    }

    func testPlainRoundTripIsCompressed() throws {
        let archive = sampleArchive()
        let data = try HistoryArchiveFile.encode(archive, password: nil)
        XCTAssertFalse(try HistoryArchiveFile.isEncrypted(data))
        XCTAssertLessThan(data.count, 1_500, "Repetitive text compresses")
        XCTAssertEqual(try HistoryArchiveFile.decode(data, password: nil), archive)
    }

    func testEncryptedRoundTripHidesContent() throws {
        let archive = sampleArchive(text: "Secret launch plan for Project Falcon")
        let data = try HistoryArchiveFile.encode(archive, password: "correct horse", iterations: iterations)
        XCTAssertTrue(try HistoryArchiveFile.isEncrypted(data))
        XCTAssertNil(data.range(of: Data("Falcon".utf8)), "No plaintext in an encrypted export")
        XCTAssertNil(data.range(of: Data("Notes".utf8)))
        XCTAssertEqual(try HistoryArchiveFile.decode(data, password: "correct horse"), archive)
        // Unicode normalisation: a composed and a decomposed "é" are the same password.
        let accented = try HistoryArchiveFile.encode(archive, password: "caf\u{E9} au lait", iterations: iterations)
        XCTAssertEqual(try HistoryArchiveFile.decode(accented, password: "cafe\u{301} au lait"), archive)
    }

    func testWrongOrMissingPasswordAndTampering() throws {
        let data = try HistoryArchiveFile.encode(sampleArchive(), password: "correct horse", iterations: iterations)
        XCTAssertThrowsError(try HistoryArchiveFile.decode(data, password: "wrong horse")) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .wrongPassword)
        }
        XCTAssertThrowsError(try HistoryArchiveFile.decode(data, password: nil)) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .passwordRequired)
        }
        var flipped = data
        flipped[flipped.count - 40] ^= 0x01
        XCTAssertThrowsError(try HistoryArchiveFile.decode(flipped, password: "correct horse")) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .wrongPassword, "Altered ciphertext fails authentication")
        }
        var header = data
        header[15] ^= 0x01  // uncompressed length is authenticated too
        XCTAssertThrowsError(try HistoryArchiveFile.decode(header, password: "correct horse"))
    }

    func testRejectsOtherFilesAndNewerVersions() throws {
        XCTAssertThrowsError(try HistoryArchiveFile.isEncrypted(Data("hello, not an export".utf8))) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .notAnArchive)
        }
        var newer = try HistoryArchiveFile.encode(sampleArchive(), password: nil)
        newer[HistoryArchiveFile.magic.count] = HistoryArchiveFile.version + 1
        XCTAssertThrowsError(try HistoryArchiveFile.decode(newer, password: nil)) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .unsupportedVersion)
        }
        let plain = try HistoryArchiveFile.encode(sampleArchive(), password: nil)
        XCTAssertThrowsError(try HistoryArchiveFile.decode(plain.prefix(plain.count - 10), password: nil)) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .damaged, "Truncated")
        }
        var flipped = plain
        flipped[plain.count - 100] ^= 0x01
        XCTAssertThrowsError(try HistoryArchiveFile.decode(flipped, password: nil)) {
            XCTAssertEqual($0 as? HistoryArchiveFile.FileError, .damaged, "Checksum catches a flipped bit")
        }
    }

    func testExpiringItemsAreCounted() {
        let now = Date()
        func item(daysAgo: Double, pinned: Bool = false, collected: Bool = false) -> HistoryArchive.Item {
            HistoryArchive.Item(
                createdAt: now.addingTimeInterval(-daysAgo * 86_400), lastCopiedAt: now.addingTimeInterval(-daysAgo * 86_400),
                copyCount: 1, sourceBundleID: nil, sourceAppName: nil, isPinned: pinned, pinOrder: pinned ? 1 : nil,
                customTitle: nil, snippetCategory: nil, recognizedText: nil, collectionIDs: collected ? [UUID()] : [],
                pasteboardItems: [])
        }
        let archive = HistoryArchive(
            exportedAt: now, appVersion: "test", collections: [],
            items: [item(daysAgo: 1), item(daysAgo: 40), item(daysAgo: 40, pinned: true), item(daysAgo: 90, collected: true)])
        XCTAssertEqual(archive.expiringCount(maxAge: 30 * 86_400, now: now), 1)
        XCTAssertEqual(archive.expiringCount(maxAge: nil, now: now), 0)
    }
}

// MARK: - Export and import through the repository

final class HistoryTransferTests: XCTestCase {
    private var storages: [TemporaryStorage] = []

    override func tearDown() {
        storages.forEach { $0.tearDown() }
        storages = []
    }

    private func makeRepository() throws -> ClipboardRepository {
        let storage = try TemporaryStorage()
        storages.append(storage)
        return try storage.makeRepository()
    }

    private func snippetRecord(_ text: String) -> CaptureRecord {
        var policy = CapturePolicy.testDefault
        policy.detectSensitiveContent = false
        return Fixtures.record(Fixtures.text(text), policy: policy)
    }

    /// History with a plain item, two pins (one titled), a command snippet in "Work", and an image with text.
    private func populatedSource() async throws -> (ClipboardRepository, ids: [String: UUID]) {
        let repository = try makeRepository()
        let base = Date().addingTimeInterval(-3_600)
        var ids: [String: UUID] = [:]
        ids["plain"] = try await repository.upsert(Fixtures.textRecord("just copied", at: base), duplicateHandling: .moveToTop).id
        let address = Fixtures.record(Fixtures.richText("Address line"), at: base.addingTimeInterval(10))
        ids["pinA"] = try await repository.upsert(address, duplicateHandling: .moveToTop).id
        let second = Fixtures.textRecord("Second pin", at: base.addingTimeInterval(20))
        ids["pinB"] = try await repository.upsert(second, duplicateHandling: .moveToTop).id
        try await repository.setPinned(true, id: ids["pinB"]!)
        try await repository.setPinned(true, id: ids["pinA"]!)  // pin order: B, A
        try await repository.setTitle("Home address", id: ids["pinA"]!)
        let work = try await repository.createCollection(name: "Work")
        ids["snippet"] = try await repository.saveSnippet(
            snippetRecord("git log --oneline"), title: "Log", category: .command, collectionID: work, replacing: nil)
        let png = Fixtures.image(seed: 0.7)
        let image = Fixtures.record(
            [[PasteboardRepresentation(type: PasteboardTypes.png, data: png)]], at: base.addingTimeInterval(30))
        ids["image"] = try await repository.upsert(image, duplicateHandling: .moveToTop).id
        try await repository.setRecognizedText("Receipt total 42", id: ids["image"]!)
        try await repository.setMembership(itemIDs: [ids["image"]!], collectionID: work, isMember: true)
        return (repository, ids)
    }

    func testExportAndImportIntoAnEmptyHistoryKeepsEverything() async throws {
        let (source, ids) = try await populatedSource()
        let (archive, unreadable) = try await source.exportArchive(scope: .everything, appVersion: "test")
        XCTAssertEqual(unreadable, 0)
        XCTAssertEqual(archive.items.count, 5)
        XCTAssertEqual(archive.collections.map(\.name), ["Work"])

        // Through the file format, as the app does.
        let file = try HistoryArchiveFile.encode(archive, password: "transfer pass", iterations: 10_000)
        let decoded = try HistoryArchiveFile.decode(file, password: "transfer pass")

        let target = try makeRepository()
        let summary = try await target.importArchive(decoded)
        XCTAssertEqual(summary, ImportSummary(inserted: 5, merged: 0, skipped: 0, pinned: 3, collectionsCreated: 1))

        let originalPins = try await source.pinnedSummaries().map(\.previewText)
        let importedPins = try await target.pinnedSummaries().map(\.previewText)
        XCTAssertEqual(importedPins, originalPins, "Pin order survives")

        let all = try await target.summaries()
        let byPreview = Dictionary(uniqueKeysWithValues: all.map { ($0.previewText, $0) })
        XCTAssertEqual(byPreview["Address line"]?.customTitle, "Home address")
        XCTAssertEqual(byPreview["Address line"]?.hasRichText, true)
        let snippet = try XCTUnwrap(byPreview["git log --oneline"])
        XCTAssertEqual(snippet.snippetCategory, .command)
        XCTAssertEqual(snippet.kind, .code)
        XCTAssertEqual(snippet.collectionIDs.count, 1)
        let image = try XCTUnwrap(all.first { $0.kind == .image })
        XCTAssertTrue(image.hasRecognizedText, "Recognised text is restored, not recognised again")
        XCTAssertEqual(image.collectionIDs, snippet.collectionIDs)
        XCTAssertNotNil(image.thumbnailKey, "Thumbnails are rebuilt")
        let pending = try await target.pendingRecognitionCount()
        XCTAssertEqual(pending, 0)
        let found = try await target.items(matching: HistoryQuery(search: "receipt"), limit: 5)
        XCTAssertEqual(found.map(\.id), [image.id])

        // Content is identical and encrypted at rest.
        let originalPayload = try await source.pasteboardItems(for: ids["pinA"]!)
        let importedPayload = try await target.pasteboardItems(for: byPreview["Address line"]!.id)
        XCTAssertEqual(importedPayload, originalPayload)
        for item in all {
            let sealed = try await target.isStoredEncrypted(id: item.id)
            XCTAssertTrue(sealed)
        }
    }

    func testPermanentOnlyExportLeavesOrdinaryItemsOut() async throws {
        let (source, _) = try await populatedSource()
        let (archive, _) = try await source.exportArchive(scope: .permanentOnly, appVersion: "test")
        XCTAssertEqual(archive.items.count, 4, "Two pins, the snippet and the collected image")
        XCTAssertFalse(archive.items.contains { !$0.isPermanent })
    }

    func testImportMergesWithExistingHistory() async throws {
        let (source, _) = try await populatedSource()
        let (archive, _) = try await source.exportArchive(scope: .everything, appVersion: "test")

        let target = try makeRepository()
        let existingPin = try await target.upsert(Fixtures.textRecord("Already pinned here"), duplicateHandling: .moveToTop).id
        try await target.setPinned(true, id: existingPin)
        let shared = try await target.upsert(Fixtures.textRecord("Second pin"), duplicateHandling: .moveToTop).id
        let localWork = try await target.createCollection(name: "work")  // same name, different case

        let summary = try await target.importArchive(archive)
        XCTAssertEqual(summary.inserted, 4)
        XCTAssertEqual(summary.merged, 1, "Same content is merged, not duplicated")
        XCTAssertEqual(summary.collectionsCreated, 0, "Matched by name")
        let total = try await target.count()
        XCTAssertEqual(total, 6)

        let pins = try await target.pinnedSummaries()
        XCTAssertEqual(pins.first?.id, existingPin, "Existing pins keep their place; imported pins follow")
        XCTAssertEqual(pins.map(\.previewText), ["Already pinned here", "Second pin", "Address line", "git log --oneline"])
        XCTAssertTrue(pins.contains { $0.id == shared }, "The existing item gained the pin")
        let collections = try await target.collections()
        XCTAssertEqual(collections.map(\.id), [localWork])
        XCTAssertEqual(collections.first?.itemCount, 2)
    }

    func testImportingTheSameArchiveTwiceChangesNothing() async throws {
        let (source, _) = try await populatedSource()
        let (archive, _) = try await source.exportArchive(scope: .everything, appVersion: "test")
        let target = try makeRepository()
        try await target.importArchive(archive)
        let second = try await target.importArchive(archive)
        XCTAssertEqual(second, ImportSummary(inserted: 0, merged: 5, skipped: 0, pinned: 0, collectionsCreated: 0))
        let total = try await target.count()
        XCTAssertEqual(total, 5)
        let pins = try await target.pinnedSummaries()
        XCTAssertEqual(pins.count, 3)
    }

    func testUnreadableItemsAreSkippedOnExport() async throws {
        let storage = try TemporaryStorage()
        storages.append(storage)
        let writer = try storage.makeRepository(inlineThreshold: 16)
        let large = Fixtures.textRecord(String(repeating: "large payload ", count: 20))
        _ = try await writer.upsert(large, duplicateHandling: .moveToTop)
        _ = try await writer.upsert(Fixtures.textRecord("small"), duplicateHandling: .moveToTop)
        // Delete the blob files: the large item can no longer be read.
        let blobs = try FileManager.default.contentsOfDirectory(
            at: storage.location.blobsDirectory, includingPropertiesForKeys: nil)
        for file in blobs {
            try FileManager.default.removeItem(at: file)
        }
        let (archive, unreadable) = try await writer.exportArchive(scope: .everything, appVersion: "test")
        XCTAssertEqual(unreadable, 1)
        XCTAssertEqual(archive.items.count, 1)
    }

    func testImportSummaryDescription() {
        let text = HistoryTransferController.describe(
            ImportSummary(inserted: 12, merged: 3, skipped: 1, pinned: 2, collectionsCreated: 1))
        XCTAssertTrue(text.contains("12 new items added"))
        XCTAssertTrue(text.contains("3 already in your history"))
        XCTAssertTrue(text.contains("1 item couldn't be read"))
    }
}

// MARK: - Export options dialog

@MainActor
final class ExportOptionsFormTests: XCTestCase {
    private let newline = #selector(NSResponder.insertNewline(_:))

    func testReturnInThePasswordFieldMovesToTheConfirmation() {
        let form = ExportOptionsForm()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [], backing: .buffered, defer: true)
        window.contentView?.addSubview(form.view)
        XCTAssertTrue(window.makeFirstResponder(form.password))

        form.password.stringValue = "a long password"
        XCTAssertTrue(
            form.control(form.password, textView: NSTextView(), doCommandBy: newline), "Return doesn't press Export…")
        XCTAssertTrue(window.firstResponder === form.confirmation.currentEditor(), "Typing continues in Confirm password")

        form.confirmation.stringValue = "a long password"
        XCTAssertFalse(form.control(form.password, textView: NSTextView(), doCommandBy: newline), "Both filled: Return exports")
        XCTAssertFalse(form.control(form.confirmation, textView: NSTextView(), doCommandBy: newline))
        XCTAssertFalse(
            form.control(form.password, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertTab(_:))))
    }

    func testTypingResumesInTheFirstEmptyField() {
        let form = ExportOptionsForm()
        XCTAssertTrue(form.firstEmptyField === form.password)
        form.password.stringValue = "a long password"
        XCTAssertTrue(form.firstEmptyField === form.confirmation, "After a mismatch only the confirmation is cleared")
        form.confirmation.stringValue = "a long password"
        XCTAssertTrue(form.firstEmptyField === form.password)
        form.encrypt.state = .off
        XCTAssertNil(form.firstEmptyField)
    }
}
