import AppKit
import Observation
import SwiftUI

/// What the preview window shows.
@MainActor
@Observable
final class PreviewState {
    private(set) var detail: ItemDetail?
    private(set) var image: NSImage?
    private(set) var isLoading = false
    /// Set when the item could not be read (damaged data, unavailable key).
    private(set) var failureMessage: String?
    @ObservationIgnored var onCopyText: ((String) -> Void)?

    @ObservationIgnored private let repository: ClipboardRepository
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(repository: ClipboardRepository) {
        self.repository = repository
    }

    func load(_ id: UUID) {
        guard detail?.summary.id != id else { return }
        loadTask?.cancel()
        isLoading = true
        loadTask = Task { [repository] in
            let detail: ItemDetail?
            do {
                detail = try await repository.detail(id: id)
                self.failureMessage = nil
            } catch {
                detail = nil
                self.failureMessage = DiagnosticsCenter.describe(error)
            }
            guard !Task.isCancelled else { return }
            self.detail = detail
            self.image = nil
            self.isLoading = false
            if detail?.summary.kind == .image, let data = try? await repository.imageData(id: id) {
                let preview = await Self.previewImage(from: data)
                guard !Task.isCancelled, self.detail?.summary.id == id else { return }
                self.image = preview.flatMap { NSImage(data: $0) }
            }
        }
    }

    /// Downsampled (not full-resolution) image data for display, made off the main thread.
    @concurrent
    private nonisolated static func previewImage(from data: Data) async -> Data? {
        ThumbnailGenerator.thumbnail(from: data, maxPixelSize: 1_800)
    }
}

/// A large, read-only preview of the selected item, shown next to the clipboard panel (⌘Y).
///
/// The window never becomes key, so the panel keeps keyboard focus: ←/→ change the previewed
/// item, and scrolling or clicking buttons in the preview works with the mouse.
@MainActor
final class PreviewController {
    let state: PreviewState
    private var window: NSPanel?

    init(repository: ClipboardRepository) {
        state = PreviewState(repository: repository)
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show(itemID: UUID, beside panelFrame: NSRect, on screen: NSScreen) {
        state.load(itemID)
        let window = makeWindowIfNeeded()
        window.setFrame(Self.frame(beside: panelFrame, in: screen.visibleFrame), display: true)
        window.orderFront(nil)
    }

    func hide() {
        window?.orderOut(nil)
    }

    /// Above the panel when there is room, else below it, else overlapping its top half.
    static func frame(beside panel: NSRect, in visible: NSRect) -> NSRect {
        let gap: CGFloat = 10
        let width = min(760, panel.width)
        let x = panel.midX - width / 2
        let spaceAbove = visible.maxY - panel.maxY - gap - PanelLayout.margin
        let spaceBelow = panel.minY - visible.minY - gap - PanelLayout.margin
        let preferred: CGFloat = 520
        if spaceAbove >= 240 {
            let height = min(preferred, spaceAbove)
            return NSRect(x: x, y: panel.maxY + gap, width: width, height: height).integral
        }
        if spaceBelow >= 240 {
            let height = min(preferred, spaceBelow)
            return NSRect(x: x, y: panel.minY - gap - height, width: width, height: height).integral
        }
        let height = min(preferred, visible.height - 2 * PanelLayout.margin)
        return NSRect(x: x, y: visible.maxY - PanelLayout.margin - height, width: width, height: height).integral
    }

    private func makeWindowIfNeeded() -> NSPanel {
        if let window { return window }
        let window = PreviewWindow(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView], backing: .buffered,
            defer: true)
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = DesignTokens.Radius.panel
        effect.layer?.masksToBounds = true
        let hosting = NSHostingView(rootView: ItemPreviewView(state: state))
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: effect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        window.contentView = effect
        self.window = window
        return window
    }
}

private final class PreviewWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
