import CoreGraphics

/// Pure geometry for the clipboard panel, kept separate so it can be unit-tested.
enum PanelLayout {
    /// Distance from the edges of the usable screen area.
    static let margin: CGFloat = 24
    static let maxWidth: CGFloat = 1_400
    static let preferredHeight: CGFloat = 330
    static let minHeight: CGFloat = 240
    /// Vertical space used by the header, footer and padding around the card strip.
    static let chromeHeight: CGFloat = 118

    /// The panel frame inside `visibleFrame` (the screen area excluding the menu bar and Dock).
    static func frame(in visibleFrame: CGRect, position: PanelPosition) -> CGRect {
        let availableWidth = max(visibleFrame.width - 2 * margin, 0)
        let availableHeight = max(visibleFrame.height - 2 * margin, 0)
        let width = min(availableWidth, maxWidth)
        let height = min(max(preferredHeight, minHeight), availableHeight)
        let x = visibleFrame.midX - width / 2
        let y: CGFloat
        switch position {
        case .bottom: y = visibleFrame.minY + margin
        case .center: y = visibleFrame.midY - height / 2
        case .top: y = visibleFrame.maxY - margin - height
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    /// Card size for a panel of the given height.
    static func cardSize(panelHeight: CGFloat) -> CGSize {
        let height = max(panelHeight - chromeHeight, 120)
        return CGSize(width: (height * 1.08).rounded(), height: height.rounded())
    }
}
