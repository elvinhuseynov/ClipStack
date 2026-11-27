import AppKit
import SwiftUI

/// A brief, non-interactive confirmation near the bottom of the active display
/// (e.g. "Copied — press ⌘V to paste"). Never takes focus.
@MainActor
final class ToastPresenter {
    static let displayDuration: Duration = .milliseconds(1_800)

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ message: String, symbol: String = "doc.on.clipboard") {
        let panel = makePanelIfNeeded()
        let hosting = NSHostingView(rootView: ToastView(message: message, symbol: symbol))
        hosting.sizingOptions = [.intrinsicContentSize]
        let size = hosting.fittingSize
        panel.contentView = hosting

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        panel.setFrame(
            NSRect(x: (visible.midX - size.width / 2).rounded(), y: visible.minY + 96, width: size.width, height: size.height),
            display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.displayDuration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        guard let panel else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.2
                panel.animator().alphaValue = 0
            },
            completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    private func makePanelIfNeeded() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        self.panel = panel
        return panel
    }
}

private struct ToastView: View {
    let message: String
    let symbol: String

    var body: some View {
        Label(message, systemImage: symbol)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, DesignTokens.Spacing.l)
            .padding(.vertical, DesignTokens.Spacing.s + 2)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .padding(DesignTokens.Spacing.s)
            .fixedSize()
            .accessibilityElement(children: .combine)
    }
}
