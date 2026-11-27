import CoreGraphics
import XCTest

@testable import ClipStack

final class PanelLayoutTests: XCTestCase {
    private let screens: [CGRect] = [
        CGRect(x: 0, y: 0, width: 1_280, height: 777),  // 13" with Dock and menu bar
        CGRect(x: 0, y: 70, width: 1_512, height: 912),  // Dock at the bottom
        CGRect(x: 1_512, y: -300, width: 3_008, height: 1_667),  // large external display, offset origin
        CGRect(x: 0, y: 0, width: 800, height: 260),  // pathological small area
    ]

    func testFrameStaysInsideVisibleArea() {
        for screen in screens {
            for position in PanelPosition.allCases {
                let frame = PanelLayout.frame(in: screen, position: position)
                XCTAssertTrue(screen.contains(frame), "\(position) on \(screen) → \(frame)")
                XCTAssertLessThanOrEqual(frame.width, PanelLayout.maxWidth)
                XCTAssertEqual(frame.midX, screen.midX, accuracy: 1, "Centred horizontally")
            }
        }
    }

    func testPositions() {
        let screen = screens[1]
        let bottom = PanelLayout.frame(in: screen, position: .bottom)
        let top = PanelLayout.frame(in: screen, position: .top)
        let center = PanelLayout.frame(in: screen, position: .center)
        XCTAssertEqual(bottom.minY, screen.minY + PanelLayout.margin)
        XCTAssertEqual(top.maxY, screen.maxY - PanelLayout.margin)
        XCTAssertEqual(center.midY, screen.midY, accuracy: 1)
        XCTAssertEqual(bottom.height, PanelLayout.preferredHeight)
    }

    func testWidthIsCappedOnLargeScreens() {
        XCTAssertEqual(PanelLayout.frame(in: screens[2], position: .bottom).width, PanelLayout.maxWidth)
    }

    func testCardSizeScalesWithPanelHeight() {
        let size = PanelLayout.cardSize(panelHeight: PanelLayout.preferredHeight)
        XCTAssertEqual(size.height, PanelLayout.preferredHeight - PanelLayout.chromeHeight)
        XCTAssertGreaterThan(size.width, size.height)
        XCTAssertGreaterThanOrEqual(PanelLayout.cardSize(panelHeight: 50).height, 120)
    }
}

@MainActor
final class PanelViewModelTests: XCTestCase {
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

    /// A model over a repository holding `count` text items ("item 0" oldest … newest last).
    private func makeModel(count: Int, pinned: [Int] = []) async throws -> (PanelViewModel, [UUID]) {
        let repository = try storage.makeRepository()
        let base = Date().addingTimeInterval(-Double(count) * 60)
        let records = (0..<count).map { Fixtures.textRecord("item \($0)", at: base.addingTimeInterval(Double($0) * 60)) }
        _ = try await repository.insertBatch(records)
        let ids = try await repository.summaries().reversed().map(\.id)  // oldest first
        for index in pinned { try await repository.setPinned(true, id: ids[index]) }
        let model = PanelViewModel(repository: repository)
        models.append(model)
        await model.reload().value
        return (model, Array(ids))
    }

    func testInitialLoadSelectsMostRecent() async throws {
        let (model, ids) = try await makeModel(count: 5)
        XCTAssertEqual(model.items.count, 5)
        XCTAssertEqual(model.selectedID, ids.last)
        XCTAssertEqual(model.totalCount, 5)
        XCTAssertFalse(model.hasMore)
    }

    func testSelectionIsClamped() async throws {
        let (model, _) = try await makeModel(count: 3)
        model.moveSelection(by: -1)
        XCTAssertEqual(model.selectedIndex, 0)
        model.moveSelection(by: 10)
        XCTAssertEqual(model.selectedIndex, 2)
        model.moveSelection(by: -1)
        XCTAssertEqual(model.selectedIndex, 1)
    }

    func testPagingLoadsMoreNearTheEnd() async throws {
        let (model, _) = try await makeModel(count: PanelViewModel.pageSize + 30)
        XCTAssertEqual(model.items.count, PanelViewModel.pageSize)
        XCTAssertTrue(model.hasMore)
        model.moveSelection(by: 5)
        XCTAssertNil(model.loadMoreIfNeeded(), "Far from the end: no extra page")
        model.moveSelection(by: PanelViewModel.pageSize - PanelViewModel.prefetchDistance - 5)
        await model.loadMoreIfNeeded()?.value
        XCTAssertEqual(model.items.count, PanelViewModel.pageSize + 30)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(Set(model.items.map(\.id)).count, model.items.count, "No duplicates across pages")
    }

    func testFilterAndSearch() async throws {
        let (model, ids) = try await makeModel(count: 12, pinned: [3])
        model.cycleFilter(by: 1)
        XCTAssertEqual(model.filter, .pinned)
        await model.reload().value
        XCTAssertEqual(model.items.map(\.id), [ids[3]])
        XCTAssertEqual(model.matchingCount, 1)

        model.filter = .all
        model.search = "item 1"  // matches "item 1", "item 10", "item 11"
        await model.reload().value
        XCTAssertEqual(model.matchingCount, 3)
    }

    func testQuickPinsFollowPinOrderAndPaste() async throws {
        let (model, ids) = try await makeModel(count: 5, pinned: [4, 0, 2])
        XCTAssertEqual(model.quickPins.map(\.id), [ids[4], ids[0], ids[2]])
        XCTAssertEqual(model.quickNumber(for: ids[0]), 2)
        XCTAssertNil(model.quickNumber(for: ids[1]))

        var pasted: [(UUID, PasteMode)] = []
        model.onPaste = { pasted.append(($0.id, $1)) }
        model.pasteQuickPin(number: 3, mode: .plainText)
        XCTAssertEqual(pasted.first?.0, ids[2])
        XCTAssertEqual(pasted.first?.1, .plainText)

        model.pasteQuickPin(number: 7)
        XCTAssertEqual(pasted.count, 1, "No pin #7: nothing pasted")
        XCTAssertNotNil(model.notice)
    }

    func testPinnedItemsNeedASecondDeletePress() async throws {
        let (model, ids) = try await makeModel(count: 3, pinned: [2])
        model.select(ids[2])
        XCTAssertNil(model.deleteSelected(), "First press only asks for confirmation")
        XCTAssertEqual(model.pendingDeleteID, ids[2])
        await model.deleteSelected()?.value
        XCTAssertFalse(model.items.contains { $0.id == ids[2] })
        XCTAssertEqual(model.totalCount, 2)
    }

    func testUnpinnedItemsDeleteImmediatelyAndSelectionMovesToNeighbour() async throws {
        let (model, ids) = try await makeModel(count: 3)
        model.select(ids[1])
        await model.deleteSelected()?.value
        XCTAssertEqual(model.items.count, 2)
        XCTAssertEqual(model.selectedID, ids[0])
    }

    func testTogglePinAndReorderInPinnedTab() async throws {
        let (model, ids) = try await makeModel(count: 3, pinned: [0, 1])
        model.select(ids[2])
        await model.togglePinSelected()?.value
        XCTAssertEqual(model.quickPins.map(\.id), [ids[0], ids[1], ids[2]])

        XCTAssertNil(model.moveSelectedPin(by: -1), "Reordering only works in the Pinned tab")
        model.filter = .pinned
        await model.reload().value
        model.select(ids[2])
        await model.moveSelectedPin(by: -2)?.value
        XCTAssertEqual(model.items.map(\.id), [ids[2], ids[0], ids[1]])
        XCTAssertEqual(model.selectedID, ids[2], "Selection follows the moved item")
    }

    func testRename() async throws {
        let (model, ids) = try await makeModel(count: 2)
        model.select(ids[0])
        model.beginRenameSelected()
        XCTAssertEqual(model.renamingID, ids[0])
        await model.commitRename("My snippet")?.value
        XCTAssertNil(model.renamingID)
        XCTAssertEqual(model.items.first { $0.id == ids[0] }?.customTitle, "My snippet")
    }

    func testEscapeClearsSearchBeforeClosing() async throws {
        let (model, _) = try await makeModel(count: 2)
        var closed = false
        model.onClose = { closed = true }
        model.search = "item"
        model.handleEscape()
        XCTAssertEqual(model.search, "")
        XCTAssertFalse(closed)
        model.handleEscape()
        XCTAssertTrue(closed)
    }
}
