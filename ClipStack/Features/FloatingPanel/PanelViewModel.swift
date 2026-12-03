import Foundation
import Observation

enum PasteMode: Sendable, Equatable {
    case original
    case plainText
}

/// What the card strip shows: one of the built-in filters, or one collection.
enum PanelScope: Hashable, Sendable {
    case filter(HistoryFilter)
    case collection(UUID)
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
    /// The built-in filter. Choosing a filter leaves any collection scope.
    var filter: HistoryFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            collectionID = nil
            reload()
        }
    }
    /// The selected collection, if the strip shows one collection.
    private(set) var collectionID: UUID?

    var scope: PanelScope {
        get { collectionID.map(PanelScope.collection) ?? .filter(filter) }
        set {
            switch newValue {
            case .filter(let newFilter):
                let changed = collectionID != nil || filter != newFilter
                collectionID = nil
                if filter != newFilter {
                    filter = newFilter  // reloads
                } else if changed {
                    reload()
                }
            case .collection(let id):
                guard collectionID != id else { return }
                if filter != .all { withoutReload { filter = .all } }
                collectionID = id
                reload()
            }
        }
    }

    // MARK: Results

    private(set) var items: [ClipboardItemSummary] = []
    private(set) var matchingCount = 0
    private(set) var totalCount = 0
    /// The first pinned items in pin order, for ⌘1–⌘9 and number badges.
    private(set) var quickPins: [ClipboardItemSummary] = []
    private(set) var collections: [CollectionSummary] = []
    private(set) var hasMore = false
    private(set) var hasLoaded = false

    // MARK: Selection

    /// The focused card (keyboard cursor). Always part of `selectedIDs` when set.
    var selectedID: UUID? {
        didSet {
            if selectedID != oldValue, isPreviewOpen { onPreviewChange?(selectedID) }
        }
    }
    /// All selected cards, in the order they were selected (multi-selection with ⇧ or ⌘).
    private(set) var selectedIDs: [UUID] = []

    var isMultiSelection: Bool { selectedIDs.count > 1 }

    // MARK: Transient UI state

    /// Items awaiting a second ⌘⌫ before deletion (pinned or in a collection).
    private(set) var pendingDeleteIDs: [UUID] = []
    /// The item whose custom title is being edited.
    private(set) var renamingID: UUID?
    /// True while the inline "new collection" field is shown.
    private(set) var isCreatingCollection = false
    private(set) var isPreviewOpen = false
    /// A short message shown in the footer (e.g. delete confirmation hint).
    private(set) var notice: String?
    /// Incremented to ask the view to focus the search field.
    private(set) var searchFocusRequest = 0
    /// Reference time for relative timestamps, refreshed when the panel opens.
    private(set) var now = Date()

    /// Compatibility for single-item callers and tests.
    var pendingDeleteID: UUID? { pendingDeleteIDs.count == 1 ? pendingDeleteIDs.first : nil }

    /// True while a text field other than search has focus; the panel then passes keys through.
    var isEditingText: Bool { renamingID != nil || isCreatingCollection }

    // MARK: Collaborators

    @ObservationIgnored let repository: ClipboardRepository
    @ObservationIgnored let thumbnails: ThumbnailCache
    @ObservationIgnored var onPaste: ((ClipboardItemSummary, PasteMode) -> Void)?
    /// Several items selected: paste them together (text) or as a queue (mixed kinds).
    @ObservationIgnored var onPasteMultiple: (([ClipboardItemSummary], PasteMode) -> Void)?
    /// Queue items; `startNow` also pastes the first one.
    @ObservationIgnored var onQueue: (([ClipboardItemSummary], _ startNow: Bool) -> Void)?
    @ObservationIgnored var onNewSnippet: (() -> Void)?
    /// Copies the text found in an image item (⇧⌘C).
    @ObservationIgnored var onCopyImageText: ((ClipboardItemSummary) -> Void)?
    @ObservationIgnored var onEdit: ((ClipboardItemSummary) -> Void)?
    /// Developer Tools: open one item in Inspect, or compare two.
    @ObservationIgnored var onInspect: ((ClipboardItemSummary) -> Void)?
    @ObservationIgnored var onCompare: ((ClipboardItemSummary, ClipboardItemSummary) -> Void)?
    /// Mirrors the setting; when off, developer actions are hidden and their keys do nothing.
    var developerToolsEnabled = true
    /// The preview should show this item, or close (`nil`).
    @ObservationIgnored var onPreviewChange: ((UUID?) -> Void)?
    @ObservationIgnored var onClose: (() -> Void)?
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    /// Called after the model changes history (pin, delete, rename), so other views can refresh.
    @ObservationIgnored var onHistoryChanged: (() -> Void)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var pageTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var suppressReload = false

    init(repository: ClipboardRepository) {
        self.repository = repository
        self.thumbnails = ThumbnailCache(repository: repository)
    }

    var query: HistoryQuery { HistoryQuery(filter: filter, search: search, collectionID: collectionID) }

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return items.firstIndex { $0.id == selectedID }
    }

    var selectedItem: ClipboardItemSummary? {
        selectedIndex.map { items[$0] }
    }

    /// Selected items in selection order (only those currently loaded).
    var selectedItems: [ClipboardItemSummary] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = selectedIDs.isEmpty ? selectedID.map { [$0] } ?? [] : selectedIDs
        return ids.compactMap { byID[$0] }
    }

    func isSelected(_ id: UUID) -> Bool {
        id == selectedID || selectedIDs.contains(id)
    }

    /// 1-based position in a multi-selection, for the selection badge.
    func selectionNumber(for id: UUID) -> Int? {
        guard isMultiSelection else { return nil }
        return selectedIDs.firstIndex(of: id).map { $0 + 1 }
    }

    /// 1-based quick-paste number for a pinned item, if it is among the first nine pins.
    func quickNumber(for id: UUID) -> Int? {
        quickPins.prefix(Self.quickPasteCount).firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// Filters first, then collections: the order of the chips and of ⇥ cycling.
    var scopes: [PanelScope] {
        HistoryFilter.allCases.map(PanelScope.filter) + collections.map { .collection($0.id) }
    }

    var currentCollection: CollectionSummary? {
        collectionID.flatMap { id in collections.first { $0.id == id } }
    }

    // MARK: Presentation

    /// Resets transient state and reloads; called every time the panel opens.
    func prepareForPresentation() {
        now = Date()
        pendingDeleteIDs = []
        renamingID = nil
        isCreatingCollection = false
        isPreviewOpen = false
        notice = nil
        if !search.isEmpty {
            withoutReload { search = "" }
        }
        selectedID = nil
        selectedIDs = []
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
        if suppressReload, let loadTask { return loadTask }
        loadTask?.cancel()
        pageTask?.cancel()
        pageTask = nil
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
                let collections = try await repository.collections()
                guard generation == self.generation, !Task.isCancelled else { return }
                self.items = page
                self.matchingCount = matching
                self.totalCount = total
                self.quickPins = pins
                self.collections = collections
                if let id = self.collectionID, !collections.contains(where: { $0.id == id }) {
                    self.collectionID = nil  // the collection was deleted elsewhere
                }
                self.hasMore = page.count < matching
                self.hasLoaded = true
                let visible = Set(page.map(\.id))
                self.selectedIDs = self.selectedIDs.filter(visible.contains)
                if let previousSelection, visible.contains(previousSelection) {
                    self.selectedID = previousSelection
                } else {
                    self.selectedID = page.first?.id
                }
                if self.selectedIDs.count <= 1 { self.selectedIDs = self.selectedID.map { [$0] } ?? [] }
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

    /// Waits until no load is in flight (used by tests before tearing down storage).
    func settle() async {
        while let task = loadTask ?? pageTask {
            await task.value
            if task == loadTask { loadTask = nil }
            if task == pageTask { pageTask = nil }
        }
    }

    // MARK: Navigation

    /// ←/→ move the cursor; with `extend` (⇧) the selection grows or shrinks instead.
    func moveSelection(by offset: Int, extend: Bool = false) {
        guard !items.isEmpty else { return }
        clearTransientState()
        let current = selectedIndex ?? (offset > 0 ? -1 : items.count)
        let next = min(max(current + offset, 0), items.count - 1)
        let id = items[next].id
        if extend {
            if selectedIDs.isEmpty, let selectedID { selectedIDs = [selectedID] }
            if selectedIDs.contains(id), let previous = selectedID, previous != id {
                selectedIDs.removeAll { $0 == previous }  // moving back over a selected card deselects it
            } else if !selectedIDs.contains(id) {
                selectedIDs.append(id)
            }
        } else {
            selectedIDs = [id]
        }
        selectedID = id
        loadMoreIfNeeded()
    }

    /// Click selects one card; ⌘-click (`toggle`) adds or removes it from the selection.
    func select(_ id: UUID, toggle: Bool = false) {
        if selectedID != id { clearTransientState() }
        if toggle {
            if selectedIDs.isEmpty, let selectedID { selectedIDs = [selectedID] }
            if selectedIDs.contains(id), selectedIDs.count > 1 {
                selectedIDs.removeAll { $0 == id }
                selectedID = selectedIDs.last
                return
            }
            if !selectedIDs.contains(id) { selectedIDs.append(id) }
        } else {
            selectedIDs = [id]
        }
        selectedID = id
        loadMoreIfNeeded()
    }

    func cycleFilter(by offset: Int) {
        clearTransientState()
        let all = scopes
        let index = all.firstIndex(of: scope) ?? 0
        scope = all[((index + offset) % all.count + all.count) % all.count]
    }

    /// Esc: cancels editing and pending actions, closes the preview, collapses a multi-selection,
    /// clears the search, then closes the panel.
    func handleEscape() {
        if renamingID != nil {
            cancelRename()
        } else if isCreatingCollection {
            cancelNewCollection()
        } else if !pendingDeleteIDs.isEmpty || notice != nil {
            clearTransientState()
        } else if isPreviewOpen {
            togglePreview()
        } else if isMultiSelection {
            selectedIDs = selectedID.map { [$0] } ?? []
        } else if !search.isEmpty {
            search = ""
        } else {
            onClose?()
        }
    }

    // MARK: Paste

    /// ⏎: pastes the selection. Several items are pasted together (see `AppEnvironment.pasteMultiple`).
    func pasteSelected(mode: PasteMode = .original) {
        let selection = selectedItems
        if selection.count > 1 {
            onPasteMultiple?(selection, mode)
        } else if let item = selection.first ?? selectedItem {
            onPaste?(item, mode)
        }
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

    /// ⌥⏎: queues the selection and pastes the first item now.
    func queueSelected(startNow: Bool) {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        onQueue?(selection, startNow)
        if !startNow {
            notice = selection.count == 1 ? "Added to the paste queue" : "Added \(selection.count) items to the paste queue"
        }
    }

    // MARK: Pins

    /// ⌘P: pins the selection, or unpins it if every selected item is already pinned.
    @discardableResult
    func togglePinSelected() -> Task<Void, Never>? {
        let selection = selectedItems
        guard !selection.isEmpty else { return nil }
        clearTransientState()
        let pin = selection.contains { !$0.isPinned }
        let ids = selection.filter { $0.isPinned != pin }.map(\.id)
        return mutate { repository in
            for id in ids { try await repository.setPinned(pin, id: id) }
        }
    }

    /// ⌥← / ⌥→ in the Pinned tab.
    @discardableResult
    func moveSelectedPin(by offset: Int) -> Task<Void, Never>? {
        guard scope == .filter(.pinned), search.isEmpty, !isMultiSelection, let item = selectedItem, item.isPinned
        else { return nil }
        clearTransientState()
        return mutate { try await $0.movePinned(id: item.id, by: offset) }
    }

    /// Drag and drop in the Pinned tab.
    @discardableResult
    func movePin(_ id: UUID, toIndex index: Int) -> Task<Void, Never>? {
        guard scope == .filter(.pinned), search.isEmpty else { return nil }
        return mutate { try await $0.movePinned(id: id, toIndex: index) }
    }

    // MARK: Delete

    /// ⌘⌫. Ordinary items are deleted immediately; permanent items (pinned or in a collection)
    /// need a second press.
    @discardableResult
    func deleteSelected() -> Task<Void, Never>? {
        let selection = selectedItems
        guard !selection.isEmpty else { return nil }
        let ids = selection.map(\.id)
        if selection.contains(where: \.isPermanent), pendingDeleteIDs != ids {
            pendingDeleteIDs = ids
            notice =
                selection.count == 1
                ? "Press ⌘⌫ again to delete this \(selection[0].isPinned ? "pinned item" : "item from your collections")"
                : "Press ⌘⌫ again to delete \(selection.count) items, including pinned or collected ones"
            return nil
        }
        clearTransientState()
        // Keep the cursor at the same position after deletion.
        let removed = Set(ids)
        if let index = selectedIndex {
            let after = items[index...].first { !removed.contains($0.id) }
            let before = items[..<index].last { !removed.contains($0.id) }
            selectedID = (after ?? before)?.id
            selectedIDs = selectedID.map { [$0] } ?? []
        }
        return mutate { repository in
            for id in ids { try await repository.delete(id: id) }
        }
    }

    // MARK: Titles

    func beginRenameSelected() {
        guard let item = selectedItem else { return }
        clearTransientState()
        isCreatingCollection = false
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

    // MARK: Collections

    /// Adds the selection to a collection, or removes it if every selected item is already in it.
    @discardableResult
    func toggleSelectedMembership(in collectionID: UUID) -> Task<Void, Never>? {
        let selection = selectedItems
        guard !selection.isEmpty else { return nil }
        let add = selection.contains { !$0.collectionIDs.contains(collectionID) }
        let ids = selection.map(\.id)
        let name = collections.first { $0.id == collectionID }?.name ?? "collection"
        notice = add ? "Added to \(name)" : "Removed from \(name)"
        return mutate { try await $0.setMembership(itemIDs: ids, collectionID: collectionID, isMember: add) }
    }

    /// Membership of the selection in a collection: all, some or none of the selected items.
    func membership(of collectionID: UUID) -> (all: Bool, some: Bool) {
        let selection = selectedItems
        let members = selection.filter { $0.collectionIDs.contains(collectionID) }.count
        return (all: !selection.isEmpty && members == selection.count, some: members > 0)
    }

    func beginNewCollection() {
        clearTransientState()
        renamingID = nil
        isCreatingCollection = true
    }

    /// Creates a collection and adds the current selection to it.
    @discardableResult
    func commitNewCollection(_ name: String) -> Task<Void, Never>? {
        guard isCreatingCollection else { return nil }
        isCreatingCollection = false
        requestSearchFocus()
        let ids = selectedItems.map(\.id)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        notice = ids.isEmpty ? "Created \(trimmed)" : "Added to \(trimmed)"
        return mutate { repository in
            let collectionID = try await repository.createCollection(name: trimmed)
            if !ids.isEmpty { try await repository.setMembership(itemIDs: ids, collectionID: collectionID, isMember: true) }
        }
    }

    func cancelNewCollection() {
        isCreatingCollection = false
        requestSearchFocus()
    }

    // MARK: Snippets and preview

    func newSnippet() {
        onNewSnippet?()
    }

    /// ⌘E: edit the text of the selected item (text-based items only).
    func editSelected() {
        guard let item = selectedItem else { return }
        guard item.kind.isTextual else {
            notice = "Only text items can be edited"
            return
        }
        onEdit?(item)
    }

    /// ⇧⌘C: copies the text in the selected image (recognised on this Mac).
    func copyTextOfSelected() {
        guard let item = selectedItem else { return }
        guard item.kind == .image else {
            notice = "Copy Text works on images — press ⏎ to paste this item"
            return
        }
        onCopyImageText?(item)
    }

    /// ⌘T: opens the selected text item in Developer Tools › Inspect.
    func inspectSelected() {
        guard developerToolsEnabled, let item = selectedItem else { return }
        guard item.kind.isTextual else {
            notice = "Only text items can be inspected"
            return
        }
        onInspect?(item)
    }

    /// ⌘D: compares the two selected text items in Developer Tools › Compare.
    func compareSelected() {
        guard developerToolsEnabled else { return }
        let selection = selectedItems
        guard selection.count == 2, selection.allSatisfy(\.kind.isTextual) else {
            notice = "Select two text items to compare (⇧→ or ⌘-click)"
            return
        }
        onCompare?(selection[0], selection[1])
    }

    /// ⌘Y: shows or hides the larger preview of the selected item.
    func togglePreview() {
        isPreviewOpen.toggle()
        onPreviewChange?(isPreviewOpen ? selectedID : nil)
    }

    func closePreview() {
        guard isPreviewOpen else { return }
        isPreviewOpen = false
        onPreviewChange?(nil)
    }

    // MARK: External changes

    /// Called when history changed elsewhere (a new capture). Reloads only if results are shown.
    func historyDidChange(isVisible: Bool) {
        if isVisible { reload() } else { hasLoaded = false }
    }

    private func clearTransientState() {
        pendingDeleteIDs = []
        notice = nil
    }

    private func withoutReload(_ body: () -> Void) {
        suppressReload = true
        body()
        suppressReload = false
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
