import AppKit

/// Lets the user drag a rectangle on any display (screen text capture).
///
/// One transparent, dimmed window covers each display. The selection is limited to the display
/// where the drag starts. ⎋, a click without dragging, or switching to another app cancels.
@MainActor
final class RegionSelectionController {
    private var windows: [RegionSelectionWindow] = []
    private var completion: ((ScreenRegion?) -> Void)?
    private var resignObserver: NSObjectProtocol?

    var isActive: Bool { completion != nil }

    /// Shows the overlay; `completion` receives the region, or `nil` when the user cancels.
    func begin(completion: @escaping (ScreenRegion?) -> Void) {
        guard !isActive else { return }
        self.completion = completion
        NSApp.activate()  // so ⎋ reaches the overlay

        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let window = RegionSelectionWindow(screen: screen)
            window.selectionView.onFinish = { [weak self] rect in
                self?.finish(with: rect.map { Self.region(for: $0, on: screen) })
            }
            window.selectionView.onCancel = { [weak self] in self?.finish(with: nil) }
            windows.append(window)
            window.orderFrontRegardless()
            if NSMouseInRect(mouse, screen.frame, false) { window.makeKey() }
        }
        if !windows.contains(where: \.isKeyWindow) { windows.first?.makeKey() }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(with: nil) }
        }
    }

    func cancel() {
        finish(with: nil)
    }

    private func finish(with region: ScreenRegion?) {
        guard let completion else { return }
        self.completion = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        completion(region.flatMap { $0.isUsable ? $0 : nil })
    }

    /// Converts a rectangle in the overlay window (which covers `screen` exactly) to a `ScreenRegion`.
    private static func region(for rect: CGRect, on screen: NSScreen) -> ScreenRegion {
        let displayID =
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            ?? CGMainDisplayID()
        return ScreenRegion(
            rect: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), screenFrame: screen.frame,
            displayID: displayID, scale: screen.backingScaleFactor)
    }
}

/// A borderless window over one whole display, above everything including full-screen apps.
final class RegionSelectionWindow: NSWindow {
    let selectionView = RegionSelectionView()

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = selectionView
        initialFirstResponder = selectionView
    }

    override var canBecomeKey: Bool { true }
}

/// Dims the display, shows the selection and its size, and handles the drag.
final class RegionSelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    var onCancel: (() -> Void)?

    private var start: CGPoint?
    private var current: CGPoint?

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(
            x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Drag over the text you want to copy. Press Escape to cancel.")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard start != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        current = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let rect = selection
        start = nil
        current = nil
        onFinish?(rect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {  // kVK_Escape
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()

        guard let selection, selection.width > 0, selection.height > 0 else {
            drawHint()
            return
        }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
        let border = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        NSColor.white.withAlphaComponent(0.9).setStroke()
        border.stroke()
        drawLabel("\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))", below: selection)
    }

    private func drawHint() {
        let text = "Drag over the text to copy  ·  ⎋ to cancel"
        let attributes = Self.labelAttributes(size: 14)
        let size = (text as NSString).size(withAttributes: attributes)
        let box = CGRect(
            x: bounds.midX - size.width / 2 - 14, y: bounds.maxY - 120, width: size.width + 28, height: size.height + 14)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 14, y: box.minY + 7), withAttributes: attributes)
    }

    private func drawLabel(_ text: String, below rect: CGRect) {
        let attributes = Self.labelAttributes(size: 11)
        let size = (text as NSString).size(withAttributes: attributes)
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - 10)
        if origin.y < bounds.minY + 4 { origin.y = rect.maxY + 6 }
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attributes)
    }

    private static func labelAttributes(size: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white]
    }
}
