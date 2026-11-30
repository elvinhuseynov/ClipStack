#if DEBUG
    import AppKit
    import CoreGraphics
    import CoreText
    import ImageIO
    import UniformTypeIdentifiers

    /// DEBUG-only demo mode for previews and screenshots: launch with `--demo`.
    ///
    /// Uses an in-memory store with sample items and a separate, volatile settings domain.
    /// The real clipboard is never monitored and real history is never opened.
    ///
    /// Other arguments: `--show-panel`, `--show-settings`, `--panel-benchmark`, `--panel-search=<text>`,
    /// `--select-three`, `--show-preview`, `--keep-panel` (don't close when focus leaves, for screenshots),
    /// `--settings-tab=<index>`, `--new-snippet`, `--panel-filter=<all|pinned|text|code|link|image|file>`,
    /// `--appearance=<light|dark>`, `--devtools=<inspect|compare|regex|library>`,
    /// `--demo-items=<count>` (large synthetic history for profiling), `--onboarding` (welcome guide).
    enum DemoMode {
        static var isRequested: Bool { CommandLine.arguments.contains("--demo") }

        /// Sample input for Developer Tools screenshots (`--devtools=inspect|compare|regex|library`).
        @MainActor
        static func prepareDevTools(_ model: DevToolsModel, tool: DevTool) async {
            switch tool {
            case .inspect:
                model.inspectSource = "From Postman · today"
                model.inspectInput =
                    #"{"id":4182,"customer":{"name":"Alex Morgan","email":"alex@example.com"},"items":[{"sku":"CS-PRO","qty":2,"price":19.5},{"sku":"CS-TEAM","qty":1,"price":49}],"paid":true,"note":null}"#
                model.formatJSON()
            case .compare:
                model.compareLeftTitle = "Safari · 10:42"
                model.compareRightTitle = "Xcode · 10:47"
                model.compareLeft =
                    "func total(_ items: [Item]) -> Double {\n    var sum = 0.0\n    for item in items {\n        sum += item.price\n    }\n    return sum\n}"
                model.compareRight =
                    "func total(_ items: [Item]) -> Double {\n    items.reduce(0) { sum, item in\n        sum + item.price * Double(item.quantity)\n    }\n}"
            case .regex:
                model.regexPattern = #"\b([A-Z]{2,5})-(\d+)\b"#
                model.regexText = "Fixed CS-142 and CS-157 today.\nAPI-9 still open; see WEB-2031 for the follow-up."
            case .library:
                model.libraryCategory = nil
            }
            await model.settle()
        }

        /// A large synthetic history for profiling (`--demo-items=10000`): mostly text and code,
        /// with one image in every 50 items. Inserted in batches, like a long-used history.
        static func seedBulk(_ repository: ClipboardRepository, count: Int) async {
            let processor = CaptureProcessor()
            var policy = CapturePolicy.default
            policy.detectSensitiveContent = false
            let start = Date().addingTimeInterval(-Double(count) * 90)
            let words = ["invoice", "deploy", "meeting", "customer", "release", "budget", "draft", "ticket", "review"]
            var batch: [CaptureRecord] = []
            func text(_ string: String) -> [[PasteboardRepresentation]] {
                [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(string.utf8))]]
            }
            for index in 0..<count {
                let items: [[PasteboardRepresentation]]
                if index % 50 == 0 {
                    let image = textImage("Screenshot \(index)", width: 1_200, height: 700)
                    items = [[PasteboardRepresentation(type: PasteboardTypes.png, data: image)]]
                } else if index % 7 == 0 {
                    items = text(
                        "func handler\(index)(request: Request) -> Response {\n    return .ok(\"\(words[index % words.count])\")\n}"
                    )
                } else {
                    items = text(
                        "\(words[index % words.count].capitalized) note \(index): "
                            + String(repeating: "\(words[(index / 3) % words.count]) ", count: 5 + index % 40))
                }
                let snapshot = PasteboardSnapshot(
                    changeCount: index, items: items, source: SourceApplication(bundleID: "com.apple.Notes", name: "Notes"),
                    capturedAt: start.addingTimeInterval(Double(index) * 90))
                if case .record(let record) = processor.process(snapshot, policy: policy) { batch.append(record) }
                if batch.count == 500 {
                    _ = try? await repository.insertBatch(batch)
                    batch.removeAll()
                }
            }
            _ = try? await repository.insertBatch(batch)
        }

        /// The value of a `--name=value` launch argument.
        static func argument(_ name: String) -> String? {
            let prefix = "--\(name)="
            return CommandLine.arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }

        @MainActor
        static func makeEnvironment() -> AppEnvironment {
            let suite = Brand.bundleIdentifier + ".demo"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            let settings = SettingsStore(defaults: defaults)
            if let appearance = argument("appearance").flatMap(AppearancePreference.init(rawValue:)) {
                settings.appearance = appearance
            }
            do {
                let temporary = FileManager.default.temporaryDirectory.appending(path: "ClipStackDemo-\(UUID().uuidString)")
                let repository = ClipboardRepository(
                    container: try ModelContainerFactory.makeInMemoryContainer(),
                    blobs: try BlobStore(directory: temporary.appending(path: "Blobs")),
                    thumbnails: try BlobStore(directory: temporary.appending(path: "Thumbnails")),
                    storeURL: nil, cipher: PayloadCipher(masterKey: PayloadCipher.randomKey()))
                return AppEnvironment(
                    settings: settings, repository: repository, storeStatus: .inMemory, encryption: .enabled, isDemo: true)
            } catch {
                fatalError("Demo storage failed: \(error)")
            }
        }

        static func seed(_ repository: ClipboardRepository) async {
            let now = Date()
            let processor = CaptureProcessor()
            var policy = CapturePolicy.default
            policy.detectSensitiveContent = false

            func record(
                _ items: [[PasteboardRepresentation]], _ minutesAgo: Double, _ bundleID: String, _ name: String
            )
                -> CaptureRecord?
            {
                let snapshot = PasteboardSnapshot(
                    changeCount: 0, items: items, source: SourceApplication(bundleID: bundleID, name: name),
                    capturedAt: now.addingTimeInterval(-minutesAgo * 60))
                if case .record(let record) = processor.process(snapshot, policy: policy) { return record }
                return nil
            }
            func text(_ string: String) -> [[PasteboardRepresentation]] {
                [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(string.utf8))]]
            }
            func files(_ paths: [String]) -> [[PasteboardRepresentation]] {
                paths.map {
                    [PasteboardRepresentation(type: PasteboardTypes.fileURL, data: URL(fileURLWithPath: $0).dataRepresentation)]
                }
            }

            let samples: [CaptureRecord?] = [
                record(text("ssh deploy@staging.example.com -p 2222"), 400, "com.apple.Terminal", "Terminal"),
                record(text("221B Baker Street\nLondon NW1 6XE\nUnited Kingdom"), 380, "com.apple.Notes", "Notes"),
                record(
                    text(
                        "Thanks for reaching out! I'm out of the office until Monday and will reply as soon as I'm back."),
                    360, "com.apple.mail", "Mail"),
                record(
                    files(["/Users/demo/Documents/Quarterly Report.pdf", "/Users/demo/Documents/Budget.numbers"]), 90,
                    "com.apple.finder", "Finder"),
                record(
                    [[PasteboardRepresentation(type: PasteboardTypes.png, data: sampleImage())]], 45, "com.apple.Preview",
                    "Preview"),
                record(
                    text(
                        """
                        struct ContentView: View {
                            @State private var count = 0

                            var body: some View {
                                Button("Tapped \\(count) times") { count += 1 }
                            }
                        }
                        """), 30, "com.apple.dt.Xcode", "Xcode"),
                record(text("https://developer.apple.com/documentation/appkit/nspanel"), 12, "com.apple.Safari", "Safari"),
                record(
                    text(#"{"id": 42, "name": "ClipStack", "tags": ["clipboard", "macOS"], "active": true}"#), 6,
                    "com.microsoft.VSCode", "Code"),
                record(
                    text("The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs."), 2,
                    "com.apple.TextEdit", "TextEdit"),
            ]
            var ids: [UUID] = []
            for sample in samples.compactMap({ $0 }) {
                if let result = try? await repository.upsert(sample, duplicateHandling: .moveToTop) { ids.append(result.id) }
            }
            // Pin three items, two with custom titles.
            let pins: [(Int, String?)] = [(0, "SSH to staging"), (1, "Home address"), (2, nil)]
            for (index, title) in pins where ids.indices.contains(index) {
                try? await repository.setPinned(true, id: ids[index])
                if let title { try? await repository.setTitle(title, id: ids[index]) }
            }

            // Milestone 4 samples: a colour, an image with text (for recognition), collections, a snippet.
            let extras: [CaptureRecord?] = [
                record(
                    text("SELECT id, email FROM users WHERE created_at > now() - interval '7 days';"), 240,
                    "com.tinyapp.TablePlus", "TablePlus"),
                record(
                    [[PasteboardRepresentation(type: PasteboardTypes.png, data: textImage("Quarterly revenue up 24%"))]], 20,
                    "com.apple.screencaptureui", "Screenshot"),
                record(text("#4A7AF6"), 8, "com.figma.Desktop", "Figma"),
            ]
            var extraIDs: [UUID] = []
            for sample in extras.compactMap({ $0 }) {
                if let result = try? await repository.upsert(sample, duplicateHandling: .moveToTop) { extraIDs.append(result.id) }
            }
            if let sql = try? await repository.createCollection(name: "SQL"), let first = extraIDs.first {
                try? await repository.setMembership(itemIDs: [first], collectionID: sql, isMember: true)
            }
            if let replies = try? await repository.createCollection(name: "Replies"), ids.count > 2 {
                try? await repository.setMembership(itemIDs: [ids[2]], collectionID: replies, isMember: true)
            }
            let snippets: [(String, String, SnippetCategory, Double)] = [
                ("Kind regards,\nAlex", "Email signature", .text, 500),
                ("docker compose logs -f --tail=200 api", "Follow API logs", .command, 510),
                ("git log --oneline --graph --decorate -20", "Recent history graph", .command, 520),
                (
                    "SELECT customer_id, SUM(total) AS revenue\nFROM orders\nWHERE created_at >= now() - interval '30 days'\nGROUP BY customer_id\nORDER BY revenue DESC\nLIMIT 20;",
                    "Top customers (30 days)", .sql, 530
                ),
                (
                    "Review the following {{language}} code for bugs and readability.\nFocus on {{focus}} and keep the answer under {{length}} words.\n\n{{code}}",
                    "Code review", .prompt, 540
                ),
            ]
            for (body, title, category, minutes) in snippets {
                guard
                    case .record(let snippet) = processor.process(
                        PasteboardSnapshot(
                            changeCount: 0, items: text(body),
                            source: SourceApplication(bundleID: Brand.bundleIdentifier, name: "Snippet"),
                            capturedAt: now.addingTimeInterval(-minutes * 60)), policy: policy)
                else { continue }
                _ = try? await repository.saveSnippet(
                    snippet, title: title, category: category, collectionID: nil, replacing: nil)
            }
        }

        /// A screenshot-like image containing `text`, so text recognition has something to find.
        private static func textImage(_ text: String, width: Int = 1_200, height: Int = 500) -> Data {
            guard
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return Data() }
            context.setFillColor(CGColor(gray: 0.97, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(red: 0.29, green: 0.48, blue: 0.96, alpha: 1))
            context.fill(CGRect(x: 80, y: 80, width: 180, height: 220))
            context.fill(CGRect(x: 300, y: 80, width: 180, height: 300))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 64, weight: .semibold), .foregroundColor: NSColor.black,
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            context.textPosition = CGPoint(x: 80, y: CGFloat(height) - 120)
            CTLineDraw(line, context)
            guard let image = context.makeImage() else { return Data() }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
                return Data()
            }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            return output as Data
        }

        private static func sampleImage(width: Int = 1_600, height: Int = 1_000) -> Data {
            let space = CGColorSpaceCreateDeviceRGB()
            guard
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                let gradient = CGGradient(
                    colorsSpace: space,
                    colors: [
                        CGColor(red: 0.29, green: 0.48, blue: 0.96, alpha: 1),
                        CGColor(red: 0.62, green: 0.35, blue: 0.93, alpha: 1),
                    ] as CFArray, locations: [0, 1])
            else { return Data() }
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
            context.setFillColor(CGColor(gray: 1, alpha: 0.85))
            context.fillEllipse(in: CGRect(x: width / 2 - 160, y: height / 2 - 160, width: 320, height: 320))
            guard let image = context.makeImage() else { return Data() }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
                return Data()
            }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            return output as Data
        }
    }
#endif
