import CoreGraphics
import Foundation
import ImageIO
import Vision

/// On-device text recognition (Vision). No network access; models ship with macOS.
enum TextRecognizer {
    /// Images are downscaled to this size first: recognition stays accurate for screenshots
    /// and photos of documents while large images do not cost seconds of CPU.
    static let maxPixelSize = 2_400

    /// Recognised lines joined with newlines, or `nil` if nothing was found. Call off the main thread.
    static func recognizeText(in imageData: Data) -> String? {
        guard let image = downsampledImage(from: imageData) else { return nil }
        return recognizeText(in: image)
    }

    /// Recognises text in an image that is already decoded (screen captures). Call off the main thread.
    static func recognizeText(in image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            Log.capture.error("Text recognition failed: \(String(describing: error), privacy: .public)")
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func downsampledImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// The text in an image item, for Copy Text (⇧⌘C) and Paste as Plain Text on an image.
///
/// Uses the stored recognition result when it is complete. Otherwise (recognition off or not run
/// yet, text skipped as sensitive, or capped for search) the image is recognised now. The user asked
/// for this text explicitly, so it is not filtered; it is not stored either.
enum ImageTextReader {
    static func text(
        of id: UUID, repository: ClipboardRepository,
        recognize: @escaping @Sendable (Data) -> String? = TextRecognizer.recognizeText(in:)
    ) async throws -> String? {
        let stored = try await repository.recognizedText(id: id)
        if stored.isComplete, let text = stored.text, !text.isEmpty { return text }
        guard let data = try await repository.imageData(id: id), !data.isEmpty else { return nil }
        return await recognizeInBackground(data, recognize: recognize)
    }

    @concurrent
    private static func recognizeInBackground(_ data: Data, recognize: @Sendable (Data) -> String?) async -> String? {
        recognize(data)
    }
}

/// Recognises text in captured images, one at a time, in the background.
///
/// Recognised text makes images searchable. If it looks sensitive (and detection is on), it is
/// not indexed. The image itself is unaffected.
@MainActor
final class RecognitionScheduler {
    var onRecognized: (() -> Void)?

    private let repository: ClipboardRepository
    private let isEnabled: () -> Bool
    private let detectSensitive: () -> Bool
    private let recognize: @Sendable (Data) -> String?
    private var worker: Task<Void, Never>?

    init(
        repository: ClipboardRepository,
        isEnabled: @escaping () -> Bool,
        detectSensitive: @escaping () -> Bool,
        recognize: @escaping @Sendable (Data) -> String? = TextRecognizer.recognizeText(in:)
    ) {
        self.repository = repository
        self.isEnabled = isEnabled
        self.detectSensitive = detectSensitive
        self.recognize = recognize
    }

    var isRunning: Bool { worker != nil }

    /// Starts processing pending images if not already running. Returns the worker for tests.
    @discardableResult
    func schedule() -> Task<Void, Never>? {
        guard isEnabled() else { return nil }
        if let worker { return worker }
        let task = Task { [repository, recognize] in
            defer { self.worker = nil }
            while !Task.isCancelled, self.isEnabled() {
                guard let next = try? await repository.nextPendingRecognition() else { break }
                let detect = self.detectSensitive()
                let text = await Self.process(next.imageData, detectSensitive: detect, recognize: recognize)
                try? await repository.setRecognizedText(text, id: next.id)
                if text != nil { self.onRecognized?() }
            }
        }
        worker = task
        return task
    }

    func cancel() {
        worker?.cancel()
        worker = nil
    }

    @concurrent
    private nonisolated static func process(
        _ data: Data, detectSensitive: Bool, recognize: @Sendable (Data) -> String?
    ) async -> String? {
        let start = ContinuousClock.now
        guard let text = recognize(data) else { return nil }
        if detectSensitive, let finding = SensitiveContentDetector().detect(in: text) {
            Log.privacy.info("Recognised text not indexed: sensitive (\(finding.rawValue, privacy: .public))")
            return nil
        }
        Log.capture.info(
            "Recognised \(text.count, privacy: .public) characters in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)"
        )
        return text
    }
}
