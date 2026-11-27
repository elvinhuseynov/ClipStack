import XCTest

@testable import ClipStack

/// End-to-end engine tests: mock pasteboard → monitor → coordinator → repository.
@MainActor
final class CapturePipelineTests: XCTestCase {
    private struct Pipeline {
        let pasteboard: MockPasteboard
        let monitor: ClipboardMonitor
        let coordinator: CaptureCoordinator
        let repository: ClipboardRepository
        let storage: TemporaryStorage
    }

    private func makePipeline(policy: CapturePolicy = .testDefault) throws -> Pipeline {
        let storage = try TemporaryStorage()
        let repository = try storage.makeRepository()
        let pasteboard = MockPasteboard()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, policy: { policy }, frontmostApplication: { nil })
        let coordinator = CaptureCoordinator(repository: repository)
        monitor.onSnapshot = { coordinator.handle($0, policy: policy) }
        return Pipeline(
            pasteboard: pasteboard, monitor: monitor, coordinator: coordinator, repository: repository, storage: storage)
    }

    func testCopiedTextIsStored() async throws {
        let pipeline = try makePipeline()
        defer { pipeline.storage.tearDown() }
        pipeline.pasteboard.simulateCopy(text: "Hello from Safari")
        pipeline.monitor.poll()
        await pipeline.coordinator.drain()
        let summaries = try await pipeline.repository.summaries()
        XCTAssertEqual(summaries.map(\.previewText), ["Hello from Safari"])
    }

    func testCopyingTheSameTextTwiceKeepsOneItem() async throws {
        let pipeline = try makePipeline()
        defer { pipeline.storage.tearDown() }
        for text in ["same", "other", "same"] {
            pipeline.pasteboard.simulateCopy(text: text)
            pipeline.monitor.poll()
        }
        await pipeline.coordinator.drain()
        let summaries = try await pipeline.repository.summaries()
        XCTAssertEqual(summaries.map(\.previewText), ["same", "other"])
        XCTAssertEqual(summaries.first?.copyCount, 2)
    }

    func testSensitiveTextIsNeverPersisted() async throws {
        let pipeline = try makePipeline()
        defer { pipeline.storage.tearDown() }
        var results: [CaptureCoordinator.Result] = []
        pipeline.coordinator.onResult = { results.append($0) }
        pipeline.pasteboard.simulateCopy(text: "AKIA" + String(repeating: "Q", count: 16))
        pipeline.monitor.poll()
        await pipeline.coordinator.drain()
        let storedCount = try await pipeline.repository.count()
        XCTAssertEqual(storedCount, 0)
        guard case .skipped(.sensitiveContent) = results.first else { return XCTFail("Expected sensitive skip") }
    }

    func testCapturesAreProcessedInOrder() async throws {
        let pipeline = try makePipeline()
        defer { pipeline.storage.tearDown() }
        for index in 0..<20 {
            pipeline.pasteboard.simulateCopy(text: "item \(index)")
            pipeline.monitor.poll()
        }
        await pipeline.coordinator.drain()
        let summaries = try await pipeline.repository.summaries()
        XCTAssertEqual(summaries.count, 20)
        XCTAssertEqual(summaries.first?.previewText, "item 19")
        XCTAssertEqual(summaries.last?.previewText, "item 0")
    }
}
