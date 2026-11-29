import SwiftUI

/// One clipboard item in the panel. Each kind has its own preview layout.
struct ClipboardCardView: View {
    let item: ClipboardItemSummary
    /// Part of the selection (single or multiple).
    let isSelected: Bool
    /// The keyboard cursor within the selection.
    let isCursor: Bool
    /// 1-based position in a multi-selection.
    let selectionNumber: Int?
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
            if let category = item.snippetCategory {
                Image(systemName: category == .text ? "square.and.pencil" : category.symbolName)
                    .frame(width: 16, height: 16).foregroundStyle(.secondary)
                Text(category == .text ? "Snippet" : category.displayName).lineLimit(1).foregroundStyle(.secondary)
            } else {
                if let bundleID = item.sourceBundleID {
                    AppIconView(bundleID: bundleID, size: 16)
                } else {
                    Image(systemName: "app.dashed").frame(width: 16, height: 16).foregroundStyle(.tertiary)
                }
                Text(item.sourceAppName ?? "Unknown app")
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !item.collectionIDs.isEmpty {
                Image(systemName: "folder.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .help("In \(item.collectionIDs.count == 1 ? "a collection" : "\(item.collectionIDs.count) collections")")
            }
            if item.isPinned {
                pinBadge
            }
            if let selectionNumber {
                Text("\(selectionNumber)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Circle().fill(DesignTokens.Palette.selection))
                    .foregroundStyle(.white)
                    .accessibilityLabel("Selected, number \(selectionNumber)")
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
        case .color:
            ColorSwatch(text: item.previewText)
        case .code:
            Group {
                if let language = item.detectedLanguage.flatMap(CodeLanguage.init(rawValue:)) {
                    Text(SyntaxTheme.attributed(Self.clip(item.previewText), language: language))
                } else {
                    Text(Self.clip(item.previewText))
                }
            }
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
            if item.hasRecognizedText {
                Image(systemName: "text.viewfinder")
                    .help("Text in this image is searchable")
            }
            Spacer(minLength: DesignTokens.Spacing.xs)
            Text(Self.relativeTime(item.lastCopiedAt, now: now)).lineLimit(1)
        }
        .font(DesignTokens.Typography.cardMeta)
        .foregroundStyle(.tertiary)
    }

    private var selectionBorder: some View {
        let color: Color =
            isPendingDelete
            ? DesignTokens.Palette.critical
            : (isSelected ? DesignTokens.Palette.selection : DesignTokens.Palette.separator.opacity(0.5))
        let width: CGFloat = isPendingDelete || isCursor ? 2 : (isSelected ? 1.5 : 0.5)
        return RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
            .strokeBorder(color.opacity(isSelected && !isCursor && !isPendingDelete ? 0.7 : 1), lineWidth: width)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                    .fill(isSelected && selectionNumber != nil ? DesignTokens.Palette.selection.opacity(0.06) : .clear)
            )
    }

    // MARK: Text

    private var kindLabel: String {
        switch item.kind {
        case .code:
            item.detectedLanguage.flatMap(CodeLanguage.init(rawValue:))?.displayName ?? "Code"
        case .image:
            if let width = item.imageWidth, let height = item.imageHeight { "\(width) × \(height)" } else { "Image" }
        case .color:
            ColorValue.parse(item.previewText)?.hexString ?? "Color"
        case .file:
            item.fileCount > 1
                ? "\(item.fileCount) files" : IconCache.fileTypeDescription(fileName: item.fileNames.first ?? "")
        default:
            item.kind.displayName
        }
    }

    private var accessibilityDescription: String {
        var parts = [item.isPinned ? "Pinned \(item.kind.displayName)" : item.kind.displayName]
        if let category = item.snippetCategory { parts.append(category == .text ? "snippet" : category.displayName) }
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

/// A colour sample for colour cards.
private struct ColorSwatch: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
            if let color = ColorValue.parse(text) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
                    .frame(maxHeight: .infinity)
            }
            Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(DesignTokens.Typography.cardCode)
                .lineLimit(1)
        }
    }
}
