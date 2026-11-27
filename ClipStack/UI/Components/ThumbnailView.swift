import AppKit
import SwiftUI

/// Decoded thumbnails, shared by all cards. Thumbnails are small (≤ 512 px) JPEG/PNG files.
@MainActor
final class ThumbnailCache {
    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        return cache
    }()
    private let repository: ClipboardRepository

    init(repository: ClipboardRepository) {
        self.repository = repository
    }

    func cachedImage(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    /// Loads lazily: only cards that are actually displayed request their thumbnail.
    func image(for key: String) async -> NSImage? {
        if let cached = cachedImage(for: key) { return cached }
        guard let data = await repository.thumbnailData(key: key), let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}

struct ThumbnailView: View {
    let key: String?
    let cache: ThumbnailCache
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous))
            } else {
                Image(systemName: ContentKind.image.symbolName)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) {
            guard let key else { return }
            image = cache.cachedImage(for: key)
            if image == nil { image = await cache.image(for: key) }
        }
        .accessibilityHidden(true)
    }
}
