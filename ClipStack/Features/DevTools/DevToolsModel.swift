import Foundation
import Observation

/// The tools in the Developer Tools window.
enum DevTool: String, CaseIterable, Identifiable, Sendable {
    case inspect, compare, regex, library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inspect: "Inspect & Format"
        case .compare: "Compare"
        case .regex: "Regex"
        case .library: "Library"
        }
    }

    var subtitle: String {
        switch self {
        case .inspect: "JSON, highlighting, counts"
        case .compare: "Differences between two texts"
        case .regex: "Test patterns, search history"
        case .library: "Commands, SQL, prompts"
        }
    }

    var symbolName: String {
        switch self {
        case .inspect: "curlybraces"
        case .compare: "arrow.left.arrow.right"
        case .regex: "text.magnifyingglass"
        case .library: "books.vertical"
        }
    }
}

/// Highlighting choice in the Inspect tool.
enum LanguageChoice: Hashable, Sendable {
    case automatic
    case plain
    case language(CodeLanguage)
}

/// State of the Developer Tools window. Heavy work (parsing, diffing, matching) runs off the main thread.
@MainActor
@Observable
final class DevToolsModel {
    enum JSONStatus: Equatable {
        case notJSON
        case valid(JSONSummary)
        case invalid(JSONSyntaxError)
    }

    enum RegexScope: String, CaseIterable, Identifiable {
        case text, history
        var id: String { rawValue }
        var title: String { self == .text ? "Test Text" : "Search History" }
    }

    var tool: DevTool = .inspect

    // MARK: Inspect

    var inspectInput = "" {
        didSet { if inspectInput != oldValue { scheduleInspection() } }
    }
    var inspectOutput = ""
    var inspectLanguage: LanguageChoice = .automatic {
        didSet { scheduleInspection() }
    }
    var formatStyle = JSONFormatStyle()
    /// Where the input came from ("Copied from Safari"), shown above the editor.
    var inspectSource: String?
    private(set) var jsonStatus: JSONStatus = .notJSON
    private(set) var detectedLanguage: CodeLanguage?
    private(set) var inputStatistics = TextStatistics("")
    /// Selects the JSON error position in the input.
    private(set) var errorSelection: CodeTextView.SelectionRequest?

    var effectiveLanguage: CodeLanguage? {
        switch inspectLanguage {
        case .automatic: detectedLanguage
        case .plain: nil
        case .language(let language): language
        }
    }

    // MARK: Compare

    var compareLeft = "" {
        didSet { if compareLeft != oldValue { scheduleCompare() } }
    }
    var compareRight = "" {
        didSet { if compareRight != oldValue { scheduleCompare() } }
    }
    var compareOptions = TextDiff.Options() {
        didSet { scheduleCompare() }
    }
    var compareLeftTitle = "Original"
    var compareRightTitle = "Changed"
    private(set) var compareResult: TextDiff.Result?

    // MARK: Regex

    var regexPattern = "" {
        didSet { if regexPattern != oldValue { scheduleRegex() } }
    }
    var regexOptions: RegexOptions = [] {
        didSet { scheduleRegex() }
    }
    var regexScope: RegexScope = .text
    var regexText = "" {
        didSet { if regexText != oldValue { scheduleRegex() } }
    }
    var regexReplacement = ""
    private(set) var regexMatches: [RegexMatch] = []
    private(set) var regexError: String?
    private(set) var historyResult: RegexSearchResult?
    private(set) var isSearchingHistory = false

    // MARK: Library

    var libraryCategory: SnippetCategory? {
        didSet { reloadLibrary() }
    }
    var librarySearch = "" {
        didSet { if librarySearch != oldValue { reloadLibrary() } }
    }
    private(set) var libraryItems: [ClipboardItemSummary] = []
    var librarySelection: UUID? {
        didSet { if librarySelection != oldValue { loadLibrarySelection() } }
    }
    private(set) var libraryText = ""
    var placeholderValues: [String: String] = [:]

    var selectedLibraryItem: ClipboardItemSummary? {
        libraryItems.first { $0.id == librarySelection }
    }

    var libraryTemplate: PromptTemplate { PromptTemplate(libraryText) }

    // MARK: Collaborators

    @ObservationIgnored let repository: ClipboardRepository
    /// Copies text to the clipboard (not recorded in history) and confirms with `message`.
    @ObservationIgnored var onCopy: ((String, String) -> Void)?
    @ObservationIgnored var onEdit: ((ClipboardItemSummary) -> Void)?
    /// Opens the snippet editor for a new snippet of a category, optionally with text.
    @ObservationIgnored var onNewSnippet: ((SnippetCategory, String?) -> Void)?
    @ObservationIgnored private var inspectTask: Task<Void, Never>?
    @ObservationIgnored private var compareTask: Task<Void, Never>?
    @ObservationIgnored private var regexTask: Task<Void, Never>?
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var libraryTask: Task<Void, Never>?
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var selectionCounter = 0

    init(repository: ClipboardRepository) {
        self.repository = repository
    }

    // MARK: Loading items

    /// Puts a history item's text into the Inspect tool.
    func inspect(_ item: ClipboardItemSummary) async {
        tool = .inspect
        guard let text = try? await repository.fullText(id: item.id) else { return }
        inspectSource = Self.describe(item)
        inspectOutput = ""
        inspectInput = text
    }

    /// Puts two items into the Compare tool (older on the left).
    func compare(_ first: ClipboardItemSummary, _ second: ClipboardItemSummary) async {
        tool = .compare
        let (old, new) = first.lastCopiedAt <= second.lastCopiedAt ? (first, second) : (second, first)
        let oldText = (try? await repository.fullText(id: old.id)) ?? nil
        let newText = (try? await repository.fullText(id: new.id)) ?? nil
        compareLeftTitle = Self.describe(old)
        compareRightTitle = Self.describe(new)
        compareLeft = oldText ?? ""
        compareRight = newText ?? ""
    }

    private static func describe(_ item: ClipboardItemSummary) -> String {
        if let title = item.customTitle, !title.isEmpty { return title }
        let source = item.isSnippet ? "Snippet" : (item.sourceAppName ?? "Clipboard")
        return "\(source) · \(item.lastCopiedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Inspect

    func formatJSON() {
        transformJSON(
            style: formatStyle.indent == .minified
                ? JSONFormatStyle(indent: .twoSpaces, sortKeys: formatStyle.sortKeys) : formatStyle)
    }

    func minifyJSON() {
        transformJSON(style: JSONFormatStyle(indent: .minified, sortKeys: formatStyle.sortKeys))
    }

    private func transformJSON(style: JSONFormatStyle) {
        do throws(JSONSyntaxError) {
            inspectOutput = try JSONTool.format(inspectInput, style: style)
            jsonStatus = .valid(JSONTool.summary(of: try JSONTool.parse(inspectInput)))
        } catch {
            jsonStatus = .invalid(error)
            inspectOutput = ""
            selectError()
        }
    }

    func selectError() {
        guard case .invalid(let error) = jsonStatus else { return }
        selectionCounter += 1
        errorSelection = CodeTextView.SelectionRequest(
            id: selectionCounter, range: NSRange(location: error.utf16Offset, length: 1))
    }

    func useOutputAsInput() {
        guard !inspectOutput.isEmpty else { return }
        inspectInput = inspectOutput
        inspectOutput = ""
    }

    var errorHighlight: [NSRange] {
        guard case .invalid(let error) = jsonStatus else { return [] }
        let length = (inspectInput as NSString).length
        guard error.utf16Offset < length else { return [] }
        return [NSRange(location: error.utf16Offset, length: 1)]
    }

    private func scheduleInspection() {
        inspectTask?.cancel()
        let text = inspectInput
        inputStatistics = TextStatistics(text)
        let delay: Duration = text.utf16.count > 100_000 ? .milliseconds(250) : .milliseconds(60)
        inspectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (JSONStatus, CodeLanguage?) in
                guard JSONTool.looksLikeJSON(text) else { return (.notJSON, CodeDetector.detect(text)) }
                do throws(JSONSyntaxError) {
                    return (.valid(JSONTool.summary(of: try JSONTool.parse(text))), .json)
                } catch {
                    return (.invalid(error), .json)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            jsonStatus = result.0
            detectedLanguage = result.1
        }
    }

    // MARK: Compare

    func swapCompare() {
        (compareLeft, compareRight) = (compareRight, compareLeft)
        (compareLeftTitle, compareRightTitle) = (compareRightTitle, compareLeftTitle)
    }

    private func scheduleCompare() {
        compareTask?.cancel()
        let (left, right, options) = (compareLeft, compareRight, compareOptions)
        guard !left.isEmpty || !right.isEmpty else {
            compareResult = nil
            return
        }
        compareTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { TextDiff.compare(left, right, options: options) }.value
            guard let self, !Task.isCancelled else { return }
            compareResult = result
        }
    }

    // MARK: Regex

    var compiledPattern: RegexPattern? {
        try? RegexPattern(regexPattern, options: regexOptions)
    }

    private func scheduleRegex() {
        regexTask?.cancel()
        historyResult = nil
        let (pattern, options, text) = (regexPattern, regexOptions, regexText)
        guard !pattern.isEmpty else {
            regexError = nil
            regexMatches = []
            return
        }
        let compiled: RegexPattern
        do {
            compiled = try RegexPattern(pattern, options: options)
            regexError = nil
        } catch {
            regexError = error.message
            regexMatches = []
            return
        }
        regexTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let matches = await Task.detached(priority: .userInitiated) { compiled.matches(in: text, limit: 1_000) }.value
            guard let self, !Task.isCancelled else { return }
            regexMatches = matches
        }
    }

    func searchHistory() {
        historyTask?.cancel()
        guard let pattern = compiledPattern else { return }
        isSearchingHistory = true
        historyTask = Task { [weak self, repository] in
            let result = try? await repository.regexSearch(pattern)
            guard let self, !Task.isCancelled else { return }
            historyResult = result
            isSearchingHistory = false
        }
    }

    func cancelHistorySearch() {
        historyTask?.cancel()
        isSearchingHistory = false
    }

    var replacementPreview: String? {
        guard !regexReplacement.isEmpty, let pattern = compiledPattern else { return nil }
        return pattern.replacing(in: regexText, with: regexReplacement)
    }

    // MARK: Library

    func reloadLibrary() {
        libraryTask?.cancel()
        var search = "is:snippet"
        if let libraryCategory { search = "is:\(libraryCategory.rawValue)" }
        let query = HistoryQuery(search: search + " " + librarySearch)
        libraryTask = Task { [weak self, repository] in
            let items = (try? await repository.items(matching: query, limit: 500)) ?? []
            guard let self, !Task.isCancelled else { return }
            libraryItems = items
            if let selection = librarySelection, items.contains(where: { $0.id == selection }) {
                loadLibrarySelection()
            } else {
                librarySelection = items.first?.id
            }
        }
    }

    private func loadLibrarySelection() {
        guard let id = librarySelection else {
            libraryText = ""
            return
        }
        selectionTask?.cancel()
        selectionTask = Task { [weak self, repository] in
            let text = (try? await repository.fullText(id: id)) ?? nil
            guard let self, librarySelection == id else { return }
            if text != libraryText { placeholderValues = [:] }
            libraryText = text ?? ""
        }
    }

    /// The selected snippet with placeholders filled in.
    var filledLibraryText: String {
        libraryTemplate.filled(with: placeholderValues)
    }

    func copyLibrarySelection() {
        guard !libraryText.isEmpty else { return }
        onCopy?(filledLibraryText, "Copied")
    }

    /// Waits for pending work (tests).
    func settle() async {
        await inspectTask?.value
        await compareTask?.value
        await regexTask?.value
        await historyTask?.value
        await libraryTask?.value
        await selectionTask?.value
    }
}
