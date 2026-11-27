import Foundation

/// Schedules retention passes: at launch, shortly after captures (debounced), and hourly.
@MainActor
final class RetentionService {
    private let repository: ClipboardRepository
    private let policy: () -> RetentionPolicy
    private let onPass: (Int) -> Void
    private var debounceTask: Task<Void, Never>?
    private var timer: Timer?

    static let debounceDelay: Duration = .seconds(2)
    static let periodicInterval: TimeInterval = 3_600

    init(repository: ClipboardRepository, policy: @escaping () -> RetentionPolicy, onPass: @escaping (Int) -> Void) {
        self.repository = repository
        self.policy = policy
        self.onPass = onPass
    }

    func start() {
        let timer = Timer(timeInterval: Self.periodicInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task { await runNow() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        debounceTask?.cancel()
    }

    /// Runs a pass after a short delay, coalescing bursts of captures into one pass.
    func scheduleSoon() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounceDelay)
            guard !Task.isCancelled else { return }
            await self?.runNow()
        }
    }

    @discardableResult
    func runNow() async -> Int {
        let policy = policy()
        do {
            let deleted = try await repository.enforceRetention(policy)
            if deleted > 0 { Log.retention.info("Retention removed \(deleted, privacy: .public) items") }
            onPass(deleted)
            return deleted
        } catch {
            Log.retention.error("Retention failed: \(String(describing: error), privacy: .public)")
            return 0
        }
    }
}
