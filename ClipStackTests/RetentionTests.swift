import XCTest

@testable import ClipStack

final class RetentionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func candidate(_ index: Int, ageDays: Double, bytes: Int = 10, pinned: Bool = false) -> RetentionPlanner.Candidate {
        RetentionPlanner.Candidate(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
            lastCopiedAt: now.addingTimeInterval(-ageDays * 86_400), totalBytes: bytes, isPinned: pinned)
    }

    private func policy(
        maxItems: Int = 100, maxAgeDays: Double? = nil, maxBytes: Int = .max, preservePinned: Bool = true
    )
        -> RetentionPolicy
    {
        RetentionPolicy(
            maxItems: maxItems, maxAge: maxAgeDays.map { $0 * 86_400 }, maxBytes: maxBytes, preservePinned: preservePinned)
    }

    func testAgeLimit() {
        let items = [candidate(1, ageDays: 1), candidate(2, ageDays: 10), candidate(3, ageDays: 40)]
        let deleted = RetentionPlanner.itemsToDelete(from: items, policy: policy(maxAgeDays: 30), now: now)
        XCTAssertEqual(deleted, [items[2].id])
    }

    func testCountLimitRemovesOldest() {
        let items = (1...5).map { candidate($0, ageDays: Double($0)) }
        let deleted = RetentionPlanner.itemsToDelete(from: items, policy: policy(maxItems: 3), now: now)
        XCTAssertEqual(Set(deleted), Set([items[3].id, items[4].id]))
    }

    func testStorageLimitRemovesOldestUntilUnderLimit() {
        let items = [
            candidate(1, ageDays: 1, bytes: 50), candidate(2, ageDays: 2, bytes: 50), candidate(3, ageDays: 3, bytes: 50),
        ]
        let deleted = RetentionPlanner.itemsToDelete(from: items, policy: policy(maxBytes: 100), now: now)
        XCTAssertEqual(deleted, [items[2].id])
    }

    func testPinnedItemsArePreservedAndDoNotCount() {
        let items = [
            candidate(1, ageDays: 400, bytes: 1_000, pinned: true),
            candidate(2, ageDays: 1),
            candidate(3, ageDays: 2),
        ]
        let deleted = RetentionPlanner.itemsToDelete(
            from: items, policy: policy(maxItems: 2, maxAgeDays: 30, maxBytes: 100), now: now)
        XCTAssertTrue(deleted.isEmpty)
    }

    func testPinnedItemsAreRemovedWhenNotPreserved() {
        let items = [candidate(1, ageDays: 400, pinned: true), candidate(2, ageDays: 1)]
        let deleted = RetentionPlanner.itemsToDelete(from: items, policy: policy(maxAgeDays: 30, preservePinned: false), now: now)
        XCTAssertEqual(deleted, [items[0].id])
    }

    func testZeroMaxItemsRemovesAllUnpinned() {
        let items = [candidate(1, ageDays: 1), candidate(2, ageDays: 2, pinned: true)]
        XCTAssertEqual(RetentionPlanner.itemsToDelete(from: items, policy: policy(maxItems: 0), now: now), [items[0].id])
    }

    func testRepositoryEnforcesPolicy() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let current = Date()
        let pinned = try await repository.upsert(
            Fixtures.textRecord("pinned", at: current.addingTimeInterval(-100 * 86_400)), duplicateHandling: .moveToTop
        ).id
        try await repository.setPinned(true, id: pinned)
        try await repository.upsert(
            Fixtures.textRecord("expired", at: current.addingTimeInterval(-40 * 86_400)), duplicateHandling: .moveToTop)
        for index in 0..<5 {
            try await repository.upsert(
                Fixtures.textRecord("recent \(index)", at: current.addingTimeInterval(Double(-index))),
                duplicateHandling: .moveToTop)
        }

        let removed = try await repository.enforceRetention(
            RetentionPolicy(maxItems: 3, maxAge: 30 * 86_400, maxBytes: .max, preservePinned: true), now: current)
        XCTAssertEqual(removed, 3)  // one expired + two over the count limit
        let remaining = try await repository.summaries().map(\.previewText)
        XCTAssertEqual(remaining, ["recent 0", "recent 1", "recent 2", "pinned"])
    }
}
