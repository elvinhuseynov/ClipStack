import Foundation

/// Connects the monitor to storage: processes snapshots off the main thread, then persists them.
///
/// Captures are handled strictly in order, by chaining each one onto the previous task.
@MainActor
final class CaptureCoordinator {
    enum Result: Sendable {
        case stored(ClipboardRepository.UpsertResult, ContentKind)
        case skipped(SkipReason)
        /// Storing failed (for example, the disk is full). The error never contains content.
        case failed(Error?)
    }

    var onResult: ((Result) -> Void)?

    private let repository: ClipboardRepository
    private let processor: CaptureProcessor
    private var tail: Task<Void, Never>?

    init(repository: ClipboardRepository, processor: CaptureProcessor = CaptureProcessor()) {
        self.repository = repository
        self.processor = processor
    }

    func handle(_ snapshot: PasteboardSnapshot, policy: CapturePolicy) {
        let previous = tail
        tail = Task { [repository, processor] in
            await previous?.value
            let result = await Self.capture(snapshot, policy: policy, processor: processor, repository: repository)
            self.onResult?(result)
        }
    }

    /// Waits for every queued capture to finish (used by tests).
    func drain() async {
        await tail?.value
    }

    @concurrent
    private nonisolated static func capture(
        _ snapshot: PasteboardSnapshot, policy: CapturePolicy, processor: CaptureProcessor, repository: ClipboardRepository
    ) async -> Result {
        let start = ContinuousClock.now
        switch processor.process(snapshot, policy: policy) {
        case .skipped(let reason):
            return .skipped(reason)
        case .record(let record):
            do {
                let result = try await repository.upsert(record, duplicateHandling: policy.duplicateHandling)
                let elapsed = ContinuousClock.now - start
                Log.capture.info(
                    "Stored \(record.classification.kind.rawValue, privacy: .public), \(snapshot.totalBytes, privacy: .public) bytes, \(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public)"
                )
                return .stored(result, record.classification.kind)
            } catch {
                Log.capture.error("Failed to store capture: \(String(describing: error), privacy: .public)")
                return .failed(error)
            }
        }
    }
}
