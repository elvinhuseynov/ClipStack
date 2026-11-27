import SwiftData
import XCTest

@testable import ClipStack

final class PinnedItemsAndQueryTests: XCTestCase {
    private var storage: TemporaryStorage!

    override func setUpWithError() throws {
        storage = try TemporaryStorage()
    }

    override func tearDown() {
        storage.tearDown()
    }

    /// Inserts `texts` with the first one oldest; returns IDs in insertion order.
    private func seed(_ repository: ClipboardRepository, _ texts: [String]) async throws -> [UUID] {
        let base = Date().addingTimeInterval(-Double(texts.count) * 60)
        var ids: [UUID] = []
        for (index, text) in texts.enumerated() {
            let record = Fixtures.textRecord(text, at: base.addingTimeInterval(Double(index) * 60))
            ids.append(try await repository.upsert(record, duplicateHandling: .moveToTop).id)
        }
        return ids
    }

    // MARK: Pins

    func testPinningAppendsToEndAndUnpinningClearsOrder() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["a", "b", "c"])
        try await repository.setPinned(true, id: ids[2])
        try await repository.setPinned(true, id: ids[0])
        try await repository.setPinned(true, id: ids[1])

        var pinned = try await repository.pinnedSummaries()
        XCTAssertEqual(pinned.map(\.id), [ids[2], ids[0], ids[1]], "New pins go to the end")

        try await repository.setPinned(false, id: ids[0])
        pinned = try await repository.pinnedSummaries()
        XCTAssertEqual(pinned.map(\.id), [ids[2], ids[1]])
        let unpinned = try await repository.summary(id: ids[0])
        XCTAssertNil(unpinned?.pinOrder)
        XCTAssertEqual(unpinned?.isPinned, false)
    }

    func testPinningAnAlreadyPinnedItemKeepsItsPosition() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["a", "b"])
        try await repository.setPinned(true, id: ids[0])
        try await repository.setPinned(true, id: ids[1])
        try await repository.setPinned(true, id: ids[0])
        let order = try await repository.pinnedSummaries().map(\.id)
        XCTAssertEqual(order, [ids[0], ids[1]])
    }

    func testReorderingPins() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["a", "b", "c", "d"])
        for id in ids { try await repository.setPinned(true, id: id) }

        try await repository.movePinned(id: ids[0], by: 1)
        var order = try await repository.pinnedSummaries().map(\.id)
        XCTAssertEqual(order, [ids[1], ids[0], ids[2], ids[3]])

        try await repository.movePinned(id: ids[3], toIndex: 0)
        order = try await repository.pinnedSummaries().map(\.id)
        XCTAssertEqual(order, [ids[3], ids[1], ids[0], ids[2]])

        try await repository.movePinned(id: ids[3], by: -5)  // clamped
        try await repository.movePinned(id: ids[2], by: 10)  // clamped
        order = try await repository.pinnedSummaries().map(\.id)
        XCTAssertEqual(order, [ids[3], ids[1], ids[0], ids[2]])
    }

    func testPinnedItemsSurviveClearHistoryAndDuplicates() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["keep me", "drop me"])
        try await repository.setPinned(true, id: ids[0])
        try await repository.setTitle("Important", id: ids[0])

        try await repository.deleteAll(keepPermanent: true)
        try await repository.upsert(Fixtures.textRecord("keep me"), duplicateHandling: .moveToTop)

        let remaining = try await repository.summaries()
        XCTAssertEqual(remaining.map(\.id), [ids[0]])
        XCTAssertEqual(remaining.first?.isPinned, true, "Copying pinned content again keeps it pinned")
        XCTAssertEqual(remaining.first?.customTitle, "Important")
        XCTAssertEqual(remaining.first?.copyCount, 2)
    }

    func testNormalizePinOrderAssignsMissingOrders() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["a", "b"])
        try await repository.setPinned(true, id: ids[0])
        let normalizedWhenComplete = try await repository.normalizePinOrder()
        XCTAssertEqual(normalizedWhenComplete, 0, "Nothing to do when every pin has an order")
    }

    // MARK: Titles

    func testTitlesAreSetTrimmedSearchableAndClearable() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["ssh deploy@host", "other"])
        try await repository.setTitle("  Staging Server  ", id: ids[0])

        let titled = try await repository.summary(id: ids[0])
        XCTAssertEqual(titled?.customTitle, "Staging Server")
        XCTAssertEqual(titled?.menuTitle, "Staging Server")

        let found = try await repository.items(matching: HistoryQuery(search: "STAGING"), limit: 10)
        XCTAssertEqual(found.map(\.id), [ids[0]], "Search matches titles, case-insensitively")

        try await repository.setTitle("   ", id: ids[0])
        let cleared = try await repository.summary(id: ids[0])
        XCTAssertNil(cleared?.customTitle)
        let notFound = try await repository.items(matching: HistoryQuery(search: "staging"), limit: 10)
        XCTAssertTrue(notFound.isEmpty)
    }

    // MARK: Queries

    func testFiltersByKind() async throws {
        let repository = try storage.makeRepository()
        try await repository.upsert(Fixtures.textRecord("plain words here"), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.record(Fixtures.richText("bold words")), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord("https://example.com"), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.textRecord(#"{"a": 1}"#), duplicateHandling: .moveToTop)
        try await repository.upsert(Fixtures.record(Fixtures.files(["/tmp/x.txt"])), duplicateHandling: .moveToTop)
        try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image())]]),
            duplicateHandling: .moveToTop)

        func kinds(_ filter: HistoryFilter) async throws -> Set<ContentKind> {
            Set(try await repository.items(matching: HistoryQuery(filter: filter), limit: 50).map(\.kind))
        }
        let text = try await kinds(.text)
        XCTAssertEqual(text, [.text, .richText], "Text includes rich text")
        let links = try await kinds(.link)
        XCTAssertEqual(links, [.link])
        let code = try await kinds(.code)
        XCTAssertEqual(code, [.code])
        let files = try await kinds(.file)
        XCTAssertEqual(files, [.file])
        let images = try await kinds(.image)
        XCTAssertEqual(images, [.image])
        let all = try await repository.count(matching: HistoryQuery(filter: .all))
        XCTAssertEqual(all, 6)
    }

    func testSearchCombinesWithFilterAndPinned() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["alpha one", "alpha two", "beta"])
        try await repository.setPinned(true, id: ids[1])

        let alpha = try await repository.items(matching: HistoryQuery(search: "ALPHA"), limit: 10)
        XCTAssertEqual(alpha.map(\.id), [ids[1], ids[0]], "Most recent first")
        let pinnedAlpha = try await repository.items(matching: HistoryQuery(filter: .pinned, search: "alpha"), limit: 10)
        XCTAssertEqual(pinnedAlpha.map(\.id), [ids[1]])
        let none = try await repository.count(matching: HistoryQuery(filter: .code, search: "alpha"))
        XCTAssertEqual(none, 0)
        let whitespace = try await repository.count(matching: HistoryQuery(search: "   "))
        XCTAssertEqual(whitespace, 3, "A blank search matches everything")
    }

    func testPaging() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, (0..<25).map { "item \($0)" })
        let first = try await repository.items(matching: HistoryQuery(), offset: 0, limit: 10)
        let second = try await repository.items(matching: HistoryQuery(), offset: 10, limit: 10)
        let third = try await repository.items(matching: HistoryQuery(), offset: 20, limit: 10)
        XCTAssertEqual(first.count + second.count + third.count, 25)
        XCTAssertEqual(first.first?.id, ids.last)
        XCTAssertEqual(third.last?.id, ids.first)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
    }

    func testFilterCycling() {
        XCTAssertEqual(HistoryFilter.all.cycled(by: 1), .pinned)
        XCTAssertEqual(HistoryFilter.all.cycled(by: -1), .file)
        XCTAssertEqual(HistoryFilter.file.cycled(by: 1), .all)
        XCTAssertEqual(HistoryQuery(search: "  MiXeD ").normalizedSearch, "mixed")
    }
}

/// Opening a Milestone 1 (Schema V1) store with the current schema keeps all data.
final class SchemaMigrationTests: XCTestCase {
    func testV1StoreMigratesToCurrentSchema() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let url = storage.location.storeURL
        let pinnedID = UUID()

        do {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            let pinned = SchemaV1.ClipboardItem(id: pinnedID, createdAt: Date(), contentHash: "text:pinned", kind: .text)
            pinned.previewText = "pinned in v1"
            pinned.searchText = "pinned in v1"
            pinned.isPinned = true
            context.insert(pinned)
            let other = SchemaV1.ClipboardItem(createdAt: Date().addingTimeInterval(-60), contentHash: "text:other", kind: .code)
            other.previewText = "let x = 1"
            context.insert(other)
            let representation = SchemaV1.ClipboardRepresentation(
                itemIndex: 0, order: 0, typeIdentifier: PasteboardTypes.plainText, byteCount: 12,
                inlineData: Data("pinned in v1".utf8), blobKey: nil)
            context.insert(representation)
            pinned.representations.append(representation)
            try context.save()
        }

        let repository = try storage.makeRepository()
        let summaries = try await repository.summaries()
        XCTAssertEqual(summaries.count, 2)
        let migrated = try XCTUnwrap(summaries.first { $0.id == pinnedID })
        XCTAssertTrue(migrated.isPinned)
        XCTAssertNil(migrated.customTitle)
        XCTAssertNil(migrated.pinOrder, "V1 pins have no order until normalised")

        let normalized = try await repository.normalizePinOrder()
        XCTAssertEqual(normalized, 1)
        let pins = try await repository.pinnedSummaries()
        XCTAssertEqual(pins.first?.pinOrder, 1)
        let restored = try await repository.pasteboardItems(for: pinnedID)
        XCTAssertEqual(restored, Fixtures.text("pinned in v1"))
    }
}
