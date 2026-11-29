import AppKit
import SwiftUI

/// Content of the preview window: full text, full-size image with recognised text, file list or colour.
struct ItemPreviewView: View {
    let state: PreviewState

    var body: some View {
        Group {
            if let detail = state.detail {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
                    PreviewHeader(detail: detail)
                    Divider()
                    content(for: detail)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(DesignTokens.Spacing.l + 2)
            } else if let failure = state.failureMessage {
                VStack(spacing: DesignTokens.Spacing.s) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(DesignTokens.Palette.warning)
                    Text("This item can't be shown").font(.system(size: 13, weight: .semibold))
                    Text(failure).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func content(for detail: ItemDetail) -> some View {
        switch detail.summary.kind {
        case .image:
            ImagePreview(image: state.image, recognizedText: detail.recognizedText, onCopyText: state.onCopyText)
        case .file:
            FileListPreview(urls: detail.fileURLs)
        case .color:
            ColorPreview(text: detail.fullText ?? detail.summary.previewText)
        case .code:
            TextPreview(
                text: detail.fullText ?? detail.summary.previewText, monospaced: true,
                language: detail.summary.detectedLanguage.flatMap(CodeLanguage.init(rawValue:)))
        case .text, .richText, .link:
            TextPreview(
                text: detail.fullText ?? detail.summary.previewText,
                monospaced: detail.summary.snippetCategory == .command || detail.summary.snippetCategory == .sql)
        }
    }
}

private struct PreviewHeader: View {
    let detail: ItemDetail

    var body: some View {
        let item = detail.summary
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.s) {
                Image(systemName: item.kind.symbolName)
                    .foregroundStyle(.secondary)
                Text(item.menuTitle.isEmpty ? item.kind.displayName : item.menuTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if let category = item.snippetCategory, category != .text {
                    Label(category.displayName, systemImage: category.symbolName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if item.isPinned { Label("Pinned", systemImage: "pin.fill").labelStyle(.iconOnly).foregroundStyle(.tint) }
                KeyCap("⌘Y")
            }
            Text(metadata(item))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func metadata(_ item: ClipboardItemSummary) -> String {
        var parts: [String] = []
        parts.append(item.isSnippet ? (item.snippetCategory ?? .text).displayName : (item.sourceAppName ?? "Unknown app"))
        parts.append("copied \(item.copyCount == 1 ? "once" : "\(item.copyCount) times")")
        parts.append("last \(item.lastCopiedAt.formatted(date: .abbreviated, time: .shortened))")
        parts.append(Int64(item.totalBytes).formatted(.byteCount(style: .file)))
        if let language = item.detectedLanguage.flatMap(CodeLanguage.init(rawValue:)) { parts.append(language.displayName) }
        if let width = item.imageWidth, let height = item.imageHeight { parts.append("\(width) × \(height)") }
        if !detail.collectionNames.isEmpty { parts.append("in " + detail.collectionNames.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }
}

private struct TextPreview: View {
    let text: String
    let monospaced: Bool
    var language: CodeLanguage?

    /// Highlighting large texts would delay the preview; they are shown plain.
    private static let highlightLimit = 60_000

    var body: some View {
        ScrollView {
            Group {
                if let language, text.utf16.count <= Self.highlightLimit {
                    Text(SyntaxTheme.attributed(text, language: language))
                } else {
                    Text(text)
                }
            }
            .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 13))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .bottomTrailing) {
            Text(TextStatistics(text).summary)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .padding(4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

private struct ImagePreview: View {
    let image: NSImage?
    let recognizedText: String?
    let onCopyText: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.medium, style: .continuous))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let recognizedText, !recognizedText.isEmpty {
                HStack {
                    Label("Recognized text", systemImage: "text.viewfinder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Text") { onCopyText?(recognizedText) }
                        .controlSize(.small)
                }
                ScrollView {
                    Text(recognizedText)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            }
        }
    }
}

private struct FileListPreview: View {
    let urls: [URL]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
                ForEach(urls, id: \.self) { url in
                    HStack(spacing: DesignTokens.Spacing.s) {
                        Image(nsImage: IconCache.fileIcon(fileName: url.lastPathComponent))
                            .resizable()
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.lastPathComponent).font(.system(size: 13, weight: .medium))
                            Text(url.deletingLastPathComponent().path)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .truncationMode(.middle)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ColorPreview: View {
    let text: String

    var body: some View {
        if let color = ColorValue.parse(text) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.l) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15))
                    )
                    .frame(width: 180, height: 180)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
                    InfoLine(label: "Copied", value: text.trimmingCharacters(in: .whitespacesAndNewlines))
                    InfoLine(label: "Hex", value: color.hexString)
                    InfoLine(
                        label: "RGB",
                        value: "\(Int(color.red * 255)), \(Int(color.green * 255)), \(Int(color.blue * 255))"
                            + (color.alpha < 1 ? ", \(String(format: "%.2f", color.alpha))" : ""))
                }
            }
        } else {
            TextPreview(text: text, monospaced: true)
        }
    }

    private struct InfoLine: View {
        let label: String
        let value: String

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}
