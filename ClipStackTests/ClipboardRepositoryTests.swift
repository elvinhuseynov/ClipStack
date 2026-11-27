import XCTest

@testable import ClipStack

final class ClipboardRepositoryTests: XCTestCase {
    private var storage: TemporaryStorage!

    override func setUpWithError() throws {
        storage = try TemporaryStorage()
    }

    override func tearDown() {
        storage.tearDown()
    }

    func testInsertAndFetchSummaries() async throws {
        let repository = try storage.makeRepository()
        let now = Date()
        try await repository.upsert(Fixtures.textRecord("first", at: now.addingTimeInterval(-10)), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("second", at: now), duplicateHandling: .moveToTop)

        let summaries = try await repository.summaries()
        XCTAssertEqual(summaries.map(\.previewText), ["second", "first"])
        let count = try await repository.count()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(summaries.first?.kind, .text)
    }

    func testDuplicateMovesToTopAndMerges() async throws {
        let repository = try storage.makeRepository()
        let now = Date()
        let first = try await repository.upsert(
            Fixtures.textRecord("same", at: now.addingTimeInterval(-20)), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("other", at: now.addingTimeInterval(-10)), duplicateHandling: .moveToTop)
        let again = try await repository.upsert(
            Fixtures.record(Fixtures.richText("same"), at: now), duplicateHandling: .moveToTop)

        XCTAssertEqual(again, .updated(first.id))
        let countAfterDuplicate = try await repository.count()
        XCTAssertEqual(countAfterDuplicate, 2)
        let summaries = try await repository.summaries()
        XCTAssertEqual(summaries.first?.id, first.id)
        XCTAssertEqual(summaries.first?.copyCount, 2)
        XCTAssertEqual(summaries.first?.kind, .richText, "Representations are replaced with the newest copy")
        let restored = try await repository.pasteboardItems(for: first.id)
        XCTAssertEqual(restored.first?.map(\.type), [PasteboardTypes.plainText, PasteboardTypes.rtf, PasteboardTypes.html])
    }

    func testDuplicateCanKeepOriginalPosition() async throws {
        let repository = try storage.makeRepository()
        let now = Date()
        let first = try await repository.upsert(
            Fixtures.textRecord("same", at: now.addingTimeInterval(-20)), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("other", at: now.addingTimeInterval(-10)), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("same", at: now), duplicateHandling: .keepOriginalPosition)

        let summaries = try await repository.summaries()
        XCTAssertEqual(summaries.last?.id, first.id)
        XCTAssertEqual(summaries.last?.copyCount, 2)
    }

    func testHistorySurvivesReopeningTheStore() async throws {
        var repository: ClipboardRepository? = try storage.makeRepository()
        let id = try await repository!.upsert(Fixtures.textRecord("persist me"), duplicateHandling: .moveToTop).id
        try await repository!.setPinned(true, id: id)
        repository = nil

        let reopened = try storage.makeRepository()
        let summaries = try await reopened.summaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries.first?.id, id)
        XCTAssertEqual(summaries.first?.previewText, "persist me")
        XCTAssertEqual(summaries.first?.isPinned, true)
    }

    func testLargePayloadsUseBlobStoreAndRoundTrip() async throws {
        let repository = try storage.makeRepository(inlineThreshold: 16)
        let image = Fixtures.image(width: 300, height: 200)
        let record = Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: image)]])
        let id = try await repository.upsert(record, duplicateHandling: .moveToTop).id

        let blobs = try BlobStore(directory: storage.location.blobsDirectory)
        XCTAssertEqual(blobs.allKeys().count, 1)
        let summary = try await repository.summary(id: id)
        XCTAssertEqual(summary?.kind, .image)
        XCTAssertEqual(summary?.imageWidth, 300)
        XCTAssertNotNil(summary?.thumbnailKey)
        let thumbnailKey = try XCTUnwrap(summary?.thumbnailKey)
        let thumbnail = await repository.thumbnailData(key: thumbnailKey)
        XCTAssertNotNil(thumbnail)

        let restored = try await repository.pasteboardItems(for: id)
        XCTAssertEqual(restored, [[PasteboardRepresentation(type: PasteboardTypes.png, data: image)]])

        try await repository.delete(id: id)
        XCTAssertTrue(blobs.allKeys().isEmpty, "Blob removed with its last reference")
        XCTAssertTrue(try BlobStore(directory: storage.location.thumbnailsDirectory).allKeys().isEmpty)
    }

    func testMultipleItemsRestoreInOrder() async throws {
        let repository = try storage.makeRepository()
        let items = Fixtures.files(["/tmp/one", "/tmp/two", "/tmp/three"])
        let id = try await repository.upsert(Fixtures.record(items), duplicateHandling: .moveToTop).id
        let restored = try await repository.pasteboardItems(for: id)
        XCTAssertEqual(restored, items)
        let fileCount = try await repository.summary(id: id)?.fileCount
        XCTAssertEqual(fileCount, 3)
    }

    func testClearHistoryKeepsPinned() async throws {
        let repository = try storage.makeRepository()
        let pinned = try await repository.upsert(Fixtures.textRecord("keep"), duplicateHandling: .moveToTop).id
        try await repository.upsert(Fixtures.textRecord("drop 1"), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("drop 2"), duplicateHandling: .moveToTop)
        try await repository.setPinned(true, id: pinned)

        let clearedUnpinned = try await repository.deleteAll(keepPermanent: true)
        XCTAssertEqual(clearedUnpinned, 2)
        let remainingIDs = try await repository.summaries().map(\.id)
        XCTAssertEqual(remainingIDs, [pinned])

        let clearedAll = try await repository.deleteAll(keepPermanent: false)
        XCTAssertEqual(clearedAll, 1)
        let finalCount = try await repository.count()
        XCTAssertEqual(finalCount, 0)
    }

    func testTouchMovesItemToTop() async throws {
        let repository = try storage.makeRepository()
        let now = Date()
        let old = try await repository.upsert(
            Fixtures.textRecord("old", at: now.addingTimeInterval(-60)), duplicateHandling: .moveToTop
        ).id
        try await repository.upsert(Fixtures.textRecord("new", at: now), duplicateHandling: .moveToTop)
        try await repository.touch(id: old, at: now.addingTimeInterval(1))
        let topID = try await repository.summaries().first?.id
        XCTAssertEqual(topID, old)
    }

    func testSweepRemovesOrphanedFiles() async throws {
        let repository = try storage.makeRepository()
        let blobs = try BlobStore(directory: storage.location.blobsDirectory)
        let orphan = try blobs.write(Data("orphan".utf8))
        XCTAssertTrue(blobs.contains(orphan))
        let sweptCount = try await repository.sweepOrphanedFiles()
        XCTAssertEqual(sweptCount, 1)
        XCTAssertFalse(blobs.contains(orphan))
    }

    func testStoragePermissionsAreOwnerOnly() async throws {
        let repository = try storage.makeRepository(inlineThreshold: 0)
        try await repository.upsert(Fixtures.textRecord("perm"), duplicateHandling: .moveToTop)
        let attributes = try FileManager.default.attributesOfItem(atPath: storage.location.root.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.int16Value, 0o700)

        let blobs = try BlobStore(directory: storage.location.blobsDirectory)
        let key = try XCTUnwrap(blobs.allKeys().first)
        let blobPath = storage.location.blobsDirectory.appending(path: String(key.prefix(2))).appending(path: key).path
        let blobAttributes = try FileManager.default.attributesOfItem(atPath: blobPath)
        XCTAssertEqual((blobAttributes[.posixPermissions] as? NSNumber)?.int16Value, 0o600)
    }

    func testBlobStoreRejectsInvalidKeys() throws {
        let blobs = try BlobStore(directory: storage.location.blobsDirectory)
        XCTAssertThrowsError(try blobs.read("../../etc/passwd"))
        XCTAssertFalse(BlobStore.isValidKey("ABC"))
    }

    func testUnreadableStoreIsMovedAsideAndRecreated() throws {
        try Data("not a database".utf8).write(to: storage.location.storeURL)
        let (_, status) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: storage.location.storeURL)
        guard case .recovered(let backup) = status else { return XCTFail("Expected recovery, got \(status)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: storage.location.root.appending(path: backup).path))
    }
}
