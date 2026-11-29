import AppKit
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@testable import ClipStack

enum Fixtures {
    static func text(_ string: String) -> [[PasteboardRepresentation]] {
        [[PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(string.utf8))]]
    }

    static func richText(_ string: String) -> [[PasteboardRepresentation]] {
        let rtf = "{\\rtf1\\ansi {\\b \(string)}}"
        return [
            [
                PasteboardRepresentation(type: PasteboardTypes.plainText, data: Data(string.utf8)),
                PasteboardRepresentation(type: PasteboardTypes.rtf, data: Data(rtf.utf8)),
                PasteboardRepresentation(type: PasteboardTypes.html, data: Data("<b>\(string)</b>".utf8)),
            ]
        ]
    }

    static func files(_ paths: [String]) -> [[PasteboardRepresentation]] {
        paths.map { path in
            [PasteboardRepresentation(type: PasteboardTypes.fileURL, data: URL(fileURLWithPath: path).dataRepresentation)]
        }
    }

    static func image(width: Int = 64, height: Int = 32, type: UTType = .png, seed: CGFloat = 0.3) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: seed, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// A white image with black text, for text-recognition tests.
    static func textImage(_ text: String, width: Int = 1_000, height: Int = 240) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 56, weight: .semibold), .foregroundColor: NSColor.black,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = CGPoint(x: 40, y: 90)
        CTLineDraw(line, context)
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func snapshot(
        _ items: [[PasteboardRepresentation]], at date: Date = Date(), source: SourceApplication? = nil
    )
        -> PasteboardSnapshot
    {
        PasteboardSnapshot(changeCount: 1, items: items, source: source, capturedAt: date)
    }

    static func record(
        _ items: [[PasteboardRepresentation]], at date: Date = Date(), policy: CapturePolicy = .testDefault
    )
        -> CaptureRecord
    {
        guard case .record(let record) = CaptureProcessor().process(snapshot(items, at: date), policy: policy) else {
            fatalError("Fixture did not produce a record")
        }
        return record
    }

    static func textRecord(_ string: String, at date: Date = Date()) -> CaptureRecord {
        record(text(string), at: date)
    }

    static func record(
        _ items: [[PasteboardRepresentation]], at date: Date = Date(), source: SourceApplication?
    ) -> CaptureRecord {
        guard
            case .record(let record) = CaptureProcessor().process(snapshot(items, at: date, source: source), policy: .testDefault)
        else { fatalError("Fixture did not produce a record") }
        return record
    }
}

extension CapturePolicy {
    static let testDefault = CapturePolicy(
        isPaused: false, excludedBundleIDs: ["com.example.excluded"], detectSensitiveContent: true,
        maxCaptureBytes: 10 * 1024 * 1024, duplicateHandling: .moveToTop)
}

/// A repository backed by a temporary directory, removed by `tearDown()`.
final class TemporaryStorage {
    let location: StorageLocation

    init() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ClipStackTests-\(UUID().uuidString)")
        location = StorageLocation(root: root)
        try location.prepare()
    }

    /// The master key used by `makeRepository()`, the same for every repository of this storage
    /// (like the Keychain key in the app), so data survives reopening.
    let key = PayloadCipher.randomKey()

    /// A repository over this storage. Payloads are encrypted unless `encrypted` is false, so the whole
    /// suite exercises the encrypted path; `key` overrides the storage's key (wrong-key tests).
    func makeRepository(
        inlineThreshold: Int = ClipboardRepository.defaultInlineThreshold, encrypted: Bool = true, key: SymmetricKey? = nil
    ) throws -> ClipboardRepository {
        ClipboardRepository(
            container: try ModelContainerFactory.makeContainer(at: location.storeURL),
            blobs: try BlobStore(directory: location.blobsDirectory),
            thumbnails: try BlobStore(directory: location.thumbnailsDirectory),
            storeURL: location.storeURL,
            inlineThreshold: inlineThreshold,
            cipher: encrypted ? PayloadCipher(masterKey: key ?? self.key) : nil)
    }

    func tearDown() {
        try? FileManager.default.removeItem(at: location.root)
    }
}
