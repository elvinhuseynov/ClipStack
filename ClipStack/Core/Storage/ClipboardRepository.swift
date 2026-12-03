import Foundation
import SwiftData

/// Owns all reads and writes of clipboard history.
///
/// A plain actor with its own `ModelContext`, created lazily on the actor, so all SwiftData
/// work happens off the main thread. Callers receive Sendable values only
/// (`ClipboardItemSummary`, `PasteboardRepresentation`), never models.
actor ClipboardRepository {
    enum UpsertResult: Sendable, Equatable {
        case inserted(UUID)
        case updated(UUID)

        var id: UUID {
            switch self {
            case .inserted(let id), .updated(let id): id
            }
        }
    }

    enum RepositoryError: Error {
        case itemNotFound
    }

    /// Why a stored payload could not be read.
    enum PayloadError: Error, Equatable {
        /// The payload is encrypted and no key is available (Keychain unavailable).
        case keyUnavailable
        /// Decryption or decompression failed: the data is damaged or was encrypted with another key.
        case damaged
        /// The payload file is missing.
        case missing
    }

    struct StorageUsage: Sendable, Equatable {
        var itemCount: Int
        var pinnedCount: Int
        var databaseBytes: Int
        var blobBytes: Int
        var thumbnailBytes: Int

        var totalBytes: Int { databaseBytes + blobBytes + thumbnailBytes }
    }

    /// Payloads at or below this size are stored inline in the database.
    static let defaultInlineThreshold = 128 * 1024

    private let container: ModelContainer
    private let blobs: BlobStore
    private let thumbnails: BlobStore
    private let storeURL: URL?
    private let inlineThreshold: Int
    /// Encrypts payloads at rest; `nil` when no key is available (payloads are then stored plain).
    private let cipher: PayloadCipher?

    private lazy var context: ModelContext = {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }()

    init(
        container: ModelContainer, blobs: BlobStore, thumbnails: BlobStore, storeURL: URL?,
        inlineThreshold: Int = ClipboardRepository.defaultInlineThreshold, cipher: PayloadCipher? = nil
    ) {
        self.container = container
        self.blobs = blobs
        self.thumbnails = thumbnails
        self.storeURL = storeURL
        self.inlineThreshold = inlineThreshold
        self.cipher = cipher
    }

    /// True when new payloads are encrypted.
    nonisolated var encryptsPayloads: Bool { cipher != nil }

    // MARK: Writing

    /// Inserts a new item, or updates the existing item with the same content hash.
    ///
    /// For a duplicate, the stored representations are replaced with the newest ones and the
    /// copy count increases; with `.moveToTop` the item also moves to the top of history.
    @discardableResult
    func upsert(_ record: CaptureRecord, duplicateHandling: DuplicateHandling) throws -> UpsertResult {
        if let existing = try item(withHash: record.contentHash) {
            let releasedKeys = removeRepresentations(of: existing)
            existing.copyCount += 1
            if duplicateHandling == .moveToTop {
                existing.lastCopiedAt = max(existing.lastCopiedAt, record.capturedAt)
            }
            try apply(record, to: existing)
            try context.save()
            deleteUnreferenced(releasedKeys)
            return .updated(existing.id)
        }

        let item = ClipboardItem(createdAt: record.capturedAt, contentHash: record.contentHash, kind: record.classification.kind)
        context.insert(item)
        try apply(record, to: item)
        try context.save()
        return .inserted(item.id)
    }

    /// Inserts many records with a single save (imports, seeding, performance tests).
    /// Records whose hash already exists are skipped.
    func insertBatch(_ records: [CaptureRecord]) throws -> Int {
        var known = Set(try context.fetch(FetchDescriptor<ClipboardItem>()).map(\.contentHash))
        var inserted = 0
        for record in records where !known.contains(record.contentHash) {
            let item = ClipboardItem(
                createdAt: record.capturedAt, contentHash: record.contentHash, kind: record.classification.kind)
            context.insert(item)
            try apply(record, to: item)
            known.insert(record.contentHash)
            inserted += 1
        }
        try context.save()
        return inserted
    }

    /// Pins or unpins an item. Newly pinned items go to the end of the pinned order, so the
    /// positions (and ⌘1–⌘9 shortcuts) of existing pins do not change.
    func setPinned(_ pinned: Bool, id: UUID) throws {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        if pinned, !item.isPinned {
            item.pinOrder = (try maxPinOrder() ?? 0) + 1
        } else if !pinned {
            item.pinOrder = nil
        }
        item.isPinned = pinned
        try context.save()
    }

    /// Sets or clears (`nil` / blank) an item's custom title.
    func setTitle(_ title: String?, id: UUID) throws {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        item.customTitle = trimmed.isEmpty ? nil : String(trimmed.prefix(200))
        item.titleSearchText = item.customTitle?.lowercased() ?? ""
        Self.updateSearchIndex(item)
        try context.save()
    }

    /// Moves a pinned item by `offset` positions within the pinned order (clamped).
    func movePinned(id: UUID, by offset: Int) throws {
        let pinned = try pinnedItemsInOrder()
        guard let index = pinned.firstIndex(where: { $0.id == id }) else { return }
        try movePinned(id: id, toIndex: index + offset)
    }

    /// Moves a pinned item to `index` within the pinned order (clamped) and renumbers all pins.
    func movePinned(id: UUID, toIndex index: Int) throws {
        var pinned = try pinnedItemsInOrder()
        guard let from = pinned.firstIndex(where: { $0.id == id }) else { return }
        let item = pinned.remove(at: from)
        pinned.insert(item, at: min(max(index, 0), pinned.count))
        for (position, pinnedItem) in pinned.enumerated() {
            pinnedItem.pinOrder = Double(position + 1)
        }
        try context.save()
    }

    /// Gives every pinned item a pin order (items pinned before Schema V2 have none),
    /// keeping existing order and appending the rest by most recent use.
    @discardableResult
    func normalizePinOrder() throws -> Int {
        let pinned = try pinnedItemsInOrder()
        guard pinned.contains(where: { $0.pinOrder == nil }) else { return 0 }
        for (position, item) in pinned.enumerated() {
            item.pinOrder = Double(position + 1)
        }
        try context.save()
        return pinned.count
    }

    /// Marks an item as just used (e.g. copied back from history) without changing its content.
    func touch(id: UUID, at date: Date = Date()) throws {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        item.lastCopiedAt = date
        try context.save()
    }

    /// Deletes one item. The database file is compacted at the next launch, so the deleted text
    /// (including its readable preview and search text) does not linger in free database pages.
    func delete(id: UUID) throws {
        guard let item = try item(withID: id) else { return }
        try delete([item])
        requestCompaction()
    }

    /// Deletes history. With `keepPermanent`, pinned items and items in collections survive.
    @discardableResult
    func deleteAll(keepPermanent: Bool) throws -> Int {
        var items = try context.fetch(FetchDescriptor<ClipboardItem>())
        if keepPermanent {
            items = items.filter { !$0.isPinned && $0.collections.isEmpty }
        }
        try delete(items)
        if !keepPermanent {
            blobs.removeAll()
            thumbnails.removeAll()
        }
        if !items.isEmpty { requestCompaction() }
        return items.count
    }

    /// Applies a retention policy. Returns the number of deleted items.
    @discardableResult
    func enforceRetention(_ policy: RetentionPolicy, now: Date = Date()) throws -> Int {
        var descriptor = FetchDescriptor<ClipboardItem>()
        descriptor.relationshipKeyPathsForPrefetching = [\.collections]
        let items = try context.fetch(descriptor)
        let candidates = items.map {
            RetentionPlanner.Candidate(
                id: $0.id, lastCopiedAt: $0.lastCopiedAt, totalBytes: $0.totalBytes,
                isPermanent: $0.isPinned || !$0.collections.isEmpty)
        }
        let ids = Set(RetentionPlanner.itemsToDelete(from: candidates, policy: policy, now: now))
        guard !ids.isEmpty else { return 0 }
        try delete(items.filter { ids.contains($0.id) })
        return ids.count
    }

    /// Removes blob and thumbnail files no longer referenced by any item.
    @discardableResult
    func sweepOrphanedFiles() throws -> Int {
        let representations = try context.fetch(
            FetchDescriptor<ClipboardRepresentation>(predicate: #Predicate { $0.blobKey != nil }))
        let referencedBlobs = Set(representations.compactMap(\.blobKey))
        let items = try context.fetch(FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.thumbnailKey != nil }))
        let referencedThumbnails = Set(items.compactMap(\.thumbnailKey))

        let orphanBlobs = blobs.allKeys().subtracting(referencedBlobs)
        let orphanThumbnails = thumbnails.allKeys().subtracting(referencedThumbnails)
        orphanBlobs.forEach(blobs.delete)
        orphanThumbnails.forEach(thumbnails.delete)
        return orphanBlobs.count + orphanThumbnails.count
    }

    // MARK: Reading

    func count() throws -> Int {
        try context.fetchCount(FetchDescriptor<ClipboardItem>())
    }

    /// Items matching `query`: pinned items in pin order, everything else most recent first.
    func items(matching query: HistoryQuery, offset: Int = 0, limit: Int) throws -> [ClipboardItemSummary] {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: try predicate(for: query), sortBy: Self.sort(for: query))
        descriptor.fetchOffset = max(offset, 0)
        descriptor.fetchLimit = limit
        descriptor.relationshipKeyPathsForPrefetching = [\.collections]
        return try context.fetch(descriptor).map(ClipboardItemSummary.init)
    }

    func count(matching query: HistoryQuery) throws -> Int {
        try context.fetchCount(FetchDescriptor<ClipboardItem>(predicate: try predicate(for: query)))
    }

    func pinnedSummaries(limit: Int = 100) throws -> [ClipboardItemSummary] {
        try items(matching: .pinned, limit: limit)
    }

    private static let impossibleKind = "__none__"

    /// The kinds a query may match (filter tab ∩ `type:` tokens); empty means any kind.
    static func effectiveKinds(for query: HistoryQuery, parsed: SearchQuery) -> [String] {
        let fromFilter = query.filter.kindRawValues
        let fromSearch = parsed.kinds.map(\.rawValue)
        let kinds: [String]
        switch (fromFilter.isEmpty, fromSearch.isEmpty) {
        case (true, true): return []
        case (false, true): kinds = fromFilter
        case (true, false): kinds = fromSearch
        case (false, false):
            let intersection = fromFilter.filter(fromSearch.contains)
            kinds = intersection.isEmpty ? [impossibleKind] : intersection
        }
        return kinds
    }

    private func predicate(for query: HistoryQuery) throws -> Predicate<ClipboardItem> {
        let members: [UUID]?
        if let collectionID = query.collectionID {
            members = try collection(withID: collectionID)?.items.map(\.id) ?? []
        } else {
            members = nil
        }
        return Self.predicate(for: query, collectionMembers: members)
    }

    /// Builds the fetch predicate. Empty terms and an empty app filter are skipped explicitly:
    /// SwiftData evaluates `contains("")` as false (Core Data `CONTAINS` semantics).
    static func predicate(for query: HistoryQuery, collectionMembers: [UUID]?) -> Predicate<ClipboardItem> {
        let parsed = query.parsedSearch
        let effective = effectiveKinds(for: query, parsed: parsed)
        let kinds: [String] = effective.isEmpty ? ContentKind.allCases.map(\.rawValue) : effective
        let pinnedOnly = query.filter == .pinned || parsed.pinnedOnly
        let terms = parsed.terms + Array(repeating: "", count: max(SearchQuery.maxTerms - parsed.terms.count, 0))
        let term1 = terms[0]
        let term2 = terms[1]
        let term3 = terms[2]
        let term4 = terms[3]
        let app = parsed.app ?? ""
        let after = parsed.after ?? Date.distantPast
        let before = parsed.before ?? Date.distantFuture
        let anyCollection = collectionMembers == nil
        let members = collectionMembers ?? []
        let snippetsOnly = parsed.snippetsOnly
        let category = parsed.snippetCategory?.rawValue ?? ""

        // Built from explicit expression builders (what `#Predicate` expands to), one typed
        // sub-expression at a time: as a single macro expression this many clauses do not type-check in time.
        return Predicate<ClipboardItem>({ item in
            typealias P = PredicateExpressions
            let kindMatch = P.build_contains(P.build_Arg(kinds), P.build_KeyPath(root: item, keyPath: \ClipboardItem.kindRaw))
            let collectionMatch = P.build_Disjunction(
                lhs: P.build_Arg(anyCollection),
                rhs: P.build_contains(P.build_Arg(members), P.build_KeyPath(root: item, keyPath: \ClipboardItem.id)))
            let pinnedMatch = P.build_Disjunction(
                lhs: P.build_Arg(!pinnedOnly), rhs: P.build_KeyPath(root: item, keyPath: \ClipboardItem.isPinned))
            let appMatch = P.build_Disjunction(
                lhs: P.build_Arg(app.isEmpty),
                rhs: P.build_contains(P.build_KeyPath(root: item, keyPath: \ClipboardItem.sourceSearchText), P.build_Arg(app)))
            let afterMatch = P.build_Comparison(
                lhs: P.build_KeyPath(root: item, keyPath: \ClipboardItem.lastCopiedAt), rhs: P.build_Arg(after),
                op: .greaterThanOrEqual)
            let beforeMatch = P.build_Comparison(
                lhs: P.build_KeyPath(root: item, keyPath: \ClipboardItem.lastCopiedAt), rhs: P.build_Arg(before),
                op: .lessThan)
            let snippetMatch = P.build_Disjunction(
                lhs: P.build_Arg(!snippetsOnly), rhs: P.build_KeyPath(root: item, keyPath: \ClipboardItem.isSnippet))
            let categoryMatch = P.build_Disjunction(
                lhs: P.build_Arg(category.isEmpty),
                rhs: P.build_Equal(
                    lhs: P.build_KeyPath(root: item, keyPath: \ClipboardItem.snippetCategoryRaw), rhs: P.build_Arg(category)))
            let term1Match = P.build_Disjunction(
                lhs: P.build_Arg(term1.isEmpty),
                rhs: P.build_contains(P.build_KeyPath(root: item, keyPath: \ClipboardItem.searchIndex), P.build_Arg(term1)))
            let term2Match = P.build_Disjunction(
                lhs: P.build_Arg(term2.isEmpty),
                rhs: P.build_contains(P.build_KeyPath(root: item, keyPath: \ClipboardItem.searchIndex), P.build_Arg(term2)))
            let term3Match = P.build_Disjunction(
                lhs: P.build_Arg(term3.isEmpty),
                rhs: P.build_contains(P.build_KeyPath(root: item, keyPath: \ClipboardItem.searchIndex), P.build_Arg(term3)))
            let term4Match = P.build_Disjunction(
                lhs: P.build_Arg(term4.isEmpty),
                rhs: P.build_contains(P.build_KeyPath(root: item, keyPath: \ClipboardItem.searchIndex), P.build_Arg(term4)))

            let snippets = P.build_Conjunction(lhs: snippetMatch, rhs: categoryMatch)
            let scope = P.build_Conjunction(
                lhs: P.build_Conjunction(lhs: kindMatch, rhs: collectionMatch),
                rhs: P.build_Conjunction(lhs: pinnedMatch, rhs: snippets))
            let source = P.build_Conjunction(lhs: appMatch, rhs: P.build_Conjunction(lhs: afterMatch, rhs: beforeMatch))
            let text = P.build_Conjunction(
                lhs: P.build_Conjunction(lhs: term1Match, rhs: term2Match),
                rhs: P.build_Conjunction(lhs: term3Match, rhs: term4Match))
            return P.build_Conjunction(lhs: P.build_Conjunction(lhs: scope, rhs: source), rhs: text)
        })
    }

    static func sort(for query: HistoryQuery) -> [SortDescriptor<ClipboardItem>] {
        if query.filter == .pinned {
            return [SortDescriptor(\.pinOrder), SortDescriptor(\.lastCopiedAt, order: .reverse)]
        }
        return [SortDescriptor(\.lastCopiedAt, order: .reverse)]
    }

    /// Most recently copied first.
    func summaries(limit: Int? = nil) throws -> [ClipboardItemSummary] {
        var descriptor = FetchDescriptor<ClipboardItem>(sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)])
        if let limit { descriptor.fetchLimit = limit }
        return try context.fetch(descriptor).map(ClipboardItemSummary.init)
    }

    func summary(id: UUID) throws -> ClipboardItemSummary? {
        try item(withID: id).map(ClipboardItemSummary.init)
    }

    /// The stored pasteboard items of an entry, ready to be written back to a pasteboard.
    func pasteboardItems(for id: UUID) throws -> [[PasteboardRepresentation]] {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        return try pasteboardItems(of: item)
    }

    private func pasteboardItems(of item: ClipboardItem) throws -> [[PasteboardRepresentation]] {
        let grouped = Dictionary(grouping: item.representations, by: \.itemIndex)
        return try grouped.keys.sorted().map { index in
            try grouped[index, default: []].sorted { $0.order < $1.order }.map { representation in
                PasteboardRepresentation(type: representation.typeIdentifier, data: try payload(of: representation))
            }
        }
    }

    /// Thumbnail bytes. Thumbnails are JPEG or PNG made by ClipStack, so an envelope header is unambiguous.
    func thumbnailData(key: String) -> Data? {
        guard let data = try? thumbnails.read(key) else { return nil }
        guard PayloadCipher.isEnvelope(data) else { return data }
        return try? cipher?.open(data)
    }

    func storageUsage() throws -> StorageUsage {
        let pinned = try context.fetchCount(FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.isPinned }))
        return StorageUsage(
            itemCount: try count(),
            pinnedCount: pinned,
            databaseBytes: storeURL.map { StorageLocation(root: $0.deletingLastPathComponent()).databaseSize } ?? 0,
            blobBytes: blobs.totalSize,
            thumbnailBytes: thumbnails.totalSize
        )
    }

    // MARK: Collections

    func collections() throws -> [CollectionSummary] {
        var descriptor = FetchDescriptor<ClipboardCollection>(
            sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)])
        descriptor.relationshipKeyPathsForPrefetching = [\.items]
        return try context.fetch(descriptor).map {
            CollectionSummary(id: $0.id, name: $0.name, order: $0.order, itemCount: $0.items.count)
        }
    }

    @discardableResult
    func createCollection(name: String) throws -> UUID {
        let order = (try context.fetch(FetchDescriptor<ClipboardCollection>()).map(\.order).max() ?? 0) + 1
        let collection = ClipboardCollection(name: Self.cleanName(name), order: order)
        context.insert(collection)
        try context.save()
        return collection.id
    }

    func renameCollection(id: UUID, to name: String) throws {
        guard let collection = try collection(withID: id) else { throw RepositoryError.itemNotFound }
        collection.name = Self.cleanName(name)
        try context.save()
    }

    /// Deletes the collection only. Its items stay in history (and become subject to retention unless pinned).
    func deleteCollection(id: UUID) throws {
        guard let collection = try collection(withID: id) else { return }
        context.delete(collection)
        try context.save()
    }

    func moveCollection(id: UUID, toIndex index: Int) throws {
        var all = try context.fetch(
            FetchDescriptor<ClipboardCollection>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))
        guard let from = all.firstIndex(where: { $0.id == id }) else { return }
        let moved = all.remove(at: from)
        all.insert(moved, at: min(max(index, 0), all.count))
        for (position, collection) in all.enumerated() { collection.order = Double(position + 1) }
        try context.save()
    }

    /// Adds or removes items from a collection.
    func setMembership(itemIDs: [UUID], collectionID: UUID, isMember: Bool) throws {
        guard let collection = try collection(withID: collectionID) else { throw RepositoryError.itemNotFound }
        for id in itemIDs {
            guard let item = try item(withID: id) else { continue }
            let contains = item.collections.contains { $0.id == collectionID }
            if isMember, !contains {
                item.collections.append(collection)
            } else if !isMember, contains {
                item.collections.removeAll { $0.id == collectionID }
            }
        }
        try context.save()
    }

    private func collection(withID id: UUID) throws -> ClipboardCollection? {
        var descriptor = FetchDescriptor<ClipboardCollection>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Collection" : String(trimmed.prefix(80))
    }

    // MARK: Snippets

    /// Saves a snippet written by the user. Snippets are pinned (permanent) and marked as snippets.
    ///
    /// - Parameter replacing: an existing item whose content is replaced (editing); `nil` creates
    ///   a new item, or merges into an existing item with identical content.
    @discardableResult
    func saveSnippet(
        _ record: CaptureRecord, title: String?, category: SnippetCategory = .text, collectionID: UUID?, replacing: UUID?
    ) throws -> UUID {
        let item: ClipboardItem
        if let replacing, let existing = try self.item(withID: replacing) {
            let released = removeRepresentations(of: existing)
            existing.contentHash = record.contentHash
            try apply(record, to: existing)
            existing.lastCopiedAt = record.capturedAt
            try context.save()
            deleteUnreferenced(released)
            item = existing
        } else {
            let id = try upsert(record, duplicateHandling: .moveToTop).id
            guard let created = try self.item(withID: id) else { throw RepositoryError.itemNotFound }
            item = created
        }
        if replacing == nil || item.isSnippet {
            item.isSnippet = true
            item.snippetCategoryRaw = category.rawValue
            // Commands and SQL are code whatever the classifier guessed, so they are monospaced and highlighted.
            if let language = category.language {
                item.kindRaw = ContentKind.code.rawValue
                item.detectedLanguage = language.rawValue
            }
        }
        try setTitle(title, id: item.id)
        if !item.isPinned { try setPinned(true, id: item.id) }
        if let collectionID { try setMembership(itemIDs: [item.id], collectionID: collectionID, isMember: true) }
        try context.save()
        return item.id
    }

    // MARK: Developer tools

    /// The full plain text of a text-based item, or `nil` for images and files.
    func fullText(id: UUID) throws -> String? {
        guard let item = try item(withID: id), item.kind.isTextual else { return nil }
        return ClipboardClassifier.plainText(from: try pasteboardItems(for: id))
    }

    /// Searches the full text of text-based items with a regular expression, most recent first.
    ///
    /// Runs on the repository actor in batches and stops early when the task is cancelled or
    /// `limit` items matched. Matching is case-sensitive unless the pattern's options say otherwise.
    func regexSearch(_ pattern: RegexPattern, limit: Int = 200, maxMatchesPerItem: Int = 20) throws -> RegexSearchResult {
        let textual = ContentKind.allCases.filter(\.isTextual).map(\.rawValue)
        let batchSize = 200
        var offset = 0
        var results: [RegexSearchResult.Hit] = []
        var scanned = 0
        while results.count < limit, !Task.isCancelled {
            var descriptor = FetchDescriptor<ClipboardItem>(
                predicate: #Predicate { textual.contains($0.kindRaw) },
                sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)])
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = batchSize
            let batch = try context.fetch(descriptor)
            if batch.isEmpty { break }
            for item in batch {
                if Task.isCancelled || results.count >= limit { break }
                scanned += 1
                guard let text = try? ClipboardClassifier.plainText(from: pasteboardItems(for: item.id)) else { continue }
                let matches = pattern.matches(in: text, limit: maxMatchesPerItem)
                guard !matches.isEmpty else { continue }
                results.append(
                    RegexSearchResult.Hit(
                        item: ClipboardItemSummary(item), matchCount: matches.count,
                        excerpt: RegexExcerpt.make(text: text, match: matches[0].range)))
            }
            offset += batch.count
        }
        return RegexSearchResult(hits: results, scannedCount: scanned, isTruncated: results.count >= limit)
    }

    // MARK: Text recognition

    /// The next image waiting for text recognition, with its image bytes.
    func nextPendingRecognition() throws -> (id: UUID, imageData: Data)? {
        let image = ContentKind.image.rawValue
        let pending = OCRStatus.pending.rawValue
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.kindRaw == image && $0.ocrStatus == pending },
            sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let item = try context.fetch(descriptor).first else { return nil }
        // An unreadable image is skipped rather than retried forever.
        let data = (try? pasteboardItems(for: item.id))?.flatMap { $0 }
            .first { PasteboardTypes.imageTypes.contains($0.type) }?.data
        guard let data, !data.isEmpty else {
            item.ocrStatus = OCRStatus.skipped.rawValue
            try context.save()
            return try nextPendingRecognition()
        }
        return (item.id, data)
    }

    /// Stores recognised text and makes it searchable. `nil` marks the image as skipped.
    func setRecognizedText(_ text: String?, id: UUID) throws {
        guard let item = try item(withID: id) else { return }
        let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleaned.isEmpty {
            item.recognizedText = nil
            item.ocrStatus = OCRStatus.skipped.rawValue
        } else {
            let capped = String(cleaned.prefix(ClipboardClassifier.searchLimit))
            item.recognizedText = capped
            item.searchText = capped.lowercased()
            Self.updateSearchIndex(item)
            if item.previewText.isEmpty { item.previewText = String(capped.prefix(ClipboardClassifier.previewLimit)) }
            item.ocrStatus = OCRStatus.done.rawValue
        }
        try context.save()
    }

    /// The stored recognised text of an item and whether recognition already ran (`OCRStatus.done`).
    func recognizedText(id: UUID) throws -> (text: String?, isComplete: Bool) {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        let text = item.recognizedText
        // Stored text is capped for search; a capped result is recognised again for copying.
        let complete = item.ocrStatus == OCRStatus.done.rawValue && (text?.count ?? 0) < ClipboardClassifier.searchLimit
        return (text, complete)
    }

    func pendingRecognitionCount() throws -> Int {
        let image = ContentKind.image.rawValue
        let pending = OCRStatus.pending.rawValue
        return try context.fetchCount(
            FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.kindRaw == image && $0.ocrStatus == pending }))
    }

    // MARK: Export and import

    /// A portable copy of history (or only its permanent items), with payloads decrypted.
    /// Items whose stored data can't be read are left out and counted in `unreadable`.
    func exportArchive(
        scope: HistoryArchive.Scope, appVersion: String, now: Date = Date()
    ) throws -> (archive: HistoryArchive, unreadable: Int) {
        var descriptor = FetchDescriptor<ClipboardItem>(sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)])
        descriptor.relationshipKeyPathsForPrefetching = [\.collections, \.representations]
        var items = try context.fetch(descriptor)
        if scope == .permanentOnly { items = items.filter { $0.isPinned || !$0.collections.isEmpty } }
        let collections = try context.fetch(
            FetchDescriptor<ClipboardCollection>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))

        var exported: [HistoryArchive.Item] = []
        var unreadable = 0
        for item in items {
            guard let payloads = try? pasteboardItems(of: item), payloads.contains(where: { !$0.isEmpty }) else {
                unreadable += 1
                continue
            }
            exported.append(
                HistoryArchive.Item(
                    createdAt: item.createdAt, lastCopiedAt: item.lastCopiedAt, copyCount: item.copyCount,
                    sourceBundleID: item.sourceBundleID, sourceAppName: item.sourceAppName,
                    isPinned: item.isPinned, pinOrder: item.pinOrder, customTitle: item.customTitle,
                    snippetCategory: item.isSnippet
                        ? (SnippetCategory(rawValue: item.snippetCategoryRaw) ?? .text).rawValue : nil,
                    recognizedText: item.recognizedText,
                    collectionIDs: item.collections.map(\.id),
                    pasteboardItems: payloads.map { $0.map { HistoryArchive.Representation(type: $0.type, data: $0.data) } }))
        }
        let archive = HistoryArchive(
            exportedAt: now, appVersion: appVersion,
            collections: collections.map { HistoryArchive.Collection(id: $0.id, name: $0.name, order: $0.order) },
            items: exported)
        return (archive, unreadable)
    }

    /// Adds an archive to history without deleting or replacing anything.
    ///
    /// Content is processed like a capture (classification, preview, thumbnail) but without privacy
    /// filters: it was already accepted on the Mac it came from. Items whose content is already here
    /// are merged: they keep their content and gain the archive's pin, title, snippet type, collections
    /// and the later "last copied" date. Collections are matched by identity, then by name. Newly pinned
    /// items are added after existing pins, in their exported order.
    @discardableResult
    func importArchive(_ archive: HistoryArchive, processor: CaptureProcessor = CaptureProcessor()) throws -> ImportSummary {
        var summary = ImportSummary()

        var collections = try context.fetch(
            FetchDescriptor<ClipboardCollection>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))
        var nextOrder = (collections.map(\.order).max() ?? 0) + 1
        var collectionMap: [UUID: ClipboardCollection] = [:]
        for archived in archive.collections.sorted(by: { $0.order < $1.order }) {
            let name = Self.cleanName(archived.name)
            if let match = collections.first(where: { $0.id == archived.id })
                ?? collections.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            {
                collectionMap[archived.id] = match
            } else {
                let created = ClipboardCollection(id: archived.id, name: name, order: nextOrder)
                nextOrder += 1
                context.insert(created)
                collections.append(created)
                collectionMap[archived.id] = created
                summary.collectionsCreated += 1
            }
        }

        let policy = CapturePolicy(
            isPaused: false, excludedBundleIDs: [], detectSensitiveContent: false, maxCaptureBytes: .max,
            duplicateHandling: .moveToTop)
        var touched: [String: ClipboardItem] = [:]
        var newlyPinned: [(order: Double, position: Int, item: ClipboardItem)] = []

        for (position, archived) in archive.items.enumerated() {
            let source =
                archived.sourceBundleID == nil && archived.sourceAppName == nil
                ? nil : SourceApplication(bundleID: archived.sourceBundleID, name: archived.sourceAppName)
            let snapshot = PasteboardSnapshot(
                changeCount: 0,
                items: archived.pasteboardItems.map { $0.map { PasteboardRepresentation(type: $0.type, data: $0.data) } },
                source: source, capturedAt: archived.createdAt)
            guard case .record(let record) = processor.process(snapshot, policy: policy) else {
                summary.skipped += 1
                continue
            }

            let item: ClipboardItem
            if let existing = try touched[record.contentHash] ?? self.item(withHash: record.contentHash) {
                item = existing
                item.createdAt = min(item.createdAt, archived.createdAt)
                item.lastCopiedAt = max(item.lastCopiedAt, archived.lastCopiedAt)
                item.copyCount = max(item.copyCount, archived.copyCount)
                summary.merged += 1
            } else {
                item = ClipboardItem(
                    createdAt: archived.createdAt, contentHash: record.contentHash, kind: record.classification.kind)
                context.insert(item)
                try apply(record, to: item)
                item.lastCopiedAt = max(archived.lastCopiedAt, archived.createdAt)
                item.copyCount = max(archived.copyCount, 1)
                if item.kind == .image, let text = archived.recognizedText?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !text.isEmpty
                {
                    let capped = String(text.prefix(ClipboardClassifier.searchLimit))
                    item.recognizedText = capped
                    item.searchText = capped.lowercased()
                    if item.previewText.isEmpty { item.previewText = String(capped.prefix(ClipboardClassifier.previewLimit)) }
                    item.ocrStatus = OCRStatus.done.rawValue
                }
                summary.inserted += 1
            }
            touched[record.contentHash] = item

            if item.customTitle == nil, let title = archived.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                !title.isEmpty
            {
                item.customTitle = String(title.prefix(200))
                item.titleSearchText = item.customTitle?.lowercased() ?? ""
            }
            Self.updateSearchIndex(item)
            if !item.isSnippet, let raw = archived.snippetCategory {
                let category = SnippetCategory(rawValue: raw) ?? .text
                item.isSnippet = true
                item.snippetCategoryRaw = category.rawValue
                if let language = category.language {
                    item.kindRaw = ContentKind.code.rawValue
                    item.detectedLanguage = language.rawValue
                }
            }
            if archived.isPinned, !item.isPinned {
                item.isPinned = true
                newlyPinned.append((archived.pinOrder ?? .greatestFiniteMagnitude, position, item))
                summary.pinned += 1
            }
            for id in archived.collectionIDs {
                guard let collection = collectionMap[id], !item.collections.contains(where: { $0.id == collection.id })
                else { continue }
                item.collections.append(collection)
            }
            // Bounded memory for large archives: payloads are written as we go.
            if position % 200 == 199 { try context.save() }
        }

        let base = try maxPinOrder() ?? 0
        let ordered = newlyPinned.sorted { ($0.order, $0.position) < ($1.order, $1.position) }
        for (offset, entry) in ordered.enumerated() {
            entry.item.pinOrder = base + Double(offset + 1)
        }
        try context.save()
        return summary
    }

    // MARK: Maintenance

    /// One-off fixes after a schema migration: pin order for V1 pins, source search text for V2 items.
    @discardableResult
    func performMaintenance() throws -> Int {
        var changed = try normalizePinOrder()
        let items = try context.fetch(
            FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.sourceSearchText == "" || $0.searchIndex == "" }))
        for item in items {
            if item.sourceSearchText.isEmpty, item.sourceAppName != nil || item.sourceBundleID != nil {
                item.sourceSearchText = Self.sourceSearchText(name: item.sourceAppName, bundleID: item.sourceBundleID)
            }
            if item.searchIndex.isEmpty { Self.updateSearchIndex(item) }
            changed += 1
        }
        if context.hasChanges { try context.save() }
        return changed
    }

    private static func updateSearchIndex(_ item: ClipboardItem) {
        item.searchIndex = item.titleSearchText.isEmpty ? item.searchText : item.titleSearchText + "\n" + item.searchText
    }

    static func sourceSearchText(name: String?, bundleID: String?) -> String {
        [name, bundleID].compactMap { $0?.lowercased() }.joined(separator: " ")
    }

    // MARK: Detail

    func detail(id: UUID) throws -> ItemDetail? {
        guard let item = try item(withID: id) else { return nil }
        let items = try pasteboardItems(for: id)
        var fullText: String?
        if item.kind.isTextual, let text = ClipboardClassifier.plainText(from: items) {
            fullText = text.count > 200_000 ? String(text.prefix(200_000)) + "\n…" : text
        }
        let fileURLs = items.compactMap { representations in
            representations.first { $0.type == PasteboardTypes.fileURL }.flatMap { ClipboardClassifier.fileURL(from: $0.data) }
        }
        return ItemDetail(
            summary: ClipboardItemSummary(item), fullText: fullText, fileURLs: fileURLs,
            recognizedText: item.recognizedText,
            collectionNames: item.collections.sorted { $0.order < $1.order }.map(\.name))
    }

    /// Full-size image bytes for the preview.
    func imageData(id: UUID) throws -> Data? {
        try pasteboardItems(for: id).flatMap { $0 }.first { PasteboardTypes.imageTypes.contains($0.type) }?.data
    }

    // MARK: Private

    private func item(withID id: UUID) throws -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func pinnedItemsInOrder() throws -> [ClipboardItem] {
        let pinned = try context.fetch(FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.isPinned }))
        return pinned.sorted { lhs, rhs in
            switch (lhs.pinOrder, rhs.pinOrder) {
            case (let left?, let right?): return left == right ? lhs.lastCopiedAt > rhs.lastCopiedAt : left < right
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.lastCopiedAt > rhs.lastCopiedAt
            }
        }
    }

    private func maxPinOrder() throws -> Double? {
        try pinnedItemsInOrder().compactMap(\.pinOrder).max()
    }

    private func item(withHash hash: String) throws -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.contentHash == hash })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Writes payloads and metadata of `record` onto `item`. The caller saves.
    private func apply(_ record: CaptureRecord, to item: ClipboardItem) throws {
        let classification = record.classification
        var totalBytes = 0

        for (itemIndex, representations) in record.items.enumerated() {
            for (order, representation) in representations.enumerated() {
                let size = representation.data.count
                let payload = try storePayload(representation.data)
                let stored = ClipboardRepresentation(
                    itemIndex: itemIndex, order: order, typeIdentifier: representation.type,
                    byteCount: size, inlineData: payload.inline, blobKey: payload.blobKey, isSealed: payload.sealed)
                context.insert(stored)
                item.representations.append(stored)
                totalBytes += size
            }
        }

        item.thumbnailKey = nil
        item.thumbnailSealed = false
        if let thumbnail = record.thumbnail {
            (item.thumbnailKey, item.thumbnailSealed) = try storeThumbnail(thumbnail)
            totalBytes += thumbnail.count
        }

        item.kindRaw = classification.kind.rawValue
        item.previewText = classification.previewText
        item.searchText = classification.searchText
        Self.updateSearchIndex(item)
        item.sourceBundleID = record.source?.bundleID
        item.sourceAppName = record.source?.name
        item.sourceSearchText = Self.sourceSearchText(name: record.source?.name, bundleID: record.source?.bundleID)
        if classification.kind == .image {
            // New image content: recognise its text again (the scheduler picks pending items up).
            item.ocrStatus = OCRStatus.pending.rawValue
            item.recognizedText = nil
        } else {
            item.ocrStatus = OCRStatus.done.rawValue
            item.recognizedText = nil
        }
        item.totalBytes = totalBytes
        item.imageWidth = classification.imageWidth
        item.imageHeight = classification.imageHeight
        item.fileCount = classification.fileURLs.count
        item.fileNames = classification.fileNames
        item.urlHost = classification.urlHost
        item.detectedLanguage = classification.detectedLanguage
        item.hasRichText = classification.hasRichText
    }

    /// Asks for the store to be compacted before it is next opened (see `StoreCompactor`).
    private func requestCompaction() {
        guard let storeURL else { return }
        StoreCompactor.requestCompaction(storeURL: storeURL)
    }

    // MARK: Payload encryption

    /// Stores one payload inline or as a blob, encrypted when a key is available.
    private func storePayload(_ data: Data) throws -> (inline: Data?, blobKey: String?, sealed: Bool) {
        guard let cipher else {
            return data.count > inlineThreshold ? (nil, try blobs.write(data), false) : (data, nil, false)
        }
        let sealed = try cipher.seal(data)
        guard data.count > inlineThreshold else { return (sealed, nil, true) }
        let key = cipher.blobKey(for: data)
        try blobs.write(sealed, key: key)
        return (nil, key, true)
    }

    private func storeThumbnail(_ data: Data) throws -> (key: String, sealed: Bool) {
        guard let cipher else { return (try thumbnails.write(data), false) }
        let key = cipher.blobKey(for: data)
        try thumbnails.write(try cipher.seal(data), key: key)
        return (key, true)
    }

    /// The plain bytes of a stored representation.
    private func payload(of representation: ClipboardRepresentation) throws -> Data {
        let raw: Data
        if let inline = representation.inlineData {
            raw = inline
        } else if let key = representation.blobKey {
            do {
                raw = try blobs.read(key)
            } catch {
                throw PayloadError.missing
            }
        } else {
            return Data()
        }
        guard representation.isSealed else { return raw }
        guard let cipher else { throw PayloadError.keyUnavailable }
        do {
            return try cipher.open(raw)
        } catch {
            throw PayloadError.damaged
        }
    }

    /// Whether every payload and the thumbnail of an item are stored as encrypted envelopes
    /// (checks the stored bytes, not only the flags). For diagnostics and tests.
    func isStoredEncrypted(id: UUID) throws -> Bool {
        guard let item = try item(withID: id) else { throw RepositoryError.itemNotFound }
        for representation in item.representations {
            let raw = representation.inlineData ?? representation.blobKey.flatMap { try? blobs.read($0) }
            guard representation.isSealed, let raw, PayloadCipher.isEnvelope(raw) else { return false }
        }
        if let key = item.thumbnailKey {
            guard item.thumbnailSealed, let data = try? thumbnails.read(key), PayloadCipher.isEnvelope(data) else {
                return false
            }
        }
        return true
    }

    /// Payloads stored before encryption (or while no key was available) that are still plain.
    func pendingEncryptionCount() throws -> Int {
        let representations = try context.fetchCount(
            FetchDescriptor<ClipboardRepresentation>(predicate: #Predicate { $0.isSealed == false }))
        let thumbnails = try context.fetchCount(
            FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.thumbnailKey != nil && $0.thumbnailSealed == false }))
        return representations + thumbnails
    }

    /// Encrypts payloads and thumbnails that are still plain, in batches (after migrating to V5).
    /// Old plain blob files are deleted once nothing references them. Returns the number encrypted.
    @discardableResult
    func encryptPendingPayloads(batchSize: Int = 100) throws -> Int {
        guard cipher != nil else { return 0 }
        var total = 0
        while !Task.isCancelled {
            var descriptor = FetchDescriptor<ClipboardRepresentation>(predicate: #Predicate { $0.isSealed == false })
            descriptor.fetchLimit = batchSize
            let batch = try context.fetch(descriptor)
            if batch.isEmpty { break }
            var released = FileKeys()
            for representation in batch {
                let data: Data
                if let inline = representation.inlineData {
                    data = inline
                } else if let key = representation.blobKey, let stored = try? blobs.read(key) {
                    data = stored
                    released.blobs.insert(key)
                } else {
                    // Nothing readable to encrypt (empty, or the file is already gone).
                    representation.isSealed = true
                    continue
                }
                let stored = try storePayload(data)
                representation.inlineData = stored.inline
                representation.blobKey = stored.blobKey
                representation.isSealed = true
                total += 1
            }
            try context.save()
            deleteUnreferenced(released)
        }
        while !Task.isCancelled {
            var descriptor = FetchDescriptor<ClipboardItem>(
                predicate: #Predicate { $0.thumbnailKey != nil && $0.thumbnailSealed == false })
            descriptor.fetchLimit = batchSize
            let batch = try context.fetch(descriptor)
            if batch.isEmpty { break }
            var released = FileKeys()
            for item in batch {
                guard let key = item.thumbnailKey, let data = try? thumbnails.read(key) else {
                    item.thumbnailKey = nil
                    continue
                }
                if PayloadCipher.isEnvelope(data) {
                    item.thumbnailSealed = true
                    continue
                }
                (item.thumbnailKey, item.thumbnailSealed) = try storeThumbnail(data)
                released.thumbnails.insert(key)
                total += 1
            }
            try context.save()
            deleteUnreferenced(released)
        }
        if total > 0, let storeURL {
            // Plain copies may remain in free database pages until the file is compacted at next launch.
            StoreCompactor.requestCompaction(storeURL: storeURL)
        }
        return total
    }

    private struct FileKeys {
        var blobs: Set<String> = []
        var thumbnails: Set<String> = []

        mutating func formUnion(_ other: FileKeys) {
            blobs.formUnion(other.blobs)
            thumbnails.formUnion(other.thumbnails)
        }
    }

    /// Deletes an item's representations and returns the file keys they referenced.
    private func removeRepresentations(of item: ClipboardItem) -> FileKeys {
        var keys = FileKeys()
        for representation in item.representations {
            if let key = representation.blobKey { keys.blobs.insert(key) }
            context.delete(representation)
        }
        item.representations.removeAll()
        if let thumbnail = item.thumbnailKey { keys.thumbnails.insert(thumbnail) }
        return keys
    }

    private func delete(_ items: [ClipboardItem]) throws {
        guard !items.isEmpty else { return }
        var keys = FileKeys()
        for item in items {
            keys.formUnion(removeRepresentations(of: item))
            context.delete(item)
        }
        try context.save()
        deleteUnreferenced(keys)
    }

    /// Deletes files whose keys are no longer referenced after a save.
    private func deleteUnreferenced(_ keys: FileKeys) {
        for key in keys.blobs {
            let optionalKey: String? = key
            let descriptor = FetchDescriptor<ClipboardRepresentation>(predicate: #Predicate { $0.blobKey == optionalKey })
            if (try? context.fetchCount(descriptor)) == 0 { blobs.delete(key) }
        }
        for key in keys.thumbnails {
            let optionalKey: String? = key
            let descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.thumbnailKey == optionalKey })
            if (try? context.fetchCount(descriptor)) == 0 { thumbnails.delete(key) }
        }
    }
}
