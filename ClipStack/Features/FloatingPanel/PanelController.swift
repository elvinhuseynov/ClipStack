import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Owns the floating panel: showing, hiding, positioning and keyboard handling.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let model: PanelViewModel
    /// Called with the time from the show request until the panel was on screen.
    var onShown: ((Duration) -> Void)?
    /// Close when another window or app takes focus (normal behaviour). Disabled only for DEBUG screenshots.
    var hidesOnResignKey = true

    private let settings: SettingsStore
    private let preview: PreviewController
    private var panel: FloatingPanel?
    private var keyMonitor: Any?
    /// The application that was active when the panel opened; paste goes back to it.
    private(set) var targetApplication: NSRunningApplication?

    init(model: PanelViewModel, settings: SettingsStore) {
        self.model = model
        self.settings = settings
        self.preview = PreviewController(repository: model.repository)
        super.init()
        model.onClose = { [weak self] in self?.hide() }
        model.onPreviewChange = { [weak self] id in self?.updatePreview(id) }
    }

    /// Lets the preview's "Copy Text" button write to the clipboard.
    var onCopyRecognizedText: ((String) -> Void)? {
        get { preview.state.onCopyText }
        set { preview.state.onCopyText = newValue }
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
        preview.hide()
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

    private func updatePreview(_ id: UUID?) {
        guard let id, let panel, panel.isVisible else {
            preview.hide()
            return
        }
        preview.show(itemID: id, beside: panel.frame, on: panel.screen ?? Self.activeScreen())
    }

    /// ⌘L: a menu of collections for the selection (✓ all selected items are in it, – some are).
    private func showCollectionsMenu() {
        guard let panel, let contentView = panel.contentView, !model.selectedItems.isEmpty else { return }
        let menu = NSMenu(title: "Collections")
        menu.autoenablesItems = false
        for collection in model.collections {
            let membership = model.membership(of: collection.id)
            let item = NSMenuItem(title: collection.name, action: nil, keyEquivalent: "")
            item.state = membership.all ? .on : (membership.some ? .mixed : .off)
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            let id = collection.id
            item.target = MenuAction.shared
            item.action = #selector(MenuAction.perform(_:))
            item.representedObject = MenuAction.Handler { [weak self] in self?.model.toggleSelectedMembership(in: id) }
            menu.addItem(item)
        }
        if !model.collections.isEmpty { menu.addItem(.separator()) }
        let create = NSMenuItem(title: "New Collection…", action: #selector(MenuAction.perform(_:)), keyEquivalent: "")
        create.target = MenuAction.shared
        create.representedObject = MenuAction.Handler { [weak self] in self?.model.beginNewCollection() }
        menu.addItem(create)

        let point = NSPoint(x: contentView.bounds.minX + 24, y: contentView.bounds.maxY - 56)
        menu.popUp(positioning: nil, at: point, in: contentView)
    }

    // MARK: NSWindowDelegate

    /// Clicking anywhere outside the panel closes it.
    func windowDidResignKey(_ notification: Notification) {
        if hidesOnResignKey { hide() }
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

        if model.isEditingText {
            // Inline editors handle everything except Escape (Return commits via the text field).
            if key == kVK_Escape {
                model.handleEscape()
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
        case (kVK_LeftArrow, [.shift]):
            model.moveSelection(by: -1, extend: true)
        case (kVK_RightArrow, [.shift]):
            model.moveSelection(by: 1, extend: true)
        case (kVK_LeftArrow, [.option]):
            model.moveSelectedPin(by: -1)
        case (kVK_RightArrow, [.option]):
            model.moveSelectedPin(by: 1)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []):
            model.pasteSelected(mode: .original)
        case (kVK_Return, [.command, .shift]), (kVK_ANSI_KeypadEnter, [.command, .shift]):
            model.pasteSelected(mode: .plainText)
        case (kVK_Return, [.option]), (kVK_ANSI_KeypadEnter, [.option]):
            model.queueSelected(startNow: true)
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
        guard let character = event.charactersIgnoringModifiers?.lowercased().first else { return false }
        if shift {
            guard character == "c" else { return false }
            model.copyTextOfSelected()
            return true
        }
        switch character {
        case "f": model.requestSearchFocus()
        case "p": model.togglePinSelected()
        case "r": model.beginRenameSelected()
        case "y": model.togglePreview()
        case "l": showCollectionsMenu()
        case "n": model.newSnippet()
        case "e": model.editSelected()
        case "j": model.queueSelected(startNow: false)
        case "t" where model.developerToolsEnabled: model.inspectSelected()
        case "d" where model.developerToolsEnabled: model.compareSelected()
        case ",":
            model.onOpenSettings?()
        default: return false
        }
        return true
    }
}

/// Target for AppKit menu items built in code; runs the closure stored in `representedObject`.
@MainActor
final class MenuAction: NSObject {
    static let shared = MenuAction()

    final class Handler: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
    }

    @objc func perform(_ sender: NSMenuItem) {
        (sender.representedObject as? Handler)?.action()
    }
}
