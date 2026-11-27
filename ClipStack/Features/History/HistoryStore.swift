import Foundation
import Observation

/// Main-actor view of clipboard history for the interface.
///
/// Holds Sendable summaries fetched from the repository and refreshes after changes.
@MainActor
@Observable
final class HistoryStore {
    nonisolated static let recentLimit = 10

    private(set) var recent: [ClipboardItemSummary] = []
    private(set) var totalCount = 0

    @ObservationIgnored private let repository: ClipboardRepository
    @ObservationIgnored private let writer: PasteboardWriter
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(repository: ClipboardRepository, writer: PasteboardWriter) {
        self.repository = repository
        self.writer = writer
    }

    func refresh() async {
        do {
            async let items = repository.summaries(limit: Self.recentLimit)
            async let count = repository.count()
            recent = try await items
            totalCount = try await count
        } catch {
            Log.storage.error("History refresh failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Coalesces refresh requests.
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Copies a stored item back to the clipboard and moves it to the top.
    @discardableResult
    func copyToClipboard(_ id: UUID, plainTextOnly: Bool = false) async -> Bool {
        do {
            let items = try await repository.pasteboardItems(for: id)
            let written = plainTextOnly ? writer.writePlainText(from: items) : writer.write(items)
            if written {
                try await repository.touch(id: id)
                await refresh()
            }
            return written
        } catch {
            Log.storage.error("Copy back failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func togglePin(_ summary: ClipboardItemSummary) async {
        try? await repository.setPinned(!summary.isPinned, id: summary.id)
        await refresh()
    }

    func delete(_ id: UUID) async {
        try? await repository.delete(id: id)
        await refresh()
    }

    func clearHistory(keepPinned: Bool) async {
        do {
            let removed = try await repository.deleteAll(keepPinned: keepPinned)
            Log.storage.info("Cleared \(removed, privacy: .public) items")
        } catch {
            Log.storage.error("Clear failed: \(String(describing: error), privacy: .public)")
        }
        await refresh()
    }
}
