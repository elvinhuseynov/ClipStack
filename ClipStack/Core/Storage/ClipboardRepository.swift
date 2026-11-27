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

    private lazy var context: ModelContext = {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }()

    init(
        container: ModelContainer, blobs: BlobStore, thumbnails: BlobStore, storeURL: URL?,
        inlineThreshold: Int = ClipboardRepository.defaultInlineThreshold
    ) {
        self.container = container
        self.blobs = blobs
        self.thumbnails = thumbnails
        self.storeURL = storeURL
        self.inlineThreshold = inlineThreshold
    }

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

    func delete(id: UUID) throws {
        guard let item = try item(withID: id) else { return }
        try delete([item])
    }

    /// Deletes history. With `keepPinned`, pinned items survive.
    @discardableResult
    func deleteAll(keepPinned: Bool) throws -> Int {
        var descriptor = FetchDescriptor<ClipboardItem>()
        if keepPinned {
            descriptor.predicate = #Predicate { !$0.isPinned }
        }
        let items = try context.fetch(descriptor)
        try delete(items)
        if !keepPinned {
            blobs.removeAll()
            thumbnails.removeAll()
        }
        return items.count
    }

    /// Applies a retention policy. Returns the number of deleted items.
    @discardableResult
    func enforceRetention(_ policy: RetentionPolicy, now: Date = Date()) throws -> Int {
        let items = try context.fetch(FetchDescriptor<ClipboardItem>())
        let candidates = items.map {
            RetentionPlanner.Candidate(id: $0.id, lastCopiedAt: $0.lastCopiedAt, totalBytes: $0.totalBytes, isPinned: $0.isPinned)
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
        var descriptor = FetchDescriptor<ClipboardItem>(predicate: Self.predicate(for: query), sortBy: Self.sort(for: query))
        descriptor.fetchOffset = max(offset, 0)
        descriptor.fetchLimit = limit
        return try context.fetch(descriptor).map(ClipboardItemSummary.init)
    }

    func count(matching query: HistoryQuery) throws -> Int {
        try context.fetchCount(FetchDescriptor<ClipboardItem>(predicate: Self.predicate(for: query)))
    }

    func pinnedSummaries(limit: Int = 100) throws -> [ClipboardItemSummary] {
        try items(matching: .pinned, limit: limit)
    }

    static func predicate(for query: HistoryQuery) -> Predicate<ClipboardItem> {
        let kinds = query.filter.kindRawValues
        let anyKind = kinds.isEmpty
        let firstKind = kinds.first ?? ""
        let secondKind = kinds.count > 1 ? kinds[1] : firstKind
        let pinnedOnly = query.filter == .pinned
        let term = query.normalizedSearch
        let noTerm = term.isEmpty
        return #Predicate<ClipboardItem> { item in
            (anyKind || item.kindRaw == firstKind || item.kindRaw == secondKind)
                && (!pinnedOnly || item.isPinned)
                && (noTerm || item.searchText.contains(term) || item.titleSearchText.contains(term))
        }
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
        let grouped = Dictionary(grouping: item.representations, by: \.itemIndex)
        return try grouped.keys.sorted().map { index in
            try grouped[index, default: []].sorted { $0.order < $1.order }.map { representation in
                let data: Data
                if let inline = representation.inlineData {
                    data = inline
                } else if let key = representation.blobKey {
                    data = try blobs.read(key)
                } else {
                    data = Data()
                }
                return PasteboardRepresentation(type: representation.typeIdentifier, data: data)
            }
        }
    }

    func thumbnailData(key: String) -> Data? {
        try? thumbnails.read(key)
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
                var inlineData: Data?
                var blobKey: String?
                if size > inlineThreshold {
                    blobKey = try blobs.write(representation.data)
                } else {
                    inlineData = representation.data
                }
                let stored = ClipboardRepresentation(
                    itemIndex: itemIndex, order: order, typeIdentifier: representation.type,
                    byteCount: size, inlineData: inlineData, blobKey: blobKey)
                context.insert(stored)
                item.representations.append(stored)
                totalBytes += size
            }
        }

        item.thumbnailKey = nil
        if let thumbnail = record.thumbnail {
            item.thumbnailKey = try thumbnails.write(thumbnail)
            totalBytes += thumbnail.count
        }

        item.kindRaw = classification.kind.rawValue
        item.previewText = classification.previewText
        item.searchText = classification.searchText
        item.sourceBundleID = record.source?.bundleID
        item.sourceAppName = record.source?.name
        item.totalBytes = totalBytes
        item.imageWidth = classification.imageWidth
        item.imageHeight = classification.imageHeight
        item.fileCount = classification.fileURLs.count
        item.fileNames = classification.fileNames
        item.urlHost = classification.urlHost
        item.detectedLanguage = classification.detectedLanguage
        item.hasRichText = classification.hasRichText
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
