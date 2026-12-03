import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The content of the floating clipboard panel.
struct ClipboardPanelView: View {
    @Bindable var model: PanelViewModel
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let cardSize = PanelLayout.cardSize(panelHeight: proxy.size.height)
            VStack(spacing: DesignTokens.Spacing.m) {
                header
                content(cardSize: cardSize)
                    .frame(height: cardSize.height)
                    .overlay(alignment: .top) {
                        if model.isCreatingCollection {
                            NewCollectionField(
                                itemCount: model.selectedItems.count,
                                onCommit: { model.commitNewCollection($0) })
                        }
                    }
                footer
            }
            .padding(.horizontal, DesignTokens.Spacing.l + 2)
            .padding(.vertical, DesignTokens.Spacing.l)
        }
        .onChange(of: model.searchFocusRequest, initial: true) { searchFocused = true }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.m) {
            HStack(spacing: DesignTokens.Spacing.s) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search  (app: type: is:pinned)", text: $model.search)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.search)
                    .focused($searchFocused)
                    .accessibilityLabel("Search clipboard history")
                    .help(
                        "Words must all match. Filters: app:, type:, is:pinned, after:, before: (e.g. after:7d), \"exact phrase\""
                    )
            }
            .padding(.horizontal, DesignTokens.Spacing.m)
            .frame(height: 32)
            .frame(minWidth: 240, maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )

            ScopeBar(model: model)

            Button {
                model.newSnippet()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("New Snippet (⌘N)")
            .accessibilityLabel("New snippet")

            Button {
                model.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings (⌘,)")
            .accessibilityLabel("Settings")
        }
    }

    // MARK: Cards

    @ViewBuilder
    private func content(cardSize: CGSize) -> some View {
        if model.hasLoaded && model.items.isEmpty {
            EmptyStateView(kind: emptyStateKind)
        } else {
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: DesignTokens.Spacing.m) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            ClipboardCardView(
                                item: item,
                                isSelected: model.isSelected(item.id),
                                isCursor: item.id == model.selectedID,
                                selectionNumber: model.selectionNumber(for: item.id),
                                quickNumber: model.quickNumber(for: item.id),
                                isRenaming: model.renamingID == item.id,
                                isPendingDelete: model.pendingDeleteIDs.contains(item.id),
                                now: model.now,
                                thumbnails: model.thumbnails,
                                onCommitRename: { model.commitRename($0) }
                            )
                            .frame(width: cardSize.width, height: cardSize.height)
                            .id(item.id)
                            .onTapGesture(count: 2) {
                                model.select(item.id)
                                model.pasteSelected()
                            }
                            .onTapGesture {
                                // ⌘-click or ⇧-click adds to (or removes from) the selection.
                                let modifiers = NSEvent.modifierFlags
                                model.select(item.id, toggle: modifiers.contains(.command) || modifiers.contains(.shift))
                            }
                            .contextMenu { contextMenu(for: item) }
                            .modifier(CardAccessibilityActions(model: model, item: item))
                            .modifier(PinReorderModifier(model: model, item: item, index: index))
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 3)
                }
                .onChange(of: model.selectedID) { _, id in
                    guard let id else { return }
                    withAnimation(DesignTokens.Motion.animation(DesignTokens.Motion.quick, reduceMotion: reduceMotion)) {
                        scroller.scrollTo(id, anchor: nil)
                    }
                }
                .onChange(of: model.scope) { _, _ in
                    if let first = model.items.first?.id { scroller.scrollTo(first, anchor: .leading) }
                }
            }
        }
    }

    /// Actions apply to the whole selection when the clicked card is part of it.
    private func target(_ item: ClipboardItemSummary) {
        if !model.isSelected(item.id) { model.select(item.id) }
    }

    @ViewBuilder
    private func contextMenu(for item: ClipboardItemSummary) -> some View {
        let count = model.isSelected(item.id) ? max(model.selectedItems.count, 1) : 1
        let suffix = count > 1 ? " \(count) Items" : ""
        Button("Paste\(suffix)") {
            target(item)
            model.pasteSelected()
        }
        Button("Paste as Plain Text") {
            target(item)
            model.pasteSelected(mode: .plainText)
        }
        if item.kind == .image && count == 1 {
            Button("Copy Text") {
                model.select(item.id)
                model.copyTextOfSelected()
            }
        }
        Button("Add to Paste Queue") {
            target(item)
            model.queueSelected(startNow: false)
        }
        Divider()
        Button(item.isPinned ? "Unpin" : "Pin") {
            target(item)
            model.togglePinSelected()
        }
        Menu("Collections") {
            ForEach(model.collections) { collection in
                Button {
                    target(item)
                    model.toggleSelectedMembership(in: collection.id)
                } label: {
                    if item.collectionIDs.contains(collection.id) {
                        Label(collection.name, systemImage: "checkmark")
                    } else {
                        Text(collection.name)
                    }
                }
            }
            if !model.collections.isEmpty { Divider() }
            Button("New Collection…") {
                target(item)
                model.beginNewCollection()
            }
        }
        Button("Rename…") {
            model.select(item.id)
            model.beginRenameSelected()
        }
        if item.kind.isTextual {
            Button("Edit…") {
                model.select(item.id)
                model.editSelected()
            }
        }
        Button("Preview") {
            model.select(item.id)
            if !model.isPreviewOpen { model.togglePreview() }
        }
        if model.developerToolsEnabled && item.kind.isTextual {
            if count == 2 && model.selectedItems.allSatisfy(\.kind.isTextual) {
                Button("Compare") {
                    target(item)
                    model.compareSelected()
                }
            } else {
                Button("Open in Developer Tools") {
                    model.select(item.id)
                    model.inspectSelected()
                }
            }
        }
        if item.isPinned && model.scope == .filter(.pinned) && model.search.isEmpty {
            Divider()
            Button("Move Left") {
                model.select(item.id)
                model.moveSelectedPin(by: -1)
            }
            Button("Move Right") {
                model.select(item.id)
                model.moveSelectedPin(by: 1)
            }
        }
        Divider()
        Button("Delete\(suffix)", role: .destructive) {
            target(item)
            model.deleteSelected()
            if model.selectedItems.contains(where: \.isPermanent) { model.deleteSelected() }  // explicit choice
        }
    }

    private var emptyStateKind: EmptyStateView.Kind {
        if !model.search.trimmingCharacters(in: .whitespaces).isEmpty { return .noResults }
        if model.currentCollection != nil { return .emptyCollection }
        if model.filter == .pinned { return .noPins }
        return model.totalCount == 0 ? .noHistory : .noResults
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.l) {
            if let notice = model.notice {
                Label(notice, systemImage: "info.circle")
                    .foregroundStyle(
                        model.pendingDeleteIDs.isEmpty ? DesignTokens.Palette.selection : DesignTokens.Palette.warning)
            } else if model.isMultiSelection {
                multiSelectionHints
            } else {
                ViewThatFits(in: .horizontal) {
                    hints(level: 3)
                    hints(level: 2)
                    hints(level: 1)
                }
            }
            Spacer(minLength: DesignTokens.Spacing.m)
            Text(countText)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(DesignTokens.Typography.cardMeta)
        .foregroundStyle(.secondary)
        .frame(height: 18)
    }

    private func hints(level: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.l) {
            ShortcutHint(keys: "⏎", label: "Paste")
            if model.selectedItem?.kind == .image {
                ShortcutHint(keys: "⇧⌘C", label: "Copy text")
            } else if level >= 3 {
                ShortcutHint(keys: "⇧⌘⏎", label: "Plain text")
            }
            ShortcutHint(keys: "⌘P", label: "Pin")
            ShortcutHint(keys: "⌘1–9", label: "Pinned")
            if level >= 2 {
                ShortcutHint(keys: "⌘L", label: "Collect")
                ShortcutHint(keys: "⌘Y", label: "Preview")
            }
            if level >= 3 {
                ShortcutHint(keys: "⇧←→", label: "Select")
                ShortcutHint(keys: "⌘R", label: "Rename")
            }
            ShortcutHint(keys: "⇥", label: "Filter")
            if level >= 3 && model.scope == .filter(.pinned) { ShortcutHint(keys: "⌥←→", label: "Reorder") }
            ShortcutHint(keys: "⎋", label: "Close")
        }
    }

    private var multiSelectionHints: some View {
        HStack(spacing: DesignTokens.Spacing.l) {
            Text("\(model.selectedItems.count) selected").foregroundStyle(.primary)
            ShortcutHint(keys: "⏎", label: "Paste together")
            ShortcutHint(keys: "⌥⏎", label: "Paste one by one")
            ShortcutHint(keys: "⌘L", label: "Collect")
            ShortcutHint(keys: "⌘P", label: "Pin")
            ShortcutHint(keys: "⌘⌫", label: "Delete")
            ShortcutHint(keys: "⎋", label: "Deselect")
        }
    }

    private var countText: String {
        let total = model.totalCount.formatted()
        if model.scope == .filter(.all) && model.search.isEmpty { return "\(total) items" }
        return "\(model.matchingCount.formatted()) of \(total)"
    }
}

/// Scope chips: the built-in filters, then one chip per collection. Scrolls when there are many.
struct ScopeBar: View {
    let model: PanelViewModel

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    ForEach(HistoryFilter.allCases) { filter in
                        ScopeChip(
                            title: filter.title, symbol: filter == .pinned ? "pin.fill" : filter.symbolName,
                            isSelected: model.scope == .filter(filter)
                        ) { model.scope = .filter(filter) }
                        .id(PanelScope.filter(filter))
                    }
                    if !model.collections.isEmpty {
                        Divider().frame(height: 16).padding(.horizontal, DesignTokens.Spacing.xs)
                        ForEach(model.collections) { collection in
                            ScopeChip(
                                title: collection.name, symbol: "folder",
                                isSelected: model.scope == .collection(collection.id)
                            ) { model.scope = .collection(collection.id) }
                            .id(PanelScope.collection(collection.id))
                        }
                    }
                }
            }
            .onChange(of: model.scope) { _, scope in
                withAnimation(.easeOut(duration: 0.12)) { scroller.scrollTo(scope, anchor: .center) }
            }
        }
    }
}

private struct ScopeChip: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5))
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            .padding(.horizontal, DesignTokens.Spacing.s + 2)
            .frame(height: 26)
            .background(Capsule().fill(isSelected ? DesignTokens.Palette.selection.opacity(0.18) : Color.clear))
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// VoiceOver actions on a card (VO-Space pastes; the rotor's Actions list offers the rest), so screen-reader
/// users don't depend on the context menu or on knowing the keyboard shortcuts.
private struct CardAccessibilityActions: ViewModifier {
    let model: PanelViewModel
    let item: ClipboardItemSummary

    func body(content: Content) -> some View {
        content
            .accessibilityHint("Paste into the app you were using")
            .accessibilityAction {
                model.select(item.id)
                model.pasteSelected()
            }
            .accessibilityAction(named: "Paste as plain text") {
                model.select(item.id)
                model.pasteSelected(mode: .plainText)
            }
            .accessibilityAction(named: item.isPinned ? "Unpin" : "Pin") {
                model.select(item.id)
                model.togglePinSelected()
            }
            .accessibilityAction(named: "Preview") {
                model.select(item.id)
                if !model.isPreviewOpen { model.togglePreview() }
            }
            .accessibilityAction(named: "Delete") {
                model.select(item.id)
                model.deleteSelected()
            }
    }
}

/// Inline field for naming a new collection (⌘L › New Collection…). ⏎ creates, ⎋ cancels.
private struct NewCollectionField: View {
    let itemCount: Int
    let onCommit: (String) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s) {
            Image(systemName: "folder.badge.plus")
                .foregroundStyle(.secondary)
            TextField(
                itemCount > 0 ? "New collection for \(itemCount == 1 ? "this item" : "\(itemCount) items")" : "New collection",
                text: $name
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focused)
            .onSubmit { onCommit(name) }
            KeyCap("⏎")
            KeyCap("⎋")
        }
        .padding(.horizontal, DesignTokens.Spacing.m)
        .frame(width: 380, height: 36)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                .strokeBorder(DesignTokens.Palette.selection, lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .padding(.top, DesignTokens.Spacing.l)
        .onAppear { focused = true }
    }
}

/// Drag-and-drop reordering of pinned cards (Pinned tab, no search active).
private struct PinReorderModifier: ViewModifier {
    let model: PanelViewModel
    let item: ClipboardItemSummary
    let index: Int

    func body(content: Content) -> some View {
        if model.scope == .filter(.pinned) && model.search.isEmpty {
            content
                .onDrag { NSItemProvider(object: item.id.uuidString as NSString) }
                .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
                    guard let provider = providers.first else { return false }
                    let target = index
                    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                        guard let string = object as? String, let id = UUID(uuidString: string) else { return }
                        Task { @MainActor in model.movePin(id, toIndex: target) }
                    }
                    return true
                }
        } else {
            content
        }
    }
}

struct EmptyStateView: View {
    enum Kind {
        case noHistory, noResults, noPins, emptyCollection
    }

    let kind: Kind

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.s) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch kind {
        case .noHistory: "list.clipboard"
        case .noResults: "magnifyingglass"
        case .noPins: "pin"
        case .emptyCollection: "folder"
        }
    }

    private var title: String {
        switch kind {
        case .noHistory: "Your clipboard history is empty"
        case .noResults: "No matches"
        case .noPins: "No pinned items yet"
        case .emptyCollection: "This collection is empty"
        }
    }

    private var message: String {
        switch kind {
        case .noHistory: "Copy text, links, images or files and they will appear here."
        case .noResults: "Try a different search or filter. Search understands app:, type:, is:pinned, after: and before:."
        case .noPins: "Pin items with ⌘P to keep them here permanently.\nPaste the first nine anytime with ⌘1–⌘9."
        case .emptyCollection: "Add items with ⌘L or the card's context menu.\nItems in collections are kept permanently."
        }
    }
}
