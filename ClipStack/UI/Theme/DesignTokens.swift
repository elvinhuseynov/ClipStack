import SwiftUI

/// Design tokens shared by every ClipStack surface. See Documentation/DESIGN_SYSTEM.md.
enum DesignTokens {
    /// 4-point spacing scale.
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Corner radii. Nested shapes use the smaller radius of their container minus its padding.
    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 10
        static let card: CGFloat = 14
        static let panel: CGFloat = 22
    }

    /// Type ramp built on the system font so Dynamic Type-style user settings are respected.
    enum Typography {
        static let panelTitle = Font.system(size: 13, weight: .semibold)
        static let cardBody = Font.system(size: 12)
        static let cardCode = Font.system(size: 11, design: .monospaced)
        static let cardMeta = Font.system(size: 10.5, weight: .medium)
        static let caption = Font.caption
        static let search = Font.system(size: 15)
    }

    /// Semantic colours. Prefer system colours; the accent is used only for selection and focus.
    enum Palette {
        static let selection = Color.accentColor
        static let secondaryText = Color.secondary
        static let cardFill = Color(nsColor: .controlBackgroundColor).opacity(0.6)
        static let separator = Color(nsColor: .separatorColor)
        static let warning = Color.orange
        static let healthy = Color.green
        static let critical = Color.red
    }

    enum Shadow {
        static let cardRadius: CGFloat = 6
        static let cardOpacity: Double = 0.12
        static let panelRadius: CGFloat = 24
        static let panelOpacity: Double = 0.25
    }

    /// Short, restrained motion. Every animation must go through `animation(_:reduceMotion:)`.
    enum Motion {
        static let quick = Animation.easeOut(duration: 0.12)
        static let standard = Animation.easeInOut(duration: 0.18)
        static let panel = Animation.spring(response: 0.26, dampingFraction: 0.9)

        /// Returns `nil` (no animation) when the user enabled Reduce Motion.
        static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }
}
