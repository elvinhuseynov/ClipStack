import SwiftData
import XCTest

@testable import ClipStack

final class CollectionsTests: XCTestCase {
    private var storage: TemporaryStorage!

    override func setUpWithError() throws {
        storage = try TemporaryStorage()
    }

    override func tearDown() {
        storage.tearDown()
    }

    private func seed(_ repository: ClipboardRepository, _ texts: [String]) async throws -> [UUID] {
        var ids: [UUID] = []
        for (index, text) in texts.enumerated() {
            let record = Fixtures.textRecord(text, at: Date().addingTimeInterval(Double(index - texts.count) * 60))
            ids.append(try await repository.upsert(record, duplicateHandling: .moveToTop).id)
        }
        return ids
    }

    func testCreateRenameReorderDelete() async throws {
        let repository = try storage.makeRepository()
        let sql = try await repository.createCollection(name: "  SQL  ")
        let replies = try await repository.createCollection(name: "Replies")
        let empty = try await repository.createCollection(name: "   ")

        var collections = try await repository.collections()
        XCTAssertEqual(collections.map(\.name), ["SQL", "Replies", "Untitled Collection"])

        try await repository.renameCollection(id: replies, to: "Email replies")
        try await repository.moveCollection(id: empty, toIndex: 0)
        collections = try await repository.collections()
        XCTAssertEqual(collections.map(\.name), ["Untitled Collection", "SQL", "Email replies"])

        try await repository.deleteCollection(id: empty)
        collections = try await repository.collections()
        XCTAssertEqual(collections.map(\.id), [sql, replies])
    }

    func testMembershipQueryAndSummaries() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["select 1", "hello", "select 2"])
        let sql = try await repository.createCollection(name: "SQL")
        try await repository.setMembership(itemIDs: [ids[0], ids[2]], collectionID: sql, isMember: true)
        try await repository.setMembership(itemIDs: [ids[0]], collectionID: sql, isMember: true)  // idempotent

        let members = try await repository.items(matching: .collection(sql), limit: 10)
        XCTAssertEqual(Set(members.map(\.id)), [ids[0], ids[2]])
        XCTAssertTrue(members.allSatisfy { $0.collectionIDs == [sql] && $0.isPermanent })
        let count = try await repository.collections().first?.itemCount
        XCTAssertEqual(count, 2)

        let searched = try await repository.items(matching: HistoryQuery(search: "2", collectionID: sql), limit: 10)
        XCTAssertEqual(searched.map(\.id), [ids[2]], "Search combines with the collection scope")

        try await repository.setMembership(itemIDs: [ids[2]], collectionID: sql, isMember: false)
        let remaining = try await repository.count(matching: .collection(sql))
        XCTAssertEqual(remaining, 1)
    }

    func testCollectedItemsArePermanentAndSurviveCollectionDeletion() async throws {
        let repository = try storage.makeRepository()
        let ids = try await seed(repository, ["keep", "drop", "old"])
        let collection = try await repository.createCollection(name: "Keep")
        try await repository.setMembership(itemIDs: [ids[0], ids[2]], collectionID: collection, isMember: true)

        try await repository.deleteAll(keepPermanent: true)
        var remaining = try await repository.summaries().map(\.id)
        XCTAssertEqual(Set(remaining), [ids[0], ids[2]], "Clear History keeps collected items")

        let removed = try await repository.enforceRetention(RetentionPolicy(maxItems: 0, maxAge: 1, maxBytes: 0))
        XCTAssertEqual(removed, 0, "Retention never removes collected items")

        try await repository.deleteCollection(id: collection)
        remaining = try await repository.summaries().map(\.id)
        XCTAssertEqual(Set(remaining), [ids[0], ids[2]], "Deleting a collection keeps its items")
        let afterDeletion = try await repository.enforceRetention(RetentionPolicy(maxItems: 0, maxAge: nil, maxBytes: .max))
        XCTAssertEqual(afterDeletion, 2, "Without a collection they expire like other items")
    }
}

final class SearchFilterIntegrationTests: XCTestCase {
    func testTokensFilterResults() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let now = Date()
        let safari = SourceApplication(bundleID: "com.apple.Safari", name: "Safari")
        let notes = SourceApplication(bundleID: "com.apple.Notes", name: "Notes")
        let old = try await repository.upsert(
            Fixtures.record(Fixtures.text("invoice from march"), at: now.addingTimeInterval(-40 * 86_400), source: safari),
            duplicateHandling: .moveToTop
        ).id
        let recent = try await repository.upsert(
            Fixtures.record(Fixtures.text("invoice draft"), at: now.addingTimeInterval(-3_600), source: notes),
            duplicateHandling: .moveToTop
        ).id
        let link = try await repository.upsert(
            Fixtures.record(Fixtures.text("https://example.com/invoice"), at: now, source: safari), duplicateHandling: .moveToTop
        ).id
        try await repository.performMaintenance()

        func ids(_ search: String, filter: HistoryFilter = .all) async throws -> Set<UUID> {
            Set(try await repository.items(matching: HistoryQuery(filter: filter, search: search), limit: 50).map(\.id))
        }
        let all = try await ids("invoice")
        XCTAssertEqual(all, [old, recent, link])
        let fromSafari = try await ids("invoice app:safari")
        XCTAssertEqual(fromSafari, [old, link])
        let byBundle = try await ids("app:com.apple.notes")
        XCTAssertEqual(byBundle, [recent])
        let links = try await ids("type:link")
        XCTAssertEqual(links, [link])
        let textTab = try await ids("type:link", filter: .text)
        XCTAssertTrue(textTab.isEmpty, "Text tab ∩ type:link is empty")
        let lastWeek = try await ids("invoice after:7d")
        XCTAssertEqual(lastWeek, [recent, link])
        let older = try await ids("before:30d")
        XCTAssertEqual(older, [old])
        let and = try await ids("invoice draft")
        XCTAssertEqual(and, [recent], "All words must match")
        let phrase = try await ids("\"from march\"")
        XCTAssertEqual(phrase, [old])
        try await repository.setPinned(true, id: recent)
        let pinned = try await ids("is:pinned")
        XCTAssertEqual(pinned, [recent])
    }
}

final class SnippetTests: XCTestCase {
    private func snippetRecord(_ text: String) -> CaptureRecord {
        var policy = CapturePolicy.testDefault
        policy.detectSensitiveContent = false
        let snapshot = PasteboardSnapshot(
            changeCount: 0, items: Fixtures.text(text), source: SourceApplication(bundleID: "test", name: "Snippet"),
            capturedAt: Date())
        guard case .record(let record) = CaptureProcessor().process(snapshot, policy: policy) else { fatalError() }
        return record
    }

    func testNewSnippetIsPinnedTitledAndCollected() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let collection = try await repository.createCollection(name: "Replies")
        let id = try await repository.saveSnippet(
            snippetRecord("Kind regards,\nAlex"), title: "Signature", collectionID: collection, replacing: nil)

        let summary = try await repository.summary(id: id)
        XCTAssertEqual(summary?.isSnippet, true)
        XCTAssertEqual(summary?.isPinned, true)
        XCTAssertEqual(summary?.customTitle, "Signature")
        XCTAssertEqual(summary?.collectionIDs, [collection])
        let found = try await repository.items(matching: HistoryQuery(search: "signature"), limit: 5)
        XCTAssertEqual(found.map(\.id), [id])
    }

    func testEditingReplacesContent() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let original = try await repository.upsert(Fixtures.record(Fixtures.richText("Old text")), duplicateHandling: .moveToTop)
            .id
        let edited = try await repository.saveSnippet(
            snippetRecord("New text"), title: nil, collectionID: nil, replacing: original)

        XCTAssertEqual(edited, original)
        let items = try await repository.pasteboardItems(for: original)
        XCTAssertEqual(items, Fixtures.text("New text"), "Edited items are stored as plain text")
        let oldMatches = try await repository.count(matching: HistoryQuery(search: "old"))
        XCTAssertEqual(oldMatches, 0)
        let summary = try await repository.summary(id: original)
        XCTAssertEqual(summary?.isPinned, true)

        // Copying the new text again merges into the edited item.
        let merged = try await repository.upsert(Fixtures.textRecord("New text"), duplicateHandling: .moveToTop)
        XCTAssertEqual(merged, .updated(original))
    }
}

final class TextRecognitionTests: XCTestCase {
    func testVisionFindsTextInAnImage() throws {
        let text = try XCTUnwrap(TextRecognizer.recognizeText(in: Fixtures.textImage("Invoice 4711 paid")))
        XCTAssertTrue(text.lowercased().contains("invoice"), "Recognised: \(text.count) characters")
        XCTAssertTrue(text.contains("4711"))
        XCTAssertNil(TextRecognizer.recognizeText(in: Fixtures.image()), "A plain colour has no text")
        XCTAssertNil(TextRecognizer.recognizeText(in: Data("not an image".utf8)))
    }

    @MainActor
    func testSchedulerIndexesImagesAndSkipsSensitiveText() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let invoice = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: 0.1))]]),
            duplicateHandling: .moveToTop
        ).id
        let secret = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(seed: 0.9))]]),
            duplicateHandling: .moveToTop
        ).id
        let pending = try await repository.pendingRecognitionCount()
        XCTAssertEqual(pending, 2)

        // A stub recogniser keyed by image bytes; the real Vision path is tested above.
        let invoiceData = Fixtures.image(seed: 0.1)
        let key = "AKIA" + String(repeating: "Z", count: 16)
        let scheduler = RecognitionScheduler(
            repository: repository, isEnabled: { true }, detectSensitive: { true },
            recognize: { data in data == invoiceData ? "Invoice total 42 EUR" : "aws key \(key)" })
        var notified = 0
        scheduler.onRecognized = { notified += 1 }
        await scheduler.schedule()?.value

        let remaining = try await repository.pendingRecognitionCount()
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(notified, 1)
        let found = try await repository.items(matching: HistoryQuery(search: "invoice total"), limit: 5)
        XCTAssertEqual(found.map(\.id), [invoice])
        XCTAssertEqual(found.first?.hasRecognizedText, true)
        let leaked = try await repository.count(matching: HistoryQuery(search: "akia"))
        XCTAssertEqual(leaked, 0, "Sensitive recognised text is not indexed")
        let detail = try await repository.detail(id: secret)
        XCTAssertNil(detail?.recognizedText)
    }

    @MainActor
    func testDisabledSchedulerDoesNothing() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image())]]),
            duplicateHandling: .moveToTop)
        let scheduler = RecognitionScheduler(
            repository: repository, isEnabled: { false }, detectSensitive: { true }, recognize: { _ in "x" })
        XCTAssertNil(scheduler.schedule())
        let pending = try await repository.pendingRecognitionCount()
        XCTAssertEqual(pending, 1)
    }
}

final class SchemaV2MigrationTests: XCTestCase {
    func testV2StoreMigratesAndIsBackfilled() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV2.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: storage.location.storeURL, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            let item = SchemaV2.ClipboardItem(id: id, createdAt: Date(), contentHash: "text:v2", kind: .text)
            item.previewText = "made in v2"
            item.searchText = "made in v2"
            item.sourceAppName = "Notes"
            item.sourceBundleID = "com.apple.Notes"
            item.isPinned = true
            item.pinOrder = 1
            item.customTitle = "Titled"
            item.titleSearchText = "titled"
            context.insert(item)
            try context.save()
        }

        let repository = try storage.makeRepository()
        let before = try await repository.count(matching: HistoryQuery(search: "made"))
        XCTAssertEqual(before, 0, "The search index is empty until maintenance runs")
        try await repository.performMaintenance()

        let found = try await repository.items(matching: HistoryQuery(search: "titled app:notes"), limit: 5)
        XCTAssertEqual(found.map(\.id), [id])
        XCTAssertEqual(found.first?.isPinned, true)
        XCTAssertEqual(found.first?.collectionIDs, [])
        let collections = try await repository.collections()
        XCTAssertTrue(collections.isEmpty)
    }
}
