import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Owns the floating panel: showing, hiding, positioning and keyboard handling.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let model: PanelViewModel
    /// Called with the time from the show request until the panel was on screen.
    var onShown: ((Duration) -> Void)?

    private let settings: SettingsStore
    private var panel: FloatingPanel?
    private var keyMonitor: Any?
    /// The application that was active when the panel opened; paste goes back to it.
    private(set) var targetApplication: NSRunningApplication?

    init(model: PanelViewModel, settings: SettingsStore) {
        self.model = model
        self.settings = settings
        super.init()
        model.onClose = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Builds the window ahead of time so the first open is fast.
    func prepare() {
        _ = makePanelIfNeeded()
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        let start = ContinuousClock.now
        let panel = makePanelIfNeeded()
        let frontmost = NSWorkspace.shared.frontmostApplication
        targetApplication = frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : frontmost

        model.prepareForPresentation()
        let screen = Self.activeScreen()
        panel.setFrame(PanelLayout.frame(in: screen.visibleFrame, position: settings.panelPosition), display: false)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
        installKeyMonitor()
        DispatchQueue.main.async { [weak self] in
            self?.onShown?(ContinuousClock.now - start)
        }
    }

    func hide() {
        removeKeyMonitor()
        guard let panel, panel.isVisible else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.orderOut(nil)
        } else {
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = 0.08
                    panel.animator().alphaValue = 0
                },
                completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
        }
    }

    // MARK: NSWindowDelegate

    /// Clicking anywhere outside the panel closes it.
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    // MARK: Private

    private func makePanelIfNeeded() -> FloatingPanel {
        if let panel { return panel }
        let panel = FloatingPanel(rootView: ClipboardPanelView(model: model))
        panel.delegate = self
        self.panel = panel
        return panel
    }

    /// The screen under the mouse pointer: the display the user is working on.
    private static func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread.
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let panel = self.panel, event.window === panel else { return false }
                return self.handle(event)
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true if the event was handled. Unhandled keys go to the search field (type to search).
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = Int(event.keyCode)

        if model.renamingID != nil {
            // The title editor handles everything except Escape (Return commits via the text field).
            if key == kVK_Escape {
                model.cancelRename()
                return true
            }
            return false
        }

        switch (key, flags) {
        case (kVK_Escape, _):
            model.handleEscape()
        case (kVK_LeftArrow, []):
            model.moveSelection(by: -1)
        case (kVK_RightArrow, []):
            model.moveSelection(by: 1)
        case (kVK_LeftArrow, [.option]):
            model.moveSelectedPin(by: -1)
        case (kVK_RightArrow, [.option]):
            model.moveSelectedPin(by: 1)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []):
            model.pasteSelected(mode: .original)
        case (kVK_Return, [.command, .shift]), (kVK_ANSI_KeypadEnter, [.command, .shift]):
            model.pasteSelected(mode: .plainText)
        case (kVK_Tab, []):
            model.cycleFilter(by: 1)
        case (kVK_Tab, [.shift]):
            model.cycleFilter(by: -1)
        case (kVK_Delete, [.command]), (kVK_ForwardDelete, [.command]):
            model.deleteSelected()
        default:
            return handleCommandCharacter(event, flags: flags)
        }
        return true
    }

    /// Number-row keys by physical position, so ⌘1–⌘9 work on every layout (e.g. AZERTY) and with ⇧.
    private static let digitKeyCodes: [Int: Int] = [
        kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
        kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
    ]

    /// ⌘-digit shortcuts (by key position) and ⌘-letter shortcuts (by character, following the layout).
    private func handleCommandCharacter(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard flags == [.command] || flags == [.command, .shift] else { return false }
        let shift = flags.contains(.shift)

        if let number = Self.digitKeyCodes[Int(event.keyCode)] {
            model.pasteQuickPin(number: number, mode: shift ? .plainText : .original)
            return true
        }
        guard !shift, let character = event.charactersIgnoringModifiers?.lowercased().first else { return false }
        switch character {
        case "f": model.requestSearchFocus()
        case "p": model.togglePinSelected()
        case "r": model.beginRenameSelected()
        case ",":
            model.onOpenSettings?()
        default: return false
        }
        return true
    }
}
