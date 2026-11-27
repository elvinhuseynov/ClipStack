import XCTest

@testable import ClipStack

@MainActor
final class PasteQueueTests: XCTestCase {
    private func entry(_ title: String) -> PasteQueue.Entry {
        PasteQueue.Entry(itemID: UUID(), title: title, kind: .text)
    }

    func testAdvanceThroughQueue() {
        let queue = PasteQueue()
        var changes = 0
        queue.onChange = { changes += 1 }
        XCTAssertFalse(queue.isActive)
        queue.start([entry("a"), entry("b")])
        XCTAssertTrue(queue.isActive)
        XCTAssertEqual(queue.remaining, 2)
        XCTAssertEqual(queue.next?.title, "a")

        let first = queue.advance()
        XCTAssertEqual(first?.entry.title, "a")
        XCTAssertEqual(first?.number, 1)
        XCTAssertEqual(first?.total, 2)
        XCTAssertEqual(queue.advance()?.number, 2)
        XCTAssertFalse(queue.isActive)
        XCTAssertNil(queue.advance())
        XCTAssertEqual(changes, 3)
    }

    func testAppendExtendsActiveQueueOrStartsANewOne() {
        let queue = PasteQueue()
        queue.append([entry("a")])
        queue.append([entry("b")])
        XCTAssertEqual(queue.remaining, 2)
        _ = queue.advance()
        _ = queue.advance()
        queue.append([entry("c")])
        XCTAssertEqual(queue.entries.map(\.title), ["c"], "A finished queue is replaced")
        queue.clear()
        XCTAssertFalse(queue.isActive)
    }
}

@MainActor
final class PanelMultiSelectionTests: XCTestCase {
    private var storage: TemporaryStorage!
    /// Models created by a test; their in-flight loads finish before the store is deleted.
    private var models: [PanelViewModel] = []

    override func setUp() async throws {
        storage = try TemporaryStorage()
        models = []
    }

    override func tearDown() async throws {
        for model in models { await model.settle() }
        storage.tearDown()
    }

    /// Items "item 0" (oldest) … newest; the panel shows newest first.
    private func makeModel(count: Int, pinned: [Int] = []) async throws -> (PanelViewModel, [UUID]) {
        let repository = try storage.makeRepository()
        let base = Date().addingTimeInterval(-Double(count) * 60)
        _ = try await repository.insertBatch(
            (0..<count).map { Fixtures.textRecord("item \($0)", at: base.addingTimeInterval(Double($0) * 60)) })
        let ids = try await repository.summaries().reversed().map(\.id)
        for index in pinned { try await repository.setPinned(true, id: ids[index]) }
        let model = PanelViewModel(repository: repository)
        models.append(model)
        await model.reload().value
        return (model, Array(ids))
    }

    func testShiftArrowsExtendAndShrinkSelection() async throws {
        let (model, ids) = try await makeModel(count: 5)
        // Panel order: ids[4], ids[3], ids[2], …
        model.moveSelection(by: 1, extend: true)
        model.moveSelection(by: 1, extend: true)
        XCTAssertEqual(model.selectedItems.map(\.id), [ids[4], ids[3], ids[2]])
        XCTAssertEqual(model.selectionNumber(for: ids[2]), 3)
        XCTAssertTrue(model.isMultiSelection)

        model.moveSelection(by: -1, extend: true)
        XCTAssertEqual(model.selectedItems.map(\.id), [ids[4], ids[3]], "Moving back shrinks the selection")

        model.moveSelection(by: 1)
        XCTAssertFalse(model.isMultiSelection, "A plain arrow collapses the selection")
    }

    func testCommandClickTogglesAndEscapeCollapses() async throws {
        let (model, ids) = try await makeModel(count: 4)
        model.select(ids[0], toggle: true)
        model.select(ids[2], toggle: true)
        XCTAssertEqual(Set(model.selectedItems.map(\.id)), [ids[3], ids[0], ids[2]])
        model.select(ids[0], toggle: true)
        XCTAssertEqual(Set(model.selectedItems.map(\.id)), [ids[3], ids[2]])

        var closed = false
        model.onClose = { closed = true }
        model.handleEscape()
        XCTAssertFalse(model.isMultiSelection)
        XCTAssertFalse(closed, "First Escape only collapses the selection")
    }

    func testPasteAndQueueUseTheSelection() async throws {
        let (model, ids) = try await makeModel(count: 3)
        var pastedTogether: [UUID] = []
        var queued: ([UUID], Bool)?
        model.onPasteMultiple = { items, _ in pastedTogether = items.map(\.id) }
        model.onQueue = { items, startNow in queued = (items.map(\.id), startNow) }

        model.moveSelection(by: 1, extend: true)
        model.pasteSelected()
        XCTAssertEqual(pastedTogether, [ids[2], ids[1]])

        model.queueSelected(startNow: true)
        XCTAssertEqual(queued?.0, [ids[2], ids[1]])
        XCTAssertEqual(queued?.1, true)
    }

    func testBulkPinAndDeleteWithConfirmation() async throws {
        let (model, ids) = try await makeModel(count: 3, pinned: [2])
        model.moveSelection(by: 1, extend: true)  // ids[2] (pinned) + ids[1]
        await model.togglePinSelected()?.value
        XCTAssertEqual(model.quickPins.count, 2, "Pins every selected item when any is unpinned")

        model.select(ids[2])
        model.moveSelection(by: 1, extend: true)
        XCTAssertNil(model.deleteSelected(), "Permanent items need confirmation")
        await model.deleteSelected()?.value
        XCTAssertEqual(model.totalCount, 1)
    }

    func testScopeCyclingIncludesCollectionsAndMembership() async throws {
        let (model, ids) = try await makeModel(count: 3)
        let sql = try await model.repository.createCollection(name: "SQL")
        await model.reload().value

        model.select(ids[1])
        await model.toggleSelectedMembership(in: sql)?.value
        XCTAssertEqual(model.membership(of: sql).all, true)

        model.scope = .collection(sql)
        await model.reload().value
        XCTAssertEqual(model.items.map(\.id), [ids[1]])
        XCTAssertEqual(model.filter, .all)

        model.scope = .filter(.file)
        await model.reload().value
        model.cycleFilter(by: 1)
        XCTAssertEqual(model.scope, .collection(sql), "Collections follow the built-in filters")
        model.cycleFilter(by: 1)
        XCTAssertEqual(model.scope, .filter(.all))
    }

    func testNewCollectionFromSelection() async throws {
        let (model, ids) = try await makeModel(count: 2)
        model.select(ids[0])
        model.beginNewCollection()
        XCTAssertTrue(model.isEditingText)
        await model.commitNewCollection("Favourites")?.value
        XCTAssertFalse(model.isCreatingCollection)
        XCTAssertEqual(model.collections.map(\.name), ["Favourites"])
        XCTAssertEqual(model.collections.first?.itemCount, 1)
        XCTAssertNil(model.commitNewCollection("ignored"), "Nothing happens unless the field is open")
    }

    func testEditOnlyForText() async throws {
        let repository = try storage.makeRepository()
        try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image())]]),
            duplicateHandling: .moveToTop)
        let model = PanelViewModel(repository: repository)
        models.append(model)
        await model.reload().value
        var edited = false
        model.onEdit = { _ in edited = true }
        model.editSelected()
        XCTAssertFalse(edited)
        XCTAssertNotNil(model.notice)
    }

    func testPreviewFollowsSelection() async throws {
        let (model, ids) = try await makeModel(count: 3)
        var previewed: [UUID?] = []
        model.onPreviewChange = { previewed.append($0) }
        model.togglePreview()
        model.moveSelection(by: 1)
        model.togglePreview()
        XCTAssertEqual(previewed, [ids[2], ids[1], nil])
    }
}
