import AppKit
import Observation
import SwiftUI

/// What the snippet editor saves.
struct SnippetDraft: Sendable, Equatable {
    var title: String = ""
    var text: String = ""
    var collectionID: UUID?
    /// The item being edited; `nil` for a new snippet.
    var editingID: UUID?
    /// Editing an item with rich formatting saves it as plain text; the editor says so.
    var hadRichText = false
    /// Commands, SQL and prompts are listed in Developer Tools › Library.
    var category: SnippetCategory = .text
    /// The category can be chosen for new snippets and existing snippets, not for copied items.
    var allowsCategory = true
}

/// A small editor window for writing a new snippet or editing an item's text.
/// Snippets are pinned (permanent) and can be pasted from the panel like any item.
@MainActor
final class SnippetEditorController: NSWindowController, NSWindowDelegate {
    private var onSave: ((SnippetDraft) async -> Bool)?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 320)
        window.setFrameAutosaveName("SnippetEditor")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func open(
        _ draft: SnippetDraft, collections: [CollectionSummary], onSave: @escaping (SnippetDraft) async -> Bool
    ) {
        guard let window else { return }
        self.onSave = onSave
        window.title =
            draft.editingID == nil ? "New \(draft.category == .text ? "Snippet" : draft.category.displayName)" : "Edit Item"
        window.contentViewController = NSHostingController(
            rootView: SnippetEditorView(
                draft: draft, collections: collections,
                onCancel: { [weak self] in self?.close() },
                onSave: { [weak self] draft in
                    guard let self, let onSave = self.onSave else { return }
                    if await onSave(draft) { self.close() }
                }))
        if !window.isVisible {
            window.setContentSize(NSSize(width: 520, height: 420))
            window.center()
        }
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SnippetEditorView: View {
    @State var draft: SnippetDraft
    let collections: [CollectionSummary]
    let onCancel: () -> Void
    let onSave: (SnippetDraft) async -> Void
    @State private var isSaving = false
    @FocusState private var focus: Field?

    private enum Field { case title }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            TextField("Title (optional)", text: $draft.title)
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .title)

            CodeTextView(text: $draft.text, language: draft.category.language, fontSize: 13, placeholder: "Snippet text")
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                        .strokeBorder(DesignTokens.Palette.separator)
                )
                .overlay(alignment: .topLeading) {
                    if draft.category == .prompt && draft.text.isEmpty {
                        Text("Use {{placeholders}} for parts you fill in each time")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                if draft.allowsCategory {
                    Picker("Type", selection: $draft.category) {
                        ForEach(SnippetCategory.allCases) { category in
                            Label(category.displayName, systemImage: category.symbolName).tag(category)
                        }
                    }
                    .fixedSize()
                }
                Picker("Collection", selection: $draft.collectionID) {
                    Text("None").tag(UUID?.none)
                    ForEach(collections) { Text($0.name).tag(Optional($0.id)) }
                }
                .frame(maxWidth: 200)
                .disabled(collections.isEmpty)
                Spacer()
                Text(TextStatistics(draft.text).summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
            }

            if draft.hadRichText {
                Label("Saving stores this item as plain text; its formatting will be removed.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(draft.editingID == nil ? "Snippets are pinned, so they never expire." : "")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.editingID == nil ? "Save Snippet" : "Save") {
                    isSaving = true
                    Task {
                        await onSave(draft)
                        isSaving = false
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
        }
        .padding(DesignTokens.Spacing.l)
        .frame(minWidth: 420, minHeight: 320)
        .onAppear { focus = .title }
    }
}
