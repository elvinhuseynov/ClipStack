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
                TextField("Search clipboard", text: $model.search)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.search)
                    .focused($searchFocused)
                    .accessibilityLabel("Search clipboard history")
            }
            .padding(.horizontal, DesignTokens.Spacing.m)
            .frame(height: 32)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )

            FilterBar(selection: $model.filter)

            Spacer(minLength: 0)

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
                                isSelected: item.id == model.selectedID,
                                quickNumber: model.quickNumber(for: item.id),
                                isRenaming: model.renamingID == item.id,
                                isPendingDelete: model.pendingDeleteID == item.id,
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
                            .onTapGesture { model.select(item.id) }
                            .contextMenu { contextMenu(for: item) }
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
                .onChange(of: model.filter) { _, _ in
                    if let first = model.items.first?.id { scroller.scrollTo(first, anchor: .leading) }
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: ClipboardItemSummary) -> some View {
        Button("Paste") {
            model.select(item.id)
            model.pasteSelected()
        }
        Button("Paste as Plain Text") {
            model.select(item.id)
            model.pasteSelected(mode: .plainText)
        }
        Divider()
        Button(item.isPinned ? "Unpin" : "Pin") {
            model.select(item.id)
            model.togglePinSelected()
        }
        Button("Rename…") {
            model.select(item.id)
            model.beginRenameSelected()
        }
        if item.isPinned && model.filter == .pinned && model.search.isEmpty {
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
        Button("Delete", role: .destructive) {
            model.select(item.id)
            model.deleteSelected()
            if item.isPinned { model.deleteSelected() }  // context menu is already an explicit choice
        }
    }

    private var emptyStateKind: EmptyStateView.Kind {
        if !model.search.trimmingCharacters(in: .whitespaces).isEmpty { return .noResults }
        if model.filter == .pinned { return .noPins }
        return model.totalCount == 0 ? .noHistory : .noResults
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.l) {
            if let notice = model.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .foregroundStyle(DesignTokens.Palette.warning)
            } else {
                ViewThatFits(in: .horizontal) {
                    hints(full: true)
                    hints(full: false)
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

    private func hints(full: Bool) -> some View {
        HStack(spacing: DesignTokens.Spacing.l) {
            ShortcutHint(keys: "⏎", label: "Paste")
            if full { ShortcutHint(keys: "⇧⌘⏎", label: "Plain text") }
            ShortcutHint(keys: "⌘P", label: "Pin")
            ShortcutHint(keys: "⌘1–9", label: "Pinned")
            if full {
                ShortcutHint(keys: "⌘R", label: "Rename")
                ShortcutHint(keys: "⌘⌫", label: "Delete")
            }
            ShortcutHint(keys: "⇥", label: "Filter")
            if full && model.filter == .pinned { ShortcutHint(keys: "⌥←→", label: "Reorder") }
            ShortcutHint(keys: "⎋", label: "Close")
        }
    }

    private var countText: String {
        let total = model.totalCount.formatted()
        if model.filter == .all && model.search.isEmpty { return "\(total) items" }
        return "\(model.matchingCount.formatted()) of \(total)"
    }
}

/// Filter chips: All, Pinned, Text, Code, Links, Images, Files.
struct FilterBar: View {
    @Binding var selection: HistoryFilter

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            ForEach(HistoryFilter.allCases) { filter in
                let selected = filter == selection
                Button {
                    selection = filter
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: filter == .pinned ? "pin.fill" : filter.symbolName)
                            .font(.system(size: 10.5))
                        Text(filter.title)
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .padding(.horizontal, DesignTokens.Spacing.s + 2)
                    .frame(height: 26)
                    .background(
                        Capsule().fill(selected ? DesignTokens.Palette.selection.opacity(0.18) : Color.clear)
                    )
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Drag-and-drop reordering of pinned cards (Pinned tab, no search active).
private struct PinReorderModifier: ViewModifier {
    let model: PanelViewModel
    let item: ClipboardItemSummary
    let index: Int

    func body(content: Content) -> some View {
        if model.filter == .pinned && model.search.isEmpty {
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
        case noHistory, noResults, noPins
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
        }
    }

    private var title: String {
        switch kind {
        case .noHistory: "Your clipboard history is empty"
        case .noResults: "No matches"
        case .noPins: "No pinned items yet"
        }
    }

    private var message: String {
        switch kind {
        case .noHistory: "Copy text, links, images or files and they will appear here."
        case .noResults: "Try a different search or filter."
        case .noPins: "Pin items with ⌘P to keep them here permanently.\nPaste the first nine anytime with ⌘1–⌘9."
        }
    }
}
