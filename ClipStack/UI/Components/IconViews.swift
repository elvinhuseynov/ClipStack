import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Caches system icons: they are expensive to look up and appear on many cards at once.
@MainActor
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        return cache
    }()

    static func applicationIcon(bundleID: String) -> NSImage {
        let key = "app:\(bundleID)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            icon = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        cache.setObject(icon, forKey: key)
        return icon
    }

    /// Icon for a file type, derived from the file name only (no file system access).
    static func fileIcon(fileName: String) -> NSImage {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let key = "ext:\(ext)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let type: UTType = ext.isEmpty ? .folder : (UTType(filenameExtension: ext) ?? .data)
        let icon = NSWorkspace.shared.icon(for: type)
        cache.setObject(icon, forKey: key)
        return icon
    }

    static func fileTypeDescription(fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        guard !ext.isEmpty else { return "Folder" }
        return UTType(filenameExtension: ext)?.localizedDescription?.capitalized ?? ext.uppercased()
    }
}

/// The icon of an installed application, or a generic icon if it is not installed.
struct AppIconView: View {
    let bundleID: String
    var size: CGFloat = 20

    var body: some View {
        Image(nsImage: IconCache.applicationIcon(bundleID: bundleID))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A keyboard key cap, used for shortcut hints.
struct KeyCap: View {
    let label: String

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
    }
}

/// A shortcut hint: key cap followed by a label.
struct ShortcutHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            KeyCap(keys)
            Text(label)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(keys)")
    }
}
