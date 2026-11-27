import Foundation
import Observation

enum PasteMode: Sendable, Equatable {
    case original
    case plainText
}

/// State and behaviour of the clipboard panel. UI-independent, so it is unit-tested directly.
@MainActor
@Observable
final class PanelViewModel {
    nonisolated static let pageSize = 100
    /// Load the next page when the selection gets this close to the end of the loaded items.
    nonisolated static let prefetchDistance = 10
    nonisolated static let searchDebounce: Duration = .milliseconds(80)
    nonisolated static let quickPasteCount = 9

    // MARK: Query

    var search = "" {
        didSet { if search != oldValue { reload(debounce: true) } }
    }
    var filter: HistoryFilter = .all {
        didSet { if filter != oldValue { reload() } }
    }

    // MARK: Results

    private(set) var items: [ClipboardItemSummary] = []
    private(set) var matchingCount = 0
    private(set) var totalCount = 0
    /// The first pinned items in pin order, for ⌘1–⌘9 and number badges.
    private(set) var quickPins: [ClipboardItemSummary] = []
    private(set) var hasMore = false
    private(set) var hasLoaded = false
    var selectedID: UUID?

    // MARK: Transient UI state

    /// A pinned item awaiting a second ⌘⌫ before deletion.
    private(set) var pendingDeleteID: UUID?
    /// The item whose custom title is being edited.
    private(set) var renamingID: UUID?
    /// A short message shown in the footer (e.g. delete confirmation hint).
    private(set) var notice: String?
    /// Incremented to ask the view to focus the search field.
    private(set) var searchFocusRequest = 0
    /// Reference time for relative timestamps, refreshed when the panel opens.
    private(set) var now = Date()

    // MARK: Collaborators

    @ObservationIgnored let repository: ClipboardRepository
    @ObservationIgnored let thumbnails: ThumbnailCache
    @ObservationIgnored var onPaste: ((ClipboardItemSummary, PasteMode) -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    /// Called after the model changes history (pin, delete, rename), so other views can refresh.
    @ObservationIgnored var onHistoryChanged: (() -> Void)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var pageTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(repository: ClipboardRepository) {
        self.repository = repository
        self.thumbnails = ThumbnailCache(repository: repository)
    }

    var query: HistoryQuery { HistoryQuery(filter: filter, search: search) }

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return items.firstIndex { $0.id == selectedID }
    }

    var selectedItem: ClipboardItemSummary? {
        selectedIndex.map { items[$0] }
    }

    /// 1-based quick-paste number for a pinned item, if it is among the first nine pins.
    func quickNumber(for id: UUID) -> Int? {
        quickPins.prefix(Self.quickPasteCount).firstIndex { $0.id == id }.map { $0 + 1 }
    }

    // MARK: Presentation

    /// Resets transient state and reloads; called every time the panel opens.
    func prepareForPresentation() {
        now = Date()
        pendingDeleteID = nil
        renamingID = nil
        notice = nil
        if !search.isEmpty {
            search = ""  // triggers a debounced reload; replace it with an immediate one
        }
        selectedID = nil
        reload()
        requestSearchFocus()
    }

    func requestSearchFocus() {
        searchFocusRequest += 1
    }

    // MARK: Loading

    /// Reloads the first page for the current query. Returns the task so callers (and tests) can await it.
    @discardableResult
    func reload(debounce: Bool = false) -> Task<Void, Never> {
        loadTask?.cancel()
        pageTask?.cancel()
        generation += 1
        let generation = generation
        let query = query
        let previousSelection = selectedID
        let task = Task { [repository] in
            if debounce {
                try? await Task.sleep(for: Self.searchDebounce)
                guard !Task.isCancelled else { return }
            }
            do {
                let page = try await repository.items(matching: query, limit: Self.pageSize)
                let matching = try await repository.count(matching: query)
                let total = try await repository.count()
                let pins = try await repository.pinnedSummaries(limit: Self.quickPasteCount)
                guard generation == self.generation, !Task.isCancelled else { return }
                self.items = page
                self.matchingCount = matching
                self.totalCount = total
                self.quickPins = pins
                self.hasMore = page.count < matching
                self.hasLoaded = true
                if let previousSelection, page.contains(where: { $0.id == previousSelection }) {
                    self.selectedID = previousSelection
                } else {
                    self.selectedID = page.first?.id
                }
            } catch {
                guard generation == self.generation, !Task.isCancelled else { return }
                Log.storage.error("Panel load failed: \(String(describing: error), privacy: .public)")
            }
        }
        loadTask = task
        return task
    }

    /// Loads the next page if the selection is near the end of what is loaded.
    /// Returns the in-flight page load, if any, so callers can await it.
    @discardableResult
    func loadMoreIfNeeded() -> Task<Void, Never>? {
        if let pageTask { return pageTask }
        guard hasMore, let index = selectedIndex, index >= items.count - Self.prefetchDistance else {
            return nil
        }
        let generation = generation
        let query = query
        let offset = items.count
        let task = Task { [repository] in
            defer { if generation == self.generation { self.pageTask = nil } }
            guard let page = try? await repository.items(matching: query, offset: offset, limit: Self.pageSize),
                generation == self.generation
            else { return }
            let known = Set(self.items.map(\.id))
            self.items.append(contentsOf: page.filter { !known.contains($0.id) })
            self.hasMore = self.items.count < self.matchingCount && !page.isEmpty
        }
        pageTask = task
        return task
    }

    // MARK: Navigation

    func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        clearTransientState()
        let current = selectedIndex ?? (offset > 0 ? -1 : items.count)
        let next = min(max(current + offset, 0), items.count - 1)
        selectedID = items[next].id
        loadMoreIfNeeded()
    }

    func select(_ id: UUID) {
        if selectedID != id { clearTransientState() }
        selectedID = id
        loadMoreIfNeeded()
    }

    func cycleFilter(by offset: Int) {
        clearTransientState()
        filter = filter.cycled(by: offset)
    }

    /// Esc: cancels pending actions, then clears the search, then closes.
    func handleEscape() {
        if renamingID != nil {
            cancelRename()
        } else if pendingDeleteID != nil || notice != nil {
            clearTransientState()
        } else if !search.isEmpty {
            search = ""
        } else {
            onClose?()
        }
    }

    // MARK: Actions

    func pasteSelected(mode: PasteMode = .original) {
        guard let item = selectedItem else { return }
        onPaste?(item, mode)
    }

    /// ⌘1–⌘9: pastes pinned item `number` (1-based) regardless of the current filter.
    func pasteQuickPin(number: Int, mode: PasteMode = .original) {
        let index = number - 1
        guard quickPins.indices.contains(index) else {
            notice = quickPins.isEmpty ? "No pinned items yet — pin one with ⌘P" : "No pinned item #\(number)"
            return
        }
        onPaste?(quickPins[index], mode)
    }

    @discardableResult
    func togglePinSelected() -> Task<Void, Never>? {
        guard let item = selectedItem else { return nil }
        clearTransientState()
        return mutate { try await $0.setPinned(!item.isPinned, id: item.id) }
    }

    /// ⌘⌫. Unpinned items are deleted immediately; pinned items need a second press.
    @discardableResult
    func deleteSelected() -> Task<Void, Never>? {
        guard let item = selectedItem else { return nil }
        if item.isPinned, pendingDeleteID != item.id {
            pendingDeleteID = item.id
            notice = "Press ⌘⌫ again to delete this pinned item"
            return nil
        }
        clearTransientState()
        // Keep the selection at the same position after deletion.
        if let index = selectedIndex {
            let neighbour = items.indices.contains(index + 1) ? items[index + 1] : (index > 0 ? items[index - 1] : nil)
            selectedID = neighbour?.id
        }
        return mutate { try await $0.delete(id: item.id) }
    }

    /// ⌥← / ⌥→ in the Pinned tab.
    @discardableResult
    func moveSelectedPin(by offset: Int) -> Task<Void, Never>? {
        guard filter == .pinned, search.isEmpty, let item = selectedItem, item.isPinned else { return nil }
        clearTransientState()
        return mutate { try await $0.movePinned(id: item.id, by: offset) }
    }

    /// Drag and drop in the Pinned tab.
    @discardableResult
    func movePin(_ id: UUID, toIndex index: Int) -> Task<Void, Never>? {
        guard filter == .pinned, search.isEmpty else { return nil }
        return mutate { try await $0.movePinned(id: id, toIndex: index) }
    }

    func beginRenameSelected() {
        guard let item = selectedItem else { return }
        clearTransientState()
        renamingID = item.id
    }

    @discardableResult
    func commitRename(_ title: String) -> Task<Void, Never>? {
        guard let id = renamingID else { return nil }
        renamingID = nil
        requestSearchFocus()
        return mutate { try await $0.setTitle(title, id: id) }
    }

    func cancelRename() {
        renamingID = nil
        requestSearchFocus()
    }

    /// Called when history changed elsewhere (a new capture). Reloads only if results are shown.
    func historyDidChange(isVisible: Bool) {
        if isVisible { reload() } else { hasLoaded = false }
    }

    private func clearTransientState() {
        pendingDeleteID = nil
        notice = nil
    }

    /// Runs a repository mutation, then reloads and notifies observers.
    private func mutate(_ operation: @escaping @Sendable (ClipboardRepository) async throws -> Void) -> Task<Void, Never> {
        Task { [repository] in
            do {
                try await operation(repository)
            } catch {
                Log.storage.error("Panel action failed: \(String(describing: error), privacy: .public)")
            }
            await self.reload().value
            self.onHistoryChanged?()
        }
    }
}
