import AppKit

/// Posts the synthetic ⌘V keystroke. A protocol so paste logic can be tested without Accessibility.
@MainActor
protocol PasteEventPosting {
    func postPaste(keyCode: CGKeyCode) -> Bool
}

/// The application to paste into.
@MainActor
protocol PasteTarget {
    var isActive: Bool { get }
    func activate()
}

struct ApplicationPasteTarget: PasteTarget {
    let application: NSRunningApplication

    var isActive: Bool { application.isActive }

    func activate() {
        application.activate(options: [])
    }
}

struct SystemPasteEventPoster: PasteEventPosting {
    func postPaste(keyCode: CGKeyCode) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return false }
        // Explicit flags: only ⌘, even if the user still holds ⇧ (⇧⌘⏎) or other modifiers.
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
        return true
    }
}

/// Puts an item on the clipboard and, when possible, pastes it into the target application.
///
/// Automatic paste needs Accessibility trust and no active secure input. Otherwise the item is
/// left on the clipboard (copy-only fallback) and the outcome says why.
@MainActor
final class PasteService {
    enum CopyOnlyReason: Sendable, Equatable {
        case autoPasteDisabled
        case accessibilityNotGranted
        case secureInput
        case noTarget
        case eventFailed
    }

    enum Outcome: Sendable, Equatable {
        case pasted
        case copiedOnly(CopyOnlyReason)
        case failed
    }

    private let writer: PasteboardWriter
    private let poster: PasteEventPosting
    private let isTrusted: () -> Bool
    private let isSecureInput: () -> Bool
    private let pasteKeyCode: () -> CGKeyCode
    private let settleDelay: Duration

    init(
        writer: PasteboardWriter,
        poster: PasteEventPosting = SystemPasteEventPoster(),
        isTrusted: @escaping () -> Bool = { AccessibilityPermission.isTrusted },
        isSecureInput: @escaping () -> Bool = { SecureInput.isEnabled },
        pasteKeyCode: @escaping () -> CGKeyCode = { KeyboardLayout.pasteKeyCode },
        settleDelay: Duration = .milliseconds(100)
    ) {
        self.writer = writer
        self.poster = poster
        self.isTrusted = isTrusted
        self.isSecureInput = isSecureInput
        self.pasteKeyCode = pasteKeyCode
        self.settleDelay = settleDelay
    }

    func paste(_ items: [[PasteboardRepresentation]], plainText: Bool, target: PasteTarget?, autoPaste: Bool) async -> Outcome {
        // 1. Clipboard first: whatever happens next, the user can always press ⌘V themselves.
        //    The writer marks the change as self-generated, so it never becomes a new history entry.
        let written = plainText ? writer.writePlainText(from: items) : writer.write(items)
        guard written else { return .failed }

        // 2. Decide whether a synthetic ⌘V is allowed and useful.
        guard autoPaste else { return .copiedOnly(.autoPasteDisabled) }
        guard isTrusted() else { return .copiedOnly(.accessibilityNotGranted) }
        guard let target else { return .copiedOnly(.noTarget) }
        guard !isSecureInput() else { return .copiedOnly(.secureInput) }

        // 3. Make sure the target is frontmost, give the window server a moment, then paste.
        if !target.isActive { target.activate() }
        try? await Task.sleep(for: settleDelay)
        guard !isSecureInput() else { return .copiedOnly(.secureInput) }
        return poster.postPaste(keyCode: pasteKeyCode()) ? .pasted : .copiedOnly(.eventFailed)
    }
}

extension PasteService.Outcome {
    /// Message for the brief confirmation shown after a copy-only outcome; `nil` when pasted.
    var toastMessage: String? {
        switch self {
        case .pasted: nil
        case .failed: "Couldn't copy this item"
        case .copiedOnly(.autoPasteDisabled), .copiedOnly(.noTarget): "Copied — press ⌘V to paste"
        case .copiedOnly(.accessibilityNotGranted): "Copied — allow Accessibility in Settings to paste automatically"
        case .copiedOnly(.secureInput): "Copied — secure input is on, press ⌘V to paste"
        case .copiedOnly(.eventFailed): "Copied — press ⌘V to paste"
        }
    }
}
