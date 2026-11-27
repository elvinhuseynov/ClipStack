import SwiftUI

/// One clipboard item in the panel. Each kind has its own preview layout.
struct ClipboardCardView: View {
    let item: ClipboardItemSummary
    let isSelected: Bool
    let quickNumber: Int?
    let isRenaming: Bool
    let isPendingDelete: Bool
    let now: Date
    let thumbnails: ThumbnailCache
    let onCommitRename: (String) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
            header
            if isRenaming {
                TitleEditor(initial: item.customTitle ?? "", onCommit: onCommitRename)
            } else if let title = item.customTitle, !title.isEmpty {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            footer
        }
        .padding(DesignTokens.Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                .fill(DesignTokens.Palette.cardFill)
                .shadow(
                    color: .black.opacity(contrast == .increased ? 0 : DesignTokens.Shadow.cardOpacity),
                    radius: DesignTokens.Shadow.cardRadius / 2, y: 1)
        )
        .overlay(selectionBorder)
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.xs + 2) {
            if let bundleID = item.sourceBundleID {
                AppIconView(bundleID: bundleID, size: 16)
            } else {
                Image(systemName: "app.dashed").frame(width: 16, height: 16).foregroundStyle(.tertiary)
            }
            Text(item.sourceAppName ?? "Unknown app")
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if item.isPinned {
                pinBadge
            }
        }
        .font(DesignTokens.Typography.cardMeta)
    }

    @ViewBuilder
    private var pinBadge: some View {
        if let quickNumber {
            Text("⌘\(quickNumber)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(DesignTokens.Palette.selection.opacity(0.2)))
                .foregroundStyle(DesignTokens.Palette.selection)
                .help("Pinned — paste with ⌘\(quickNumber) while the panel is open")
        } else {
            Image(systemName: "pin.fill")
                .font(.system(size: 10))
                .foregroundStyle(DesignTokens.Palette.selection)
                .help("Pinned")
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch item.kind {
        case .image:
            ThumbnailView(key: item.thumbnailKey, cache: thumbnails)
        case .link:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Text(item.urlHost ?? "Link")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                Text(item.previewText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .truncationMode(.middle)
            }
        case .file:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
                let first = item.fileNames.first ?? "File"
                Image(nsImage: IconCache.fileIcon(fileName: first))
                    .resizable()
                    .frame(width: 44, height: 44)
                Text(first)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                if item.fileCount > 1 {
                    Text("+ \(item.fileCount - 1) more")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        case .code:
            Text(Self.clip(item.previewText))
                .font(DesignTokens.Typography.cardCode)
                .lineLimit(10)
        case .text, .richText:
            Text(Self.clip(item.previewText))
                .font(DesignTokens.Typography.cardBody)
                .lineLimit(8)
        }
    }

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: item.kind.symbolName)
            Text(kindLabel).lineLimit(1)
            Spacer(minLength: DesignTokens.Spacing.xs)
            Text(Self.relativeTime(item.lastCopiedAt, now: now)).lineLimit(1)
        }
        .font(DesignTokens.Typography.cardMeta)
        .foregroundStyle(.tertiary)
    }

    private var selectionBorder: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
            .strokeBorder(
                isPendingDelete
                    ? DesignTokens.Palette.critical
                    : (isSelected ? DesignTokens.Palette.selection : DesignTokens.Palette.separator.opacity(0.5)),
                lineWidth: isSelected || isPendingDelete ? 2 : 0.5)
    }

    // MARK: Text

    private var kindLabel: String {
        switch item.kind {
        case .code:
            item.detectedLanguage.flatMap(CodeLanguage.init(rawValue:))?.displayName ?? "Code"
        case .image:
            if let width = item.imageWidth, let height = item.imageHeight { "\(width) × \(height)" } else { "Image" }
        case .file:
            item.fileCount > 1
                ? "\(item.fileCount) files" : IconCache.fileTypeDescription(fileName: item.fileNames.first ?? "")
        default:
            item.kind.displayName
        }
    }

    private var accessibilityDescription: String {
        var parts = [item.isPinned ? "Pinned \(item.kind.displayName)" : item.kind.displayName]
        if let title = item.customTitle { parts.append(title) }
        parts.append(item.menuTitle)
        if let app = item.sourceAppName { parts.append("from \(app)") }
        parts.append(Self.relativeTime(item.lastCopiedAt, now: now))
        return parts.joined(separator: ", ")
    }

    /// Limits the text handed to SwiftUI; previews never need more than a few hundred characters.
    private static func clip(_ text: String) -> String {
        text.count > 800 ? String(text.prefix(800)) : text
    }

    static func relativeTime(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// Inline editor for a card's custom title. Return saves, Escape (handled by the panel) cancels.
private struct TitleEditor: View {
    let initial: String
    let onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Title", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
            .focused($focused)
            .onSubmit { onCommit(text) }
            .onAppear {
                text = initial
                focused = true
            }
            .accessibilityLabel("Item title")
    }
}
