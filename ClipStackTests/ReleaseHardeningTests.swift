import CryptoKit
import SwiftData
import UniformTypeIdentifiers
import XCTest

@testable import ClipStack

final class PayloadCipherTests: XCTestCase {
    private let cipher = PayloadCipher(masterKey: PayloadCipher.randomKey())

    func testRoundTripAndEnvelopeFormat() throws {
        for size in [0, 1, 100, 5_000, 300_000] {
            let data = Data((0..<size).map { UInt8($0 % 251) })
            let sealed = try cipher.seal(data)
            XCTAssertTrue(PayloadCipher.isEnvelope(sealed))
            XCTAssertEqual(try cipher.open(sealed), data, "size \(size)")
        }
        let a = try cipher.seal(Data("same".utf8))
        let b = try cipher.seal(Data("same".utf8))
        XCTAssertNotEqual(a, b, "A fresh nonce every time")
    }

    func testCompressionOnlyWhenItHelps() throws {
        let text = Data(String(repeating: "clipboard history ", count: 2_000).utf8)
        let sealedText = try cipher.seal(text)
        XCTAssertLessThan(sealedText.count, text.count / 10, "Repetitive text compresses")
        XCTAssertEqual(sealedText[sealedText.startIndex + 5] & 1, 1, "Compressed flag set")

        var random = Data(count: 50_000)
        random.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, 50_000, $0.baseAddress!) }
        let sealedRandom = try cipher.seal(random)
        XCTAssertEqual(sealedRandom[sealedRandom.startIndex + 5] & 1, 0, "Incompressible data is not compressed")
        XCTAssertEqual(sealedRandom.count, random.count + 6 + 28)
    }

    func testTamperingAndWrongKeysAreDetected() throws {
        let sealed = try cipher.seal(Data(String(repeating: "secret ", count: 500).utf8))
        var flipped = sealed
        flipped[flipped.startIndex + 40] ^= 0x01
        XCTAssertThrowsError(try cipher.open(flipped)) { XCTAssertEqual($0 as? PayloadCipher.CipherError, .authenticationFailed) }

        var flagChanged = sealed
        flagChanged[flagChanged.startIndex + 5] ^= 0x01
        XCTAssertThrowsError(try cipher.open(flagChanged), "The header is authenticated")

        let other = PayloadCipher(masterKey: PayloadCipher.randomKey())
        XCTAssertThrowsError(try other.open(sealed)) { XCTAssertEqual($0 as? PayloadCipher.CipherError, .authenticationFailed) }
        XCTAssertThrowsError(try cipher.open(Data("plain text".utf8))) {
            XCTAssertEqual($0 as? PayloadCipher.CipherError, .invalidFormat)
        }
        XCTAssertThrowsError(try cipher.open(sealed.prefix(20)))
    }

    func testBlobNamesAreKeyedAndStable() {
        let data = Data("file contents".utf8)
        let name = cipher.blobKey(for: data)
        XCTAssertTrue(BlobStore.isValidKey(name))
        XCTAssertEqual(name, cipher.blobKey(for: data))
        XCTAssertNotEqual(name, ContentHasher.sha256Hex(data), "Names do not reveal the content hash")
        XCTAssertNotEqual(name, PayloadCipher(masterKey: PayloadCipher.randomKey()).blobKey(for: data))
    }

    func testKeychainStoreCreatesReadsAndDeletes() throws {
        let store = KeychainKeyStore(service: "app.clipstack.tests.\(UUID().uuidString)", account: "test")
        defer { store.deleteKey() }
        let first = try store.loadOrCreateKey()
        let second = try store.loadOrCreateKey()
        XCTAssertEqual(first.withUnsafeBytes { Data($0) }, second.withUnsafeBytes { Data($0) })
        XCTAssertEqual(first.bitCount, 256)
        store.deleteKey()
        let third = try store.loadOrCreateKey()
        XCTAssertNotEqual(first.withUnsafeBytes { Data($0) }, third.withUnsafeBytes { Data($0) })
    }

    @MainActor
    func testLoadCipherReportsUnavailableKeys() {
        struct FailingStore: StorageKeyProviding {
            func loadOrCreateKey() throws -> SymmetricKey { throw KeychainKeyStore.KeyStoreError.unavailable(-25308) }
        }
        let (cipher, status) = AppEnvironment.loadCipher(from: FailingStore())
        XCTAssertNil(cipher)
        guard case .unavailable(let reason) = status else { return XCTFail("Expected unavailable") }
        XCTAssertTrue(reason.contains("-25308"))
        XCTAssertEqual(AppEnvironment.loadCipher(from: InMemoryKeyStore()).1, .enabled)
    }
}

final class EncryptedStorageTests: XCTestCase {
    private var storage: TemporaryStorage!

    override func setUp() async throws {
        storage = try TemporaryStorage()
    }

    override func tearDown() async throws {
        storage.tearDown()
    }

    private static let marker = "PLAINTEXT-MARKER-7f3a"

    /// Every file under `directory` must not contain `marker`.
    private func assertNoPlaintext(in directory: URL, file: StaticString = #filePath, line: UInt = #line) {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        let needle = Data(Self.marker.utf8)
        while let url = enumerator?.nextObject() as? URL {
            guard let data = try? Data(contentsOf: url) else { continue }
            XCTAssertNil(data.range(of: needle), "Plain content in \(url.lastPathComponent)", file: file, line: line)
        }
    }

    private func largeText() -> String {
        Self.marker + "\n" + String(repeating: "some long clipboard text line\n", count: 8_000)
    }

    func testPayloadsAndThumbnailsAreEncryptedOnDisk() async throws {
        let repository = try storage.makeRepository()
        let small = try await repository.upsert(Fixtures.textRecord(Self.marker + " short"), duplicateHandling: .moveToTop).id
        let large = try await repository.upsert(Fixtures.textRecord(largeText()), duplicateHandling: .moveToTop).id
        let image = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(width: 800, height: 400))]]
            ),
            duplicateHandling: .moveToTop
        ).id

        for id in [small, large, image] {
            let encrypted = try await repository.isStoredEncrypted(id: id)
            XCTAssertTrue(encrypted)
        }
        assertNoPlaintext(in: storage.location.blobsDirectory)
        let restored = try await repository.pasteboardItems(for: large)
        XCTAssertEqual(ClipboardClassifier.plainText(from: restored), largeText())
        let summary = try await repository.summary(id: image)
        let thumbnail = await repository.thumbnailData(key: try XCTUnwrap(summary?.thumbnailKey))
        XCTAssertNotNil(thumbnail.flatMap { NSImage(data: $0) }, "Thumbnails decrypt for display")
    }

    func testTIFFImagesAreStoredCompressed() async throws {
        let repository = try storage.makeRepository()
        // A screenshot-like image (text on a light background) as uncompressed TIFF, as many apps copy it.
        let screenshot = try XCTUnwrap(NSImage(data: Fixtures.textImage("Quarterly revenue up 24%", width: 1_600, height: 900)))
        let tiff = try XCTUnwrap(screenshot.tiffRepresentation)
        _ = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.tiff, data: tiff)]]), duplicateHandling: .moveToTop)
        let usage = try await repository.storageUsage()
        print("PERF image storage: TIFF \(tiff.count) bytes stored as \(usage.blobBytes) bytes on disk")
        XCTAssertLessThan(usage.blobBytes, tiff.count / 4, "Uncompressed TIFF shrinks a lot")
    }

    func testReopeningWithTheSameKeyWorksAndAnotherKeyFailsGracefully() async throws {
        let id: UUID
        do {
            let repository = try storage.makeRepository()
            id = try await repository.upsert(Fixtures.textRecord(largeText()), duplicateHandling: .moveToTop).id
        }
        let reopened = try storage.makeRepository()
        let text = try await reopened.fullText(id: id)
        XCTAssertEqual(text, largeText(), "History survives a restart")

        let wrongKey = try storage.makeRepository(key: PayloadCipher.randomKey())
        do {
            _ = try await wrongKey.pasteboardItems(for: id)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? ClipboardRepository.PayloadError, .damaged)
        }
        let summary = try await wrongKey.summary(id: id)
        XCTAssertNotNil(summary, "Metadata stays usable: the item can still be found and deleted")
        let found = try await wrongKey.count(matching: HistoryQuery(search: "plaintext-marker"))
        XCTAssertEqual(found, 1)
        try await wrongKey.delete(id: id)

        let noKey = try storage.makeRepository(encrypted: false)
        let other = try await storage.makeRepository().upsert(Fixtures.textRecord("x"), duplicateHandling: .moveToTop).id
        do {
            _ = try await noKey.pasteboardItems(for: other)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? ClipboardRepository.PayloadError, .keyUnavailable)
        }
    }

    func testExistingPlainHistoryIsEncryptedAndCompacted() async throws {
        let plainIDs: [UUID]
        do {
            let plain = try storage.makeRepository(encrypted: false)
            let base = Date().addingTimeInterval(-600)
            var ids: [UUID] = []
            ids.append(
                try await plain.upsert(Fixtures.textRecord(Self.marker + " one", at: base), duplicateHandling: .moveToTop).id)
            ids.append(
                try await plain.upsert(
                    Fixtures.textRecord(largeText(), at: base.addingTimeInterval(1)), duplicateHandling: .moveToTop
                ).id)
            ids.append(
                try await plain.upsert(
                    Fixtures.record(
                        [[PasteboardRepresentation(type: PasteboardTypes.png, data: Fixtures.image(width: 600, height: 300))]],
                        at: base.addingTimeInterval(2)),
                    duplicateHandling: .moveToTop
                ).id)
            plainIDs = ids
            let encrypted = try await plain.isStoredEncrypted(id: ids[1])
            XCTAssertFalse(encrypted)
        }

        let repository = try storage.makeRepository()
        let pending = try await repository.pendingEncryptionCount()
        XCTAssertEqual(pending, 4, "Three payloads and one thumbnail")
        let encrypted = try await repository.encryptPendingPayloads(batchSize: 2)
        XCTAssertEqual(encrypted, 4)
        let remaining = try await repository.pendingEncryptionCount()
        XCTAssertEqual(remaining, 0)
        for id in plainIDs {
            let isEncrypted = try await repository.isStoredEncrypted(id: id)
            XCTAssertTrue(isEncrypted)
        }
        let text = try await repository.fullText(id: plainIDs[1])
        XCTAssertEqual(text, largeText())
        assertNoPlaintext(in: storage.location.blobsDirectory)
        let orphans = try await repository.sweepOrphanedFiles()
        XCTAssertEqual(orphans, 0, "Old plain files were already deleted")

        // Compaction runs before the store is opened again, and the data is intact afterwards.
        XCTAssertTrue(StoreCompactor.isCompactionRequested(storeURL: storage.location.storeURL))
        let (container, status) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: storage.location.storeURL)
        XCTAssertEqual(status, .normal)
        XCTAssertFalse(StoreCompactor.isCompactionRequested(storeURL: storage.location.storeURL))
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ClipboardItem>()), 3)
    }

    func testCompactionRemovesDeletedContentFromTheDatabaseFile() async throws {
        do {
            let plain = try storage.makeRepository(encrypted: false)
            let id = try await plain.upsert(
                Fixtures.textRecord(Self.marker + String(repeating: " filler", count: 2_000)), duplicateHandling: .moveToTop
            ).id
            try await plain.delete(id: id)
        }
        XCTAssertTrue(StoreCompactor.compact(storeURL: storage.location.storeURL))
        let fileManager = FileManager.default
        for suffix in ["", "-wal"] {
            let path = storage.location.storeURL.path + suffix
            guard fileManager.fileExists(atPath: path), let data = fileManager.contents(atPath: path) else { continue }
            XCTAssertNil(data.range(of: Data(Self.marker.utf8)), "Deleted text left in History.store\(suffix)")
        }
    }

    func testDeletedItemsLeaveNoTextAfterCompaction() async throws {
        let needle = Data(Self.marker.utf8)
        do {
            let repository = try storage.makeRepository()
            let id = try await repository.upsert(
                Fixtures.textRecord(Self.marker + " deleted with ⌘⌫"), duplicateHandling: .moveToTop
            ).id
            _ = try await repository.upsert(Fixtures.textRecord("kept"), duplicateHandling: .moveToTop)
            try await repository.delete(id: id)
            XCTAssertTrue(StoreCompactor.isCompactionRequested(storeURL: storage.location.storeURL))

            _ = try await repository.upsert(
                Fixtures.textRecord(Self.marker + " removed by Clear History"), duplicateHandling: .moveToTop)
            try await repository.deleteAll(keepPermanent: true)
        }
        // The next launch compacts before opening the store.
        let (container, _) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: storage.location.storeURL)
        for suffix in ["", "-wal"] {
            let path = storage.location.storeURL.path + suffix
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            XCTAssertNil(data.range(of: needle), "Deleted text left in History.store\(suffix)")
        }
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<ClipboardItem>()), 0)
    }

    func testDamagedAndMissingFilesAreReportedNotFatal() async throws {
        let repository = try storage.makeRepository()
        let id = try await repository.upsert(Fixtures.textRecord(largeText()), duplicateHandling: .moveToTop).id
        let files = try FileManager.default.subpathsOfDirectory(atPath: storage.location.blobsDirectory.path)
            .filter { BlobStore.isValidKey(($0 as NSString).lastPathComponent) }
        let blob = storage.location.blobsDirectory.appending(path: try XCTUnwrap(files.first))

        var bytes = try Data(contentsOf: blob)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: blob)
        do {
            _ = try await repository.pasteboardItems(for: id)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? ClipboardRepository.PayloadError, .damaged)
            XCTAssertEqual(DiagnosticsCenter.describe(error), "Stored data is damaged or was encrypted with another key")
        }
        do {
            _ = try await repository.detail(id: id)
            XCTFail("Expected an error")
        } catch {}

        try FileManager.default.removeItem(at: blob)
        do {
            _ = try await repository.pasteboardItems(for: id)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? ClipboardRepository.PayloadError, .missing)
        }
        try await repository.delete(id: id)
        let count = try await repository.count()
        XCTAssertEqual(count, 0, "A damaged item can still be deleted")
    }

    func testUnreadableImagesAreSkippedByTextRecognition() async throws {
        let repository = try storage.makeRepository(inlineThreshold: 16)
        let image = Fixtures.image(width: 300, height: 200)
        _ = try await repository.upsert(
            Fixtures.record([[PasteboardRepresentation(type: PasteboardTypes.png, data: image)]]), duplicateHandling: .moveToTop)
        for file in try FileManager.default.subpathsOfDirectory(atPath: storage.location.blobsDirectory.path) {
            let url = storage.location.blobsDirectory.appending(path: file)
            if BlobStore.isValidKey(url.lastPathComponent) { try Data("garbage".utf8).write(to: url) }
        }
        let next = try await repository.nextPendingRecognition()
        XCTAssertNil(next)
        let pending = try await repository.pendingRecognitionCount()
        XCTAssertEqual(pending, 0, "Marked as skipped, not retried forever")
    }
}

final class StoreRecoveryTests: XCTestCase {
    func testTruncatedStoreIsRecoveredOrOpened() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        do {
            let repository = try storage.makeRepository()
            _ = try await repository.insertBatch((0..<200).map { Fixtures.textRecord("item \($0)") })
        }
        let url = storage.location.storeURL
        StoreCompactor.compact(storeURL: url)  // move everything from the WAL into the main file
        let data = try Data(contentsOf: url)
        try data.prefix(data.count / 3).write(to: url)

        let (container, status) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: url)
        // Either SQLite opens what is left or the file is moved aside; the app always gets a usable store.
        _ = try ModelContext(container).fetchCount(FetchDescriptor<ClipboardItem>())
        if case .recovered(let backup) = status {
            XCTAssertTrue(FileManager.default.fileExists(atPath: storage.location.root.appending(path: backup).path))
        }
    }

    func testGarbageWriteAheadLogDoesNotPreventStartup() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        do {
            let repository = try storage.makeRepository()
            _ = try await repository.upsert(Fixtures.textRecord("kept"), duplicateHandling: .moveToTop)
        }
        StoreCompactor.compact(storeURL: storage.location.storeURL)
        try Data(repeating: 0xAB, count: 8_192).write(to: URL(fileURLWithPath: storage.location.storeURL.path + "-wal"))
        let (container, _) = try ModelContainerFactory.makeContainerRecoveringIfNeeded(at: storage.location.storeURL)
        XCTAssertNoThrow(try ModelContext(container).fetchCount(FetchDescriptor<ClipboardItem>()))
    }

    func testV4StoreMigratesToV5AndIsEncrypted() async throws {
        let storage = try TemporaryStorage()
        defer { storage.tearDown() }
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: SchemaV4.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: storage.location.storeURL, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            let item = SchemaV4.ClipboardItem(id: id, createdAt: Date(), contentHash: "text:v4", kind: .code)
            item.previewText = "ls -la"
            item.searchText = "ls -la"
            item.searchIndex = "ls -la"
            item.isSnippet = true
            item.snippetCategoryRaw = SnippetCategory.command.rawValue
            let representation = SchemaV4.ClipboardRepresentation(
                itemIndex: 0, order: 0, typeIdentifier: PasteboardTypes.plainText, byteCount: 6, inlineData: Data("ls -la".utf8),
                blobKey: nil)
            context.insert(item)
            context.insert(representation)
            item.representations = [representation]
            try context.save()
        }

        let repository = try storage.makeRepository()
        let pending = try await repository.pendingEncryptionCount()
        XCTAssertEqual(pending, 1, "Migrated payloads start unencrypted")
        try await repository.encryptPendingPayloads()
        let encrypted = try await repository.isStoredEncrypted(id: id)
        XCTAssertTrue(encrypted)
        let text = try await repository.fullText(id: id)
        XCTAssertEqual(text, "ls -la")
        let summary = try await repository.summary(id: id)
        XCTAssertEqual(summary?.snippetCategory, .command)
    }
}

@MainActor
final class PowerEventsTests: XCTestCase {
    func testSleepAndWakeCallbacks() {
        let center = NotificationCenter()
        let events = PowerEvents(center: center)
        var log: [String] = []
        events.onSleep = { log.append("sleep") }
        events.onWake = { log.append("wake") }
        events.start()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertTrue(events.isAsleep)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(events.isAsleep)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(log, ["sleep", "wake", "wake"], "Repeated sleep is ignored; every wake resumes")
        events.stop()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(log.count, 3, "No callbacks after stop")
    }

    func testMonitorStopsForSleepAndCatchesUpOnWake() {
        let pasteboard = MockPasteboard()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, policy: { .testDefault }, frontmostApplication: { nil })
        var captured = 0
        monitor.onSnapshot = { _ in captured += 1 }
        monitor.start(interval: 60)
        XCTAssertTrue(monitor.isRunning)
        monitor.stop()  // what prepareForSleep does
        pasteboard.simulateCopy(text: "copied on another device while asleep")
        XCTAssertEqual(captured, 0)
        monitor.start(interval: 60)  // what resumeAfterWake does
        monitor.poll()
        XCTAssertEqual(captured, 1, "The change made during sleep is captured right after wake")
        monitor.stop()
    }
}
