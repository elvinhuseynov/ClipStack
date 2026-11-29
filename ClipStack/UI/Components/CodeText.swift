import AppKit
import SwiftUI

/// Colours for syntax tokens. System colours adapt to light and dark appearance.
enum SyntaxTheme {
    static func color(for kind: SyntaxToken.Kind) -> NSColor {
        switch kind {
        case .keyword: .systemPink
        case .string: .systemRed
        case .number, .literal: .systemPurple
        case .comment: .secondaryLabelColor
        case .type: .systemTeal
        case .function: .systemBlue
        case .key, .attribute: .systemOrange
        case .tag: .systemBlue
        case .variable: .systemGreen
        }
    }

    /// Highlighted text for SwiftUI `Text`. Cached, because cards re-render often.
    static func attributed(_ text: String, language: CodeLanguage) -> AttributedString {
        let key = "\(language.rawValue)\u{0}\(text)" as NSString
        if let cached = cache.object(forKey: key) { return cached.value }
        let attributed = NSMutableAttributedString(string: text)
        for token in SyntaxHighlighter.tokens(in: text, language: language) {
            attributed.addAttribute(.foregroundColor, value: color(for: token.kind), range: token.range)
        }
        let result = (try? AttributedString(attributed, including: \.appKit)) ?? AttributedString(text)
        cache.setObject(Box(result), forKey: key, cost: text.utf16.count)
        return result
    }

    private final class Box: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 2_000_000
        return cache
    }()
}

/// A plain-text code editor (`NSTextView`) with optional syntax highlighting and match highlighting.
///
/// Smart quotes, dashes and other substitutions are off, so code and JSON stay intact.
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var isEditable = true
    var language: CodeLanguage?
    /// Extra background highlights (regex matches, JSON error position).
    var highlights: [NSRange] = []
    /// Incremented by the owner to select `selectionRequest.range` and scroll to it.
    var selection: SelectionRequest?
    var fontSize: CGFloat = 12
    var placeholder: String = ""

    struct SelectionRequest: Equatable {
        let id: Int
        let range: NSRange
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), .foregroundColor: NSColor.labelColor,
        ]
        textView.setAccessibilityLabel(placeholder.isEmpty ? "Text" : placeholder)
        context.coordinator.textView = textView
        update(textView, context: context, force: true)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.text = $text
        update(textView, context: context, force: false)
    }

    private func update(_ textView: NSTextView, context: Context, force: Bool) {
        let coordinator = context.coordinator
        textView.isEditable = isEditable
        textView.isSelectable = true
        if textView.string != text {
            textView.string = text
            coordinator.needsStyling = true
        }
        if force || coordinator.language != language || coordinator.highlights != highlights || coordinator.fontSize != fontSize {
            coordinator.language = language
            coordinator.highlights = highlights
            coordinator.fontSize = fontSize
            coordinator.needsStyling = true
        }
        coordinator.placeholder = placeholder
        if coordinator.needsStyling { coordinator.applyStyle() }
        if let selection, selection.id != coordinator.lastSelectionID {
            coordinator.lastSelectionID = selection.id
            let length = (textView.string as NSString).length
            let location = min(selection.range.location, length)
            let range = NSRange(location: location, length: min(selection.range.length, length - location))
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            textView.window?.makeFirstResponder(textView)
            textView.showFindIndicator(for: range.length > 0 ? range : NSRange(location: location, length: 0))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        weak var textView: NSTextView?
        var language: CodeLanguage?
        var highlights: [NSRange] = []
        var fontSize: CGFloat = 12
        var placeholder = ""
        var needsStyling = true
        var lastSelectionID: Int?
        private var pendingStyle: DispatchWorkItem?

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            text.wrappedValue = textView.string
            // Re-highlight after a short pause so typing in large documents stays smooth.
            pendingStyle?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.applyStyle() }
            }
            pendingStyle = work
            let delay = textView.string.utf16.count > 20_000 ? 0.25 : 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        /// Colours are attributes on the text storage; the text itself is not changed (undo is unaffected).
        func applyStyle() {
            needsStyling = false
            guard let textView, let storage = textView.textStorage else { return }
            let string = storage.string
            let whole = NSRange(location: 0, length: storage.length)
            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: whole)
            if let language {
                for token in SyntaxHighlighter.tokens(in: string, language: language)
                where NSMaxRange(token.range) <= storage.length {
                    storage.addAttribute(.foregroundColor, value: SyntaxTheme.color(for: token.kind), range: token.range)
                }
            }
            for range in highlights where NSMaxRange(range) <= storage.length {
                storage.addAttribute(
                    .backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.45), range: range)
            }
            storage.endEditing()
        }
    }
}
