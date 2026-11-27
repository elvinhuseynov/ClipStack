import Foundation

/// A capture that passed every privacy check and is ready to persist.
struct CaptureRecord: Sendable {
    let contentHash: String
    let classification: Classification
    let items: [[PasteboardRepresentation]]
    let source: SourceApplication?
    let capturedAt: Date
    let thumbnail: Data?
}

/// Turns a raw pasteboard snapshot into a `CaptureRecord`, or rejects it.
///
/// Pure and Sendable. Content-based privacy checks run here, so rejected content
/// never reaches persistent storage.
struct CaptureProcessor: Sendable {
    enum Outcome: Sendable {
        case record(CaptureRecord)
        case skipped(SkipReason)
    }

    var classifier = ClipboardClassifier()
    var detector = SensitiveContentDetector()

    func process(_ snapshot: PasteboardSnapshot, policy: CapturePolicy) -> Outcome {
        guard !snapshot.isEmpty else { return .skipped(.empty) }
        guard snapshot.totalBytes <= policy.maxCaptureBytes else { return .skipped(.tooLarge) }
        guard let classification = classifier.classify(snapshot.items) else { return .skipped(.unsupported) }

        if policy.detectSensitiveContent, let text = classification.plainText, let finding = detector.detect(in: text) {
            Log.privacy.info("Capture dropped: sensitive content (\(finding.rawValue, privacy: .public))")
            return .skipped(.sensitiveContent)
        }

        let hash = ContentHasher.identityHash(for: classification, items: snapshot.items)
        var thumbnail: Data?
        if classification.kind == .image,
            let image = snapshot.items.flatMap({ $0 }).first(where: { PasteboardTypes.imageTypes.contains($0.type) })
        {
            thumbnail = ThumbnailGenerator.thumbnail(from: image.data)
        }

        return .record(
            CaptureRecord(
                contentHash: hash,
                classification: classification,
                items: snapshot.items,
                source: snapshot.source,
                capturedAt: snapshot.capturedAt,
                thumbnail: thumbnail
            ))
    }
}
