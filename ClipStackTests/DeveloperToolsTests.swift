import SwiftData
import XCTest

@testable import ClipStack

final class JSONToolTests: XCTestCase {
    func testFormattingKeepsKeyOrderAndLiterals() throws {
        let input = #"{"z":1,"a":{"b":[1,2.50,1e3],"c":"é\n"},"empty":{},"list":[],"t":true,"n":null}"#
        let pretty = try JSONTool.format(input)
        XCTAssertEqual(
            pretty,
            """
            {
              "z": 1,
              "a": {
                "b": [
                  1,
                  2.50,
                  1e3
                ],
                "c": "é\\n"
              },
              "empty": {},
              "list": [],
              "t": true,
              "n": null
            }
            """)
        XCTAssertEqual(try JSONTool.format(pretty, style: .minified), input, "Minify round-trips exactly")
    }

    func testSortKeysAndIndentStyles() throws {
        let sorted = try JSONTool.format(#"{"b":1,"a":{"d":2,"c":3}}"#, style: JSONFormatStyle(indent: .minified, sortKeys: true))
        XCTAssertEqual(sorted, #"{"a":{"c":3,"d":2},"b":1}"#)
        let tabs = try JSONTool.format(#"{"a":1}"#, style: JSONFormatStyle(indent: .tab))
        XCTAssertEqual(tabs, "{\n\t\"a\": 1\n}")
        let four = try JSONTool.format("[1]", style: JSONFormatStyle(indent: .fourSpaces))
        XCTAssertEqual(four, "[\n    1\n]")
    }

    func testErrorsHavePositionsAndClearMessages() {
        let cases: [(String, Int, Int, String)] = [
            ("{\n  \"a\": 1,\n}", 3, 1, "Trailing comma"),
            ("{'a': 1}", 1, 2, "double quotes"),
            ("[1 2]", 1, 4, "Expected ',' or ']'"),
            ("{\"a\": tru}", 1, 7, "expected 'true'"),
            ("{\"a\": 01}", 1, 8, "leading zeros"),
            ("\"abc", 1, 1, "Unterminated string"),
            ("{\"a\": 1} x", 1, 10, "after the end"),
            ("", 1, 1, "empty"),
            ("{\"é\": [1,]}", 1, 10, "Trailing comma"),
        ]
        for (input, line, column, fragment) in cases {
            XCTAssertThrowsError(try JSONTool.parse(input), input) { error in
                guard let error = error as? JSONSyntaxError else { return XCTFail("Wrong error type") }
                XCTAssertEqual(error.line, line, "line for \(input)")
                XCTAssertEqual(error.column, column, "column for \(input)")
                XCTAssertTrue(error.message.localizedCaseInsensitiveContains(fragment), "\(error.message) for \(input)")
            }
        }
    }

    func testDeepNestingIsRejectedWithoutCrashing() {
        let deep = String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)
        XCTAssertThrowsError(try JSONTool.parse(deep))
        let fine = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
        XCTAssertNoThrow(try JSONTool.parse(fine))
    }

    func testSummaryAndDuplicateKeys() throws {
        let value = try JSONTool.parse(#"{"a":1,"b":[{"c":2}],"a":3}"#)
        let summary = JSONTool.summary(of: value)
        XCTAssertEqual(summary.keys, 4)
        XCTAssertEqual(summary.arrays, 1)
        XCTAssertEqual(summary.maxDepth, 3)
        XCTAssertEqual(summary.duplicateKeys, ["a"])
    }

    func testStringLiteralDecoding() {
        XCTAssertEqual(JSONTool.decodeStringLiteral(#""a\"b\\c\/\n""#), "a\"b\\c/\n")
        XCTAssertEqual(JSONTool.decodeStringLiteral(#""😀""#), "😀")
        XCTAssertNil(JSONTool.decodeStringLiteral(#""\x""#))
    }

    func testLooksLikeJSON() {
        XCTAssertTrue(JSONTool.looksLikeJSON("  \n{ }"))
        XCTAssertTrue(JSONTool.looksLikeJSON("[1]"))
        XCTAssertFalse(JSONTool.looksLikeJSON("hello"))
    }
}

final class TextDiffTests: XCTestCase {
    func testInsertionsAndDeletionsWithLineNumbers() {
        let result = TextDiff.compare("a\nb\nc\nd", "a\nc\nd\ne")
        XCTAssertEqual(result.lines.map(\.kind), [.equal, .deleted, .equal, .equal, .inserted])
        XCTAssertEqual(result.lines[1].oldNumber, 2)
        XCTAssertNil(result.lines[1].newNumber)
        XCTAssertEqual(result.lines[4].newNumber, 4)
        XCTAssertEqual(result.insertions, 1)
        XCTAssertEqual(result.deletions, 1)
        XCTAssertFalse(result.isApproximate)
    }

    func testIdenticalAndEmptyTexts() {
        XCTAssertTrue(TextDiff.compare("x\ny\n", "x\ny").isIdentical, "A trailing newline is not a line")
        XCTAssertEqual(TextDiff.compare("", "a\nb").insertions, 2)
        XCTAssertEqual(TextDiff.compare("a", "").deletions, 1)
        XCTAssertTrue(TextDiff.compare("", "").lines.isEmpty)
    }

    func testOptions() {
        XCTAssertFalse(TextDiff.compare("a  b", "a b").isIdentical)
        XCTAssertTrue(TextDiff.compare("a  b\t", "a b", options: .init(ignoreWhitespace: true)).isIdentical)
        XCTAssertTrue(TextDiff.compare("Hello", "hello", options: .init(ignoreCase: true)).isIdentical)
    }

    func testResultIsAValidEditScript() {
        // Reconstructing both sides from the script must give back the inputs.
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let old = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...5, using: &generator))
            }
            let new = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...5, using: &generator))
            }
            let result = TextDiff.compare(old.joined(separator: "\n"), new.joined(separator: "\n"))
            XCTAssertEqual(result.lines.filter { $0.kind != .inserted }.map(\.text), old)
            XCTAssertEqual(result.lines.filter { $0.kind != .deleted }.map(\.text), new)
        }
    }

    func testLargeInputsStayFast() {
        let old = (0..<20_000).map { "line \($0)" }.joined(separator: "\n")
        var newLines = (0..<20_000).map { "line \($0)" }
        newLines[10_000] = "changed"
        newLines.insert("inserted", at: 500)
        let start = ContinuousClock.now
        let result = TextDiff.compare(old, newLines.joined(separator: "\n"))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
        XCTAssertEqual(result.insertions, 2)
        XCTAssertEqual(result.deletions, 1)
    }

    func testVeryDifferentInputsFallBackToReplacement() {
        let old = (0..<3_000).map { "a\($0)" }.joined(separator: "\n")
        let new = (0..<3_000).map { "b\($0)" }.joined(separator: "\n")
        let result = TextDiff.compare(old, new)
        XCTAssertTrue(result.isApproximate)
        XCTAssertEqual(result.deletions, 3_000)
        XCTAssertEqual(result.insertions, 3_000)
    }
}

final class RegexToolTests: XCTestCase {
    func testMatchesAndGroups() throws {
        let pattern = try RegexPattern(#"([A-Z]+)-(\d+)"#)
        let text = "Fixed CS-142, then é API-9."
        let matches = pattern.matches(in: text)
        XCTAssertEqual(matches.map { $0.text(in: text) }, ["CS-142", "API-9"])
        XCTAssertEqual(matches[1].groupText(0, in: text), "API")
        XCTAssertEqual(matches[1].groupText(1, in: text), "9")
        XCTAssertEqual(pattern.captureGroupCount, 2)
    }

    func testOptions() throws {
        XCTAssertEqual(try RegexPattern("abc").matches(in: "ABC").count, 0)
        XCTAssertEqual(try RegexPattern("abc", options: .ignoreCase).matches(in: "ABC").count, 1)
        XCTAssertEqual(try RegexPattern("^b$").matches(in: "a\nb").count, 0)
        XCTAssertEqual(try RegexPattern("^b$", options: .anchorsMatchLines).matches(in: "a\nb").count, 1)
        XCTAssertEqual(try RegexPattern("a.b", options: .dotMatchesLineBreaks).matches(in: "a\nb").count, 1)
    }

    func testInvalidPatternsExplainTheProblem() {
        let cases = [
            ("(abc", "not closed"), ("[a-z", "character class"), ("abc\\", "escape"), ("a)", "Unmatched"), ("", "Enter"),
        ]
        for (source, fragment) in cases {
            XCTAssertThrowsError(try RegexPattern(source), source) { error in
                let message = (error as? RegexPatternError)?.message ?? ""
                XCTAssertTrue(message.localizedCaseInsensitiveContains(fragment), "\(message) for \(source)")
            }
        }
    }

    func testLimitsAndReplacement() throws {
        let pattern = try RegexPattern(#"\d"#)
        XCTAssertEqual(pattern.matches(in: "1234567890", limit: 3).count, 3)
        XCTAssertEqual(try RegexPattern(#"(\w+)@(\w+)"#).replacing(in: "a@b c@d", with: "$2"), "b d")
        XCTAssertTrue(try RegexPattern("x*").matches(in: "abc").isEmpty, "Empty matches are skipped")
    }

    func testCatastrophicPatternIsTimeLimited() throws {
        let pattern = try RegexPattern("(a+)+$")
        let text = String(repeating: "a", count: 40) + "!"
        let start = ContinuousClock.now
        _ = pattern.matches(in: text)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))
    }

    func testExcerpt() {
        let text = String(repeating: "x", count: 100) + "\nNEEDLE\n" + String(repeating: "y", count: 100)
        let range = (text as NSString).range(of: "NEEDLE")
        let excerpt = RegexExcerpt.make(text: text, match: range)
        XCTAssertTrue(excerpt.text.hasPrefix("…"))
        XCTAssertTrue(excerpt.text.hasSuffix("…"))
        XCTAssertFalse(excerpt.text.contains("\n"))
        XCTAssertEqual((excerpt.text as NSString).substring(with: excerpt.highlight), "NEEDLE")
    }
}

final class PromptTemplateAndStatisticsTests: XCTestCase {
    func testPlaceholders() {
        let template = PromptTemplate("Review {{ language }} code for {{focus}}. Again: {{language}}. Not {{ }} or {{a{b}}.")
        XCTAssertEqual(template.placeholders, ["language", "focus"])
        XCTAssertEqual(
            template.filled(with: ["language": "Swift", "focus": ""]),
            "Review Swift code for {{focus}}. Again: Swift. Not {{ }} or {{a{b}}.")
        XCTAssertFalse(PromptTemplate("No placeholders").hasPlaceholders)
    }

    func testStatistics() {
        let stats = TextStatistics("héllo world\nsecond line\n")
        XCTAssertEqual(stats.characters, 24)
        XCTAssertEqual(stats.words, 4)
        XCTAssertEqual(stats.lines, 2)
        XCTAssertEqual(stats.bytes, 25)
        XCTAssertEqual(stats.longestLine, 11)
        XCTAssertEqual(TextStatistics("").lines, 0)
        XCTAssertEqual(TextStatistics("one").lines, 1)
        XCTAssertEqual(TextStatistics("a\n\nb").lines, 3)
        XCTAssertEqual(TextStatistics("1 word").summary, "6 characters · 2 words · 1 line")
    }
}

final class SyntaxHighlighterTests: XCTestCase {
    private func kinds(_ text: String, _ language: CodeLanguage) -> [String: SyntaxToken.Kind] {
        var result: [String: SyntaxToken.Kind] = [:]
        for token in SyntaxHighlighter.tokens(in: text, language: language) {
            result[(text as NSString).substring(with: token.range)] = token.kind
        }
        return result
    }

    func testSwift() {
        let tokens = kinds("@MainActor\nfunc load() -> String { // done\n  let url = \"https\" ; return Count(42) }", .swift)
        XCTAssertEqual(tokens["@MainActor"], .attribute)
        XCTAssertEqual(tokens["func"], .keyword)
        XCTAssertEqual(tokens["load"], .function)
        XCTAssertEqual(tokens["String"], .type)
        XCTAssertEqual(tokens["// done"], .comment)
        XCTAssertEqual(tokens["\"https\""], .string)
        XCTAssertEqual(tokens["42"], .number)
        XCTAssertNil(tokens["url"], "Plain identifiers are not coloured")
    }

    func testJSONKeysAndValues() {
        let tokens = kinds(#"{"name": "Alex", "n": 1.5e3, "ok": true}"#, .json)
        XCTAssertEqual(tokens[#""name""#], .key)
        XCTAssertEqual(tokens[#""Alex""#], .string)
        XCTAssertEqual(tokens["1.5e3"], .number)
        XCTAssertEqual(tokens["true"], .literal)
    }

    func testSQLIsCaseInsensitive() {
        let tokens = kinds("select id FROM users -- note\nWHERE name = 'x'", .sql)
        XCTAssertEqual(tokens["select"], .keyword)
        XCTAssertEqual(tokens["FROM"], .keyword)
        XCTAssertEqual(tokens["-- note"], .comment)
        XCTAssertEqual(tokens["'x'"], .string)
    }

    func testShellVariablesAndComments() {
        let tokens = kinds("export PATH=$HOME/bin:${PATH} # add\necho \"$1\" a#b", .shell)
        XCTAssertEqual(tokens["export"], .keyword)
        XCTAssertEqual(tokens["$HOME"], .variable)
        XCTAssertEqual(tokens["${PATH}"], .variable)
        XCTAssertEqual(tokens["# add"], .comment)
        XCTAssertNil(tokens["#b"], "# inside a word is not a comment")
    }

    func testHTML() {
        let tokens = kinds(#"<!-- c --><a href="/x" class='y'>Link</a>"#, .html)
        XCTAssertEqual(tokens["<!-- c -->"], .comment)
        XCTAssertEqual(tokens["a"], .tag)
        XCTAssertEqual(tokens["href"], .attribute)
        XCTAssertEqual(tokens[#""/x""#], .string)
        XCTAssertNil(tokens["Link"])
    }

    func testEveryLanguageHandlesUnterminatedInputAndEmoji() {
        let nasty = "\"unterminated /* comment 'x 😀 \u{0} $ @ < <!-- 0x"
        for language in CodeLanguage.allCases {
            let tokens = SyntaxHighlighter.tokens(in: nasty, language: language)
            let length = (nasty as NSString).length
            XCTAssertTrue(tokens.allSatisfy { NSMaxRange($0.range) <= length }, "\(language) stays in bounds")
        }
    }

    func testLargeInputIsFastAndCapped() {
        let line = "let value = compute(\"text\", 42) // comment\n"
        let text = String(repeating: line, count: 10_000)
        let start = ContinuousClock.now
        let tokens = SyntaxHighlighter.tokens(in: text, language: .swift)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
        XCTAssertTrue(tokens.allSatisfy { NSMaxRange($0.range) <= SyntaxHighlighter.maxLength })
    }
}

final class SnippetLibraryTests: XCTestCase {
    private var storage: TemporaryStorage!

    override func setUp() async throws {
        storage = try TemporaryStorage()
    }

    override func tearDown() async throws {
        storage.tearDown()
    }

    func testSearchTokensForSnippets() {
        XCTAssertTrue(SearchQuery.parse("is:snippet").snippetsOnly)
        XCTAssertEqual(SearchQuery.parse("is:command docker").snippetCategory, .command)
        XCTAssertEqual(SearchQuery.parse("is:command docker").terms, ["docker"])
        XCTAssertEqual(SearchQuery.parse("is:sql").snippetCategory, .sql)
        XCTAssertEqual(SearchQuery.parse("is:prompts").snippetCategory, .prompt)
        XCTAssertEqual(SearchQuery.parse("is:unknown").terms, ["is:unknown"])
    }

    func testCategoriesAreStoredAndFilterable() async throws {
        let repository = try storage.makeRepository()
        _ = try await repository.upsert(Fixtures.textRecord("copied docker text"), duplicateHandling: .moveToTop)
        let command = try await repository.saveSnippet(
            Fixtures.textRecord("docker ps -a"), title: "Containers", category: .command, collectionID: nil, replacing: nil)
        let sql = try await repository.saveSnippet(
            Fixtures.textRecord("select 1"), title: nil, category: .sql, collectionID: nil, replacing: nil)
        let prompt = try await repository.saveSnippet(
            Fixtures.textRecord("Summarise {{text}}"), title: "Summary", category: .prompt, collectionID: nil, replacing: nil)
        let plain = try await repository.saveSnippet(
            Fixtures.textRecord("Kind regards"), title: nil, collectionID: nil, replacing: nil)

        let commands = try await repository.items(matching: HistoryQuery(search: "is:command"), limit: 10)
        XCTAssertEqual(commands.map(\.id), [command])
        XCTAssertEqual(commands.first?.kind, .code, "Commands are stored as code")
        XCTAssertEqual(commands.first?.detectedLanguage, CodeLanguage.shell.rawValue)
        XCTAssertEqual(commands.first?.snippetCategory, .command)

        let sqlItems = try await repository.items(matching: HistoryQuery(search: "is:sql"), limit: 10)
        XCTAssertEqual(sqlItems.first?.detectedLanguage, CodeLanguage.sql.rawValue)
        XCTAssertEqual(sqlItems.map(\.id), [sql])

        let all = try await repository.items(matching: HistoryQuery(search: "is:snippet"), limit: 10)
        XCTAssertEqual(Set(all.map(\.id)), [command, sql, prompt, plain])
        let docker = try await repository.count(matching: HistoryQuery(search: "is:snippet docker"))
        XCTAssertEqual(docker, 1, "Copied items are not snippets")
        let copied = try await repository.items(matching: HistoryQuery(search: "copied"), limit: 10)
        XCTAssertNil(copied.first?.snippetCategory)

        // Changing the category back to text: the classifier decides the kind again.
        try await repository.saveSnippet(
            Fixtures.textRecord("docker ps -a"), title: "Containers", category: .text, collectionID: nil, replacing: command)
        let edited = try await repository.summary(id: command)
        XCTAssertEqual(edited?.snippetCategory, .text)
    }

    func testRegexSearchUsesFullTextAndIsCaseSensitive() async throws {
        let repository = try storage.makeRepository()
        let base = Date().addingTimeInterval(-600)
        _ = try await repository.insertBatch([
            Fixtures.textRecord("Ticket CS-142 is done", at: base),
            Fixtures.textRecord("ticket cs-9 lower case", at: base.addingTimeInterval(60)),
            Fixtures.textRecord("No tickets here", at: base.addingTimeInterval(120)),
            Fixtures.record(Fixtures.files(["/tmp/CS-1.txt"]), at: base.addingTimeInterval(180)),
        ])
        let result = try await repository.regexSearch(try RegexPattern(#"[A-Z]{2}-\d+"#))
        XCTAssertEqual(result.hits.count, 1)
        XCTAssertEqual(result.hits.first?.excerpt.text, "Ticket CS-142 is done")
        XCTAssertEqual(result.scannedCount, 3, "Files and images are not searched")

        let insensitive = try await repository.regexSearch(try RegexPattern(#"[A-Z]{2}-\d+"#, options: .ignoreCase))
        XCTAssertEqual(insensitive.hits.count, 2)
        XCTAssertEqual(insensitive.hits.first?.excerpt.text, "ticket cs-9 lower case", "Newest first")

        let limited = try await repository.regexSearch(try RegexPattern("t", options: .ignoreCase), limit: 1)
        XCTAssertTrue(limited.isTruncated)
    }

    func testFullText() async throws {
        let repository = try storage.makeRepository()
        let long = String(repeating: "abc ", count: 2_000)
        let id = try await repository.upsert(Fixtures.textRecord(long), duplicateHandling: .moveToTop).id
        let text = try await repository.fullText(id: id)
        XCTAssertEqual(text, long)
        let image = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image())]]),
            duplicateHandling: .moveToTop
        ).id
        let none = try await repository.fullText(id: image)
        XCTAssertNil(none)
    }
}

final class SchemaV3MigrationTests: XCTestCase {
    func testV3StoreMigratesToV4() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let snippetID = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV3.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: storage.location.storeURL, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            let item = SchemaV3.ClipboardItem(id: snippetID, createdAt: Date(), contentHash: "text:v3", kind: .text)
            item.previewText = "kind regards"
            item.searchText = "kind regards"
            item.searchIndex = "kind regards"
            item.isSnippet = true
            item.isPinned = true
            item.pinOrder = 1
            let collection = SchemaV3.ClipboardCollection(name: "Replies", order: 1)
            context.insert(item)
            context.insert(collection)
            item.collections = [collection]
            try context.save()
        }

        let repository = try storage.makeRepository()
        let snippets = try await repository.items(matching: HistoryQuery(search: "is:snippet"), limit: 5)
        XCTAssertEqual(snippets.map(\.id), [snippetID])
        XCTAssertEqual(snippets.first?.snippetCategory, .text, "Existing snippets become text snippets")
        XCTAssertEqual(snippets.first?.collectionIDs.count, 1)
        let commands = try await repository.count(matching: HistoryQuery(search: "is:command"))
        XCTAssertEqual(commands, 0)
    }
}

@MainActor
final class DevToolsModelTests: XCTestCase {
    private var storage: TemporaryStorage!
    private var models: [DevToolsModel] = []

    override func setUp() async throws {
        storage = try TemporaryStorage()
        models = []
    }

    override func tearDown() async throws {
        for model in models { await model.settle() }
        storage.tearDown()
    }

    private func makeModel() throws -> DevToolsModel {
        let model = DevToolsModel(repository: try storage.makeRepository())
        models.append(model)
        return model
    }

    func testInspectValidatesAndFormats() async throws {
        let model = try makeModel()
        model.inspectInput = #"{"a": [1, 2,]}"#
        await model.settle()
        guard case .invalid(let error) = model.jsonStatus else { return XCTFail("Expected an error") }
        XCTAssertEqual(error.column, 13)
        XCTAssertEqual(model.effectiveLanguage, .json)
        XCTAssertEqual(model.errorHighlight, [NSRange(location: 12, length: 1)])

        model.inspectInput = #"{"a": [1, 2]}"#
        await model.settle()
        model.formatStyle.sortKeys = true
        model.minifyJSON()
        XCTAssertEqual(model.inspectOutput, #"{"a":[1,2]}"#)
        guard case .valid(let summary) = model.jsonStatus else { return XCTFail("Expected valid JSON") }
        XCTAssertEqual(summary.keys, 1)
        model.useOutputAsInput()
        XCTAssertEqual(model.inspectInput, #"{"a":[1,2]}"#)
        XCTAssertEqual(model.inputStatistics.characters, 11)
    }

    func testInspectDetectsOtherLanguages() async throws {
        let model = try makeModel()
        model.inspectInput = "import SwiftUI\n\nstruct A: View {\n    var body: some View { Text(\"x\") }\n}"
        await model.settle()
        XCTAssertEqual(model.jsonStatus, .notJSON)
        XCTAssertEqual(model.effectiveLanguage, .swift)
        model.inspectLanguage = .plain
        XCTAssertNil(model.effectiveLanguage)
    }

    func testCompareAndInspectFromHistory() async throws {
        let model = try makeModel()
        let repository = model.repository
        let older = try await repository.upsert(
            Fixtures.textRecord("a\nb", at: Date().addingTimeInterval(-60)), duplicateHandling: .moveToTop
        ).id
        let newer = try await repository.upsert(Fixtures.textRecord("a\nc"), duplicateHandling: .moveToTop).id
        let olderSummary = try await repository.summary(id: older)
        let newerSummary = try await repository.summary(id: newer)
        await model.compare(try XCTUnwrap(newerSummary), try XCTUnwrap(olderSummary))
        await model.settle()
        XCTAssertEqual(model.tool, .compare)
        XCTAssertEqual(model.compareLeft, "a\nb", "The older item goes on the left")
        XCTAssertEqual(model.compareResult?.insertions, 1)
        XCTAssertEqual(model.compareResult?.deletions, 1)

        await model.inspect(try XCTUnwrap(olderSummary))
        XCTAssertEqual(model.tool, .inspect)
        XCTAssertEqual(model.inspectInput, "a\nb")
    }

    func testRegexTester() async throws {
        let model = try makeModel()
        model.regexText = "a1 b22 c333"
        model.regexPattern = #"\d+"#
        await model.settle()
        XCTAssertEqual(model.regexMatches.count, 3)
        model.regexReplacement = "#"
        XCTAssertEqual(model.replacementPreview, "a# b# c#")
        model.regexPattern = "("
        XCTAssertNotNil(model.regexError)
        XCTAssertTrue(model.regexMatches.isEmpty)
    }

    func testLibraryFiltersAndFillsPrompts() async throws {
        let model = try makeModel()
        let repository = model.repository
        let prompt = try await repository.saveSnippet(
            Fixtures.textRecord("Translate {{text}} into {{language}}"), title: "Translate", category: .prompt,
            collectionID: nil, replacing: nil)
        _ = try await repository.saveSnippet(
            Fixtures.textRecord("ls -la"), title: "List", category: .command, collectionID: nil, replacing: nil)

        model.libraryCategory = .prompt
        await model.settle()
        XCTAssertEqual(model.libraryItems.map(\.id), [prompt])
        XCTAssertEqual(model.librarySelection, prompt)
        try await waitFor { model.libraryText.hasPrefix("Translate") }
        XCTAssertEqual(model.libraryTemplate.placeholders, ["text", "language"])

        var copied: String?
        model.onCopy = { text, _ in copied = text }
        model.placeholderValues = ["text": "hello", "language": "French"]
        model.copyLibrarySelection()
        XCTAssertEqual(copied, "Translate hello into French")

        model.libraryCategory = nil
        await model.settle()
        XCTAssertEqual(model.libraryItems.count, 2)
        model.librarySearch = "list"
        await model.settle()
        XCTAssertEqual(model.libraryItems.map(\.menuTitle), ["List"])
    }

    private func waitFor(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(2)) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
final class PanelDeveloperActionsTests: XCTestCase {
    func testInspectAndCompareFromThePanel() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let repository = try storage.makeRepository()
        let base = Date().addingTimeInterval(-300)
        _ = try await repository.insertBatch([
            Fixtures.textRecord("first", at: base), Fixtures.textRecord("second", at: base.addingTimeInterval(60)),
        ])
        let model = PanelViewModel(repository: repository)
        await model.reload().value

        var inspected: UUID?
        var compared: [UUID] = []
        model.onInspect = { inspected = $0.id }
        model.onCompare = { compared = [$0.id, $1.id] }

        model.inspectSelected()
        XCTAssertEqual(inspected, model.selectedID)
        model.compareSelected()
        XCTAssertTrue(compared.isEmpty, "One selected item cannot be compared")
        XCTAssertNotNil(model.notice)

        model.moveSelection(by: 1, extend: true)
        model.compareSelected()
        XCTAssertEqual(compared.count, 2)

        model.developerToolsEnabled = false
        inspected = nil
        model.inspectSelected()
        XCTAssertNil(inspected, "Disabled in Settings: no action")
        await model.settle()
    }
}
