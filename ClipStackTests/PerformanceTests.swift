import XCTest

@testable import ClipStack

/// Coarse performance checks with generous bounds. Measured timings are printed so they can be
/// reported (see PROGRESS.md); the assertions only catch severe regressions.
final class PerformanceTests: XCTestCase {
    private func elapsedMilliseconds(_ start: ContinuousClock.Instant) -> Double {
        let duration = ContinuousClock.now - start
        return Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }

    func testTenThousandTextItems() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let base = Date()
        let records = (0..<10_000).map { index in
            Fixtures.textRecord(
                "Clipboard entry number \(index): " + String(repeating: "lorem ipsum ", count: index % 20),
                at: base.addingTimeInterval(Double(index)))
        }

        var start = ContinuousClock.now
        let inserted = try await repository.insertBatch(records)
        let insertMs = elapsedMilliseconds(start)
        XCTAssertEqual(inserted, 10_000)

        start = ContinuousClock.now
        let all = try await repository.summaries()
        let fetchAllMs = elapsedMilliseconds(start)
        XCTAssertEqual(all.count, 10_000)
        XCTAssertEqual(all.first?.previewText.hasPrefix("Clipboard entry number 9999"), true)

        start = ContinuousClock.now
        let recent = try await repository.summaries(limit: HistoryStore.recentLimit)
        let fetchRecentMs = elapsedMilliseconds(start)
        XCTAssertEqual(recent.count, HistoryStore.recentLimit)

        start = ContinuousClock.now
        let firstPage = try await repository.items(matching: HistoryQuery(), limit: PanelViewModel.pageSize)
        let firstPageMs = elapsedMilliseconds(start)
        XCTAssertEqual(firstPage.count, PanelViewModel.pageSize)

        start = ContinuousClock.now
        let searchPage = try await repository.items(
            matching: HistoryQuery(search: "\"number 512\""), limit: PanelViewModel.pageSize)
        let searchCount = try await repository.count(matching: HistoryQuery(search: "\"number 512\""))
        let searchMs = elapsedMilliseconds(start)
        XCTAssertEqual(searchCount, 11)  // 512 and 5120–5129
        XCTAssertEqual(searchPage.count, 11)

        start = ContinuousClock.now
        _ = try await repository.items(matching: HistoryQuery(search: "lorem"), limit: PanelViewModel.pageSize)
        _ = try await repository.count(matching: HistoryQuery(search: "lorem"))
        let broadSearchMs = elapsedMilliseconds(start)

        start = ContinuousClock.now
        try await repository.upsert(Fixtures.textRecord("one more"), duplicateHandling: .moveToTop)
        let singleUpsertMs = elapsedMilliseconds(start)

        start = ContinuousClock.now
        try await repository.upsert(Fixtures.textRecord("Clipboard entry number 5000: "), duplicateHandling: .moveToTop)
        let duplicateUpsertMs = elapsedMilliseconds(start)

        start = ContinuousClock.now
        let removed = try await repository.enforceRetention(
            RetentionPolicy(maxItems: 9_000, maxAge: nil, maxBytes: .max))
        let retentionMs = elapsedMilliseconds(start)
        XCTAssertEqual(removed, 1_001)

        print(
            String(
                format:
                    "PERF 10k: batch insert %.0f ms, fetch all %.0f ms, fetch recent %.1f ms, upsert new %.1f ms, upsert duplicate %.1f ms, retention (1,001 deletions) %.0f ms",
                insertMs, fetchAllMs, fetchRecentMs, singleUpsertMs, duplicateUpsertMs, retentionMs))
        print(
            String(
                format: "PERF 10k panel: first page (100) %.1f ms, narrow search+count %.1f ms, broad search+count %.1f ms",
                firstPageMs, searchMs, broadSearchMs))
        XCTAssertLessThan(firstPageMs, 150)
        XCTAssertLessThan(searchMs, 150)
        XCTAssertLessThan(broadSearchMs, 300)

        XCTAssertLessThan(fetchRecentMs, 250)
        XCTAssertLessThan(singleUpsertMs, 500)
        XCTAssertLessThan(fetchAllMs, 5_000)
    }

    func testClassificationAndHashingThroughput() {
        let processor = CaptureProcessor()
        let samples = (0..<1_000).map { Fixtures.snapshot(Fixtures.text("func sample\($0)() { return \($0) }\nlet x = \($0)")) }
        let start = ContinuousClock.now
        for sample in samples { _ = processor.process(sample, policy: .testDefault) }
        let perItem = elapsedMilliseconds(start) / Double(samples.count)
        print(String(format: "PERF processor: %.3f ms per text capture", perItem))
        XCTAssertLessThan(perItem, 20)
    }

    func testLargeImageThumbnail() throws {
        let image = Fixtures.image(width: 4_000, height: 3_000)
        let start = ContinuousClock.now
        let thumbnail = try XCTUnwrap(ThumbnailGenerator.thumbnail(from: image))
        let elapsed = elapsedMilliseconds(start)
        let size = try XCTUnwrap(ClipboardClassifier.imageDimensions(of: thumbnail))
        XCTAssertEqual(max(size.width, size.height), ThumbnailGenerator.defaultMaxPixelSize)
        print(
            String(
                format: "PERF thumbnail 4000x3000 → %d px: %.0f ms, %d bytes", ThumbnailGenerator.defaultMaxPixelSize, elapsed,
                thumbnail.count))
    }
}
