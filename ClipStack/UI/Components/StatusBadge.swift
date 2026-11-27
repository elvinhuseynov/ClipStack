import SwiftUI

/// A small coloured dot with a label, for status rows in Settings.
struct StatusBadge: View {
    enum Tone {
        case healthy, warning, critical, neutral

        var color: Color {
            switch self {
            case .healthy: DesignTokens.Palette.healthy
            case .warning: DesignTokens.Palette.warning
            case .critical: DesignTokens.Palette.critical
            case .neutral: Color.secondary
            }
        }
    }

    let text: String
    let tone: Tone

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs + 2) {
            Circle()
                .fill(tone.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A labelled value row for read-only information.
struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent(title) {
            Text(value)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
