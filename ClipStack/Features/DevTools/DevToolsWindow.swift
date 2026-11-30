import AppKit
import SwiftUI

/// The Developer Tools window (Milestone 5): kept out of the clipboard panel so the panel stays simple.
@MainActor
final class DevToolsWindowController: NSWindowController, NSWindowDelegate {
    let model: DevToolsModel

    init(model: DevToolsModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.title = "Developer Tools"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 480)
        window.toolbarStyle = .unified
        window.contentViewController = NSHostingController(rootView: DevToolsView(model: model))
        window.setContentSize(NSSize(width: 980, height: 640))
        window.setFrameAutosaveName("DeveloperTools")
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(tool: DevTool? = nil) {
        if let tool { model.tool = tool }
        if model.tool == .library { model.reloadLibrary() }
        guard let window else { return }
        if !window.isVisible { window.center() }
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
}

struct DevToolsView: View {
    @Bindable var model: DevToolsModel

    var body: some View {
        NavigationSplitView {
            List(DevTool.allCases, selection: Binding(get: { model.tool }, set: { if let tool = $0 { model.tool = tool } })) {
                tool in
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tool.title)
                        Text(tool.subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: tool.symbolName)
                }
                .padding(.vertical, 2)
                .tag(tool)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            Group {
                switch model.tool {
                case .inspect: InspectToolView(model: model)
                case .compare: CompareToolView(model: model)
                case .regex: RegexToolView(model: model)
                case .library: LibraryToolView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.tool) { _, tool in
            if tool == .library { model.reloadLibrary() }
        }
    }
}

// MARK: Shared pieces

/// A bordered editor box with a title row.
private struct EditorBox<Accessory: View>: View {
    let title: String
    @Binding var text: String
    var isEditable = true
    var language: CodeLanguage?
    var highlights: [NSRange] = []
    var selection: CodeTextView.SelectionRequest?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.s) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                accessory()
            }
            CodeTextView(
                text: $text, isEditable: isEditable, language: language, highlights: highlights, selection: selection,
                placeholder: title
            )
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                    .strokeBorder(DesignTokens.Palette.separator)
            )
            .overlay(alignment: .topLeading) {
                if text.isEmpty && isEditable {
                    Text("Paste or type here")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

extension EditorBox where Accessory == EmptyView {
    init(
        title: String, text: Binding<String>, isEditable: Bool = true, language: CodeLanguage? = nil,
        highlights: [NSRange] = [], selection: CodeTextView.SelectionRequest? = nil
    ) {
        self.init(
            title: title, text: text, isEditable: isEditable, language: language, highlights: highlights, selection: selection
        ) { EmptyView() }
    }
}

private struct ToolHeader<Trailing: View>: View {
    let tool: DevTool
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.m) {
            Image(systemName: tool.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(tool.title).font(.system(size: 15, weight: .semibold))
                Text(tool.subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            trailing()
        }
    }
}

/// Reads plain text from the clipboard when the user asks for it (a button), never automatically.
@MainActor
private func clipboardText() -> String? {
    NSPasteboard.general.string(forType: .string)
}

// MARK: Inspect

private struct InspectToolView: View {
    @Bindable var model: DevToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            ToolHeader(tool: .inspect) {
                Button("Paste from Clipboard") {
                    if let text = clipboardText() {
                        model.inspectSource = "From the clipboard"
                        model.inspectInput = text
                        model.inspectOutput = ""
                    }
                }
                Picker("Highlight", selection: $model.inspectLanguage) {
                    Text(automaticTitle).tag(LanguageChoice.automatic)
                    Text("Plain Text").tag(LanguageChoice.plain)
                    Divider()
                    ForEach(CodeLanguage.allCases, id: \.self) { language in
                        Text(language.displayName).tag(LanguageChoice.language(language))
                    }
                }
                .frame(width: 240)
            }

            HStack(spacing: DesignTokens.Spacing.s) {
                Button("Format JSON", action: model.formatJSON)
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Minify", action: model.minifyJSON)
                Picker("Indent", selection: $model.formatStyle.indent) {
                    ForEach(JSONFormatStyle.Indent.allCases.filter { $0 != .minified }) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 110)
                Toggle("Sort keys", isOn: $model.formatStyle.sortKeys)
                Spacer()
                jsonStatusView
            }
            .controlSize(.small)

            HSplitView {
                EditorBox(
                    title: model.inspectSource ?? "Input", text: $model.inspectInput, language: model.effectiveLanguage,
                    highlights: model.errorHighlight, selection: model.errorSelection
                )
                .padding(.trailing, DesignTokens.Spacing.xs)
                .frame(minWidth: 240)
                EditorBox(title: "Output", text: $model.inspectOutput, isEditable: false, language: .json) {
                    Button("Use as Input", action: model.useOutputAsInput)
                        .disabled(model.inspectOutput.isEmpty)
                    Button("Copy") { model.onCopy?(model.inspectOutput, "Output copied") }
                        .disabled(model.inspectOutput.isEmpty)
                    Button("Save as Snippet") { model.onNewSnippet?(.text, model.inspectOutput) }
                        .disabled(model.inspectOutput.isEmpty)
                }
                .controlSize(.small)
                .padding(.leading, DesignTokens.Spacing.xs)
                .frame(minWidth: 240)
            }

            HStack {
                Text(model.inputStatistics.detailedSummary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                if let language = model.effectiveLanguage {
                    Text(language.displayName).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(DesignTokens.Spacing.l)
    }

    private var automaticTitle: String {
        if case .automatic = model.inspectLanguage, let language = model.detectedLanguage {
            return "Automatic (\(language.displayName))"
        }
        return "Automatic"
    }

    @ViewBuilder
    private var jsonStatusView: some View {
        switch model.jsonStatus {
        case .notJSON:
            if !model.inspectInput.isEmpty {
                Label("Not JSON", systemImage: "minus.circle").foregroundStyle(.secondary).font(.system(size: 11.5))
            }
        case .valid(let summary):
            HStack(spacing: DesignTokens.Spacing.xs) {
                Label("Valid JSON", systemImage: "checkmark.circle.fill").foregroundStyle(DesignTokens.Palette.healthy)
                Text(summary.description).foregroundStyle(.secondary)
                if !summary.duplicateKeys.isEmpty {
                    Text("· duplicate keys: \(summary.duplicateKeys.prefix(3).joined(separator: ", "))")
                        .foregroundStyle(DesignTokens.Palette.warning)
                        .help("Allowed by JSON, but most parsers keep only the last value")
                }
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
        case .invalid(let error):
            Button {
                model.selectError()
            } label: {
                Label(error.description, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(DesignTokens.Palette.critical)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .help("Show the error in the input")
        }
    }
}

// MARK: Compare

private struct CompareToolView: View {
    @Bindable var model: DevToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            ToolHeader(tool: .compare) {
                Toggle("Ignore whitespace", isOn: $model.compareOptions.ignoreWhitespace)
                Toggle("Ignore case", isOn: $model.compareOptions.ignoreCase)
                Button {
                    model.swapCompare()
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
            }
            .controlSize(.small)

            VSplitView {
                HSplitView {
                    EditorBox(title: model.compareLeftTitle, text: $model.compareLeft) {
                        PasteButton { model.compareLeft = $0 }
                    }
                    .padding(.trailing, DesignTokens.Spacing.xs)
                    EditorBox(title: model.compareRightTitle, text: $model.compareRight) {
                        PasteButton { model.compareRight = $0 }
                    }
                    .padding(.leading, DesignTokens.Spacing.xs)
                }
                .frame(minHeight: 140)
                .padding(.bottom, DesignTokens.Spacing.s)

                DiffResultView(result: model.compareResult)
                    .frame(minHeight: 160)
                    .padding(.top, DesignTokens.Spacing.s)
            }
        }
        .padding(DesignTokens.Spacing.l)
    }

    private struct PasteButton: View {
        let action: (String) -> Void

        var body: some View {
            Button("Paste") {
                if let text = clipboardText() { action(text) }
            }
            .controlSize(.small)
        }
    }
}

private struct DiffResultView: View {
    let result: TextDiff.Result?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.s) {
                Text("Differences").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if let result {
                    if result.isIdentical {
                        Label("Identical", systemImage: "equal.circle.fill").foregroundStyle(DesignTokens.Palette.healthy)
                    } else {
                        Text("+\(result.insertions)").foregroundStyle(DesignTokens.Palette.healthy)
                        Text("−\(result.deletions)").foregroundStyle(DesignTokens.Palette.critical)
                    }
                    if result.isApproximate {
                        Text("(texts differ too much to align exactly)").foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .font(.system(size: 11.5).monospacedDigit())

            GeometryReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(result?.lines ?? []) { line in
                            DiffLineRow(line: line)
                        }
                    }
                    .padding(.vertical, 4)
                    // At least as large as the visible area, so short results start at the top left
                    // and every row's background spans the full width.
                    .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .topLeading)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                    .strokeBorder(DesignTokens.Palette.separator)
            )
            .overlay {
                if result == nil {
                    Text("Paste two texts above to compare them")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

private struct DiffLineRow: View {
    let line: TextDiff.Line

    var body: some View {
        HStack(spacing: 0) {
            Text(line.oldNumber.map(String.init) ?? "")
                .frame(width: 40, alignment: .trailing)
            Text(line.newNumber.map(String.init) ?? "")
                .frame(width: 40, alignment: .trailing)
            Text(marker)
                .frame(width: 22)
                .foregroundStyle(markerColor)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(.primary)
                .fixedSize()
        }
        .font(.system(size: 11.5, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .textSelection(.enabled)
    }

    private var marker: String {
        switch line.kind {
        case .equal: " "
        case .inserted: "+"
        case .deleted: "−"
        }
    }

    private var markerColor: Color {
        switch line.kind {
        case .equal: .secondary
        case .inserted: DesignTokens.Palette.healthy
        case .deleted: DesignTokens.Palette.critical
        }
    }

    private var background: Color {
        switch line.kind {
        case .equal: .clear
        case .inserted: DesignTokens.Palette.healthy.opacity(0.14)
        case .deleted: DesignTokens.Palette.critical.opacity(0.12)
        }
    }
}

// MARK: Regex

private struct RegexToolView: View {
    @Bindable var model: DevToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            ToolHeader(tool: .regex) {
                Picker("Scope", selection: $model.regexScope) {
                    ForEach(DevToolsModel.RegexScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
            }

            HStack(spacing: DesignTokens.Spacing.s) {
                Text("/").foregroundStyle(.tertiary)
                TextField("Pattern, e.g. \\b[A-Z]{2,}-\\d+\\b", text: $model.regexPattern)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .onSubmit { if model.regexScope == .history { model.searchHistory() } }
                Text("/").foregroundStyle(.tertiary)
                Toggle("Ignore case", isOn: optionBinding(.ignoreCase))
                Toggle("^ $ per line", isOn: optionBinding(.anchorsMatchLines))
                Toggle(". matches newline", isOn: optionBinding(.dotMatchesLineBreaks))
            }
            .controlSize(.small)

            if let error = model.regexError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DesignTokens.Palette.critical)
            }

            switch model.regexScope {
            case .text: testView
            case .history: historyView
            }
        }
        .padding(DesignTokens.Spacing.l)
    }

    private func optionBinding(_ option: RegexOptions) -> Binding<Bool> {
        Binding(
            get: { model.regexOptions.contains(option) },
            set: { enabled in
                if enabled { model.regexOptions.insert(option) } else { model.regexOptions.remove(option) }
            })
    }

    private var testView: some View {
        HSplitView {
            EditorBox(title: "Test text", text: $model.regexText, highlights: model.regexMatches.map(\.range)) {
                Button("Paste") { if let text = clipboardText() { model.regexText = text } }
                    .controlSize(.small)
            }
            .padding(.trailing, DesignTokens.Spacing.xs)
            .frame(minWidth: 280)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
                Text(matchCountTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                List(Array(model.regexMatches.prefix(300).enumerated()), id: \.offset) { index, match in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("\(index + 1)").foregroundStyle(.tertiary).frame(width: 26, alignment: .trailing)
                            Text(match.text(in: model.regexText)).lineLimit(2)
                        }
                        ForEach(Array(match.groups.enumerated()), id: \.offset) { groupIndex, _ in
                            Text("  $\(groupIndex + 1) = \(match.groupText(groupIndex, in: model.regexText) ?? "—")")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                }
                .listStyle(.bordered)

                TextField("Replace with (use $1 for groups)", text: $model.regexReplacement)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                if let preview = model.replacementPreview {
                    HStack {
                        Text("Replacement ready").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy Result") { model.onCopy?(preview, "Result copied") }
                            .controlSize(.small)
                    }
                }
            }
            .padding(.leading, DesignTokens.Spacing.xs)
            .frame(minWidth: 240, idealWidth: 300)
        }
    }

    private var matchCountTitle: String {
        let count = model.regexMatches.count
        if model.regexPattern.isEmpty { return "Matches" }
        return count == 1 ? "1 match" : "\(count >= 1_000 ? "1,000+" : count.formatted()) matches"
    }

    private var historyView: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
            HStack {
                Button(model.isSearchingHistory ? "Searching…" : "Search Clipboard History") { model.searchHistory() }
                    .disabled(model.compiledPattern == nil || model.isSearchingHistory)
                    .keyboardShortcut(.defaultAction)
                if model.isSearchingHistory {
                    ProgressView().controlSize(.small)
                    Button("Stop", action: model.cancelHistorySearch)
                }
                Spacer()
                if let result = model.historyResult {
                    Text(
                        "\(result.hits.count.formatted()) of \(result.scannedCount.formatted()) text items match"
                            + (result.isTruncated ? " (first \(result.hits.count) shown)" : "")
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)

            List(model.historyResult?.hits ?? []) { hit in
                HStack(alignment: .top, spacing: DesignTokens.Spacing.s) {
                    Image(systemName: hit.item.kind.symbolName).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(highlighted(hit.excerpt))
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                        Text(
                            "\(hit.item.sourceAppName ?? (hit.item.isSnippet ? "Snippet" : "Unknown app")) · \(hit.item.lastCopiedAt.formatted(date: .abbreviated, time: .shortened)) · \(hit.matchCount == 1 ? "1 match" : "\(hit.matchCount) matches")"
                        )
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Inspect") { Task { await model.inspect(hit.item) } }
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.bordered)
            .overlay {
                if model.historyResult?.hits.isEmpty == true {
                    Text("No items match").foregroundStyle(.tertiary)
                } else if model.historyResult == nil && !model.isSearchingHistory {
                    Text("Searches the full text of every text item, newest first. Nothing leaves this Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func highlighted(_ excerpt: RegexExcerpt) -> AttributedString {
        let string = NSMutableAttributedString(string: excerpt.text)
        if NSMaxRange(excerpt.highlight) <= string.length {
            string.addAttribute(
                .backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.55), range: excerpt.highlight)
        }
        return (try? AttributedString(string, including: \.appKit)) ?? AttributedString(excerpt.text)
    }
}

// MARK: Library

private struct LibraryToolView: View {
    @Bindable var model: DevToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            ToolHeader(tool: .library) {
                Menu {
                    ForEach(SnippetCategory.allCases) { category in
                        Button {
                            model.onNewSnippet?(category, nil)
                        } label: {
                            Label("New \(category.displayName)…", systemImage: category.symbolName)
                        }
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }
                .fixedSize()
            }

            HStack(spacing: DesignTokens.Spacing.s) {
                Picker("Category", selection: $model.libraryCategory) {
                    Text("All").tag(SnippetCategory?.none)
                    ForEach(SnippetCategory.allCases) { Text($0.pluralName).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 420)
                TextField("Search snippets", text: $model.librarySearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
            }

            HSplitView {
                List(model.libraryItems, selection: $model.librarySelection) { item in
                    HStack(spacing: DesignTokens.Spacing.s) {
                        Image(systemName: (item.snippetCategory ?? .text).symbolName)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.menuTitle.isEmpty ? "Untitled" : item.menuTitle).lineLimit(1)
                            if item.hasCustomTitle {
                                Text(item.previewText.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .tag(item.id)
                }
                .listStyle(.bordered)
                .frame(minWidth: 220, idealWidth: 260)
                .overlay {
                    if model.libraryItems.isEmpty {
                        VStack(spacing: DesignTokens.Spacing.s) {
                            Image(systemName: "books.vertical").font(.system(size: 26)).foregroundStyle(.tertiary)
                            Text(emptyText).multilineTextAlignment(.center).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12))
                        .padding()
                    }
                }

                detail
                    .padding(.leading, DesignTokens.Spacing.s)
                    .frame(minWidth: 320)
            }
        }
        .padding(DesignTokens.Spacing.l)
    }

    private var emptyText: String {
        if !model.librarySearch.isEmpty { return "No snippets match" }
        let name = model.libraryCategory?.pluralName.lowercased() ?? "snippets"
        return "No \(name) yet.\nSave commands, SQL and prompts you use often with New."
    }

    @ViewBuilder
    private var detail: some View {
        if let item = model.selectedLibraryItem {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
                HStack {
                    Label((item.snippetCategory ?? .text).displayName, systemImage: (item.snippetCategory ?? .text).symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit…") { model.onEdit?(item) }
                    Button("Copy") { model.copyLibrarySelection() }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .buttonStyle(.borderedProminent)
                }
                .controlSize(.small)

                let template = model.libraryTemplate
                EditorBox(
                    title: item.menuTitle,
                    text: .constant(template.hasPlaceholders ? model.filledLibraryText : model.libraryText),
                    isEditable: false,
                    language: item.detectedLanguage.flatMap(CodeLanguage.init(rawValue:)))

                if template.hasPlaceholders {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                        Text("Fill in placeholders").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(template.placeholders, id: \.self) { name in
                            HStack {
                                Text(name).frame(width: 110, alignment: .trailing).lineLimit(1)
                                TextField(
                                    "{{\(name)}}",
                                    text: Binding(
                                        get: { model.placeholderValues[name] ?? "" },
                                        set: { model.placeholderValues[name] = $0 })
                                )
                                .textFieldStyle(.roundedBorder)
                            }
                            .font(.system(size: 12))
                        }
                    }
                }

                Text(TextStatistics(model.libraryText).summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Select a snippet").foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
