import Foundation

/// Product identity, resolved from the bundle so that branding lives in `Config/Branding.xcconfig`.
enum Brand {
    static let fallbackBundleIdentifier = "app.clipstack.ClipStack"

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? fallbackBundleIdentifier
    }

    static var displayName: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) ?? "ClipStack"
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "0"
        let build = (info?["CFBundleVersion"] as? String) ?? "0"
        return "\(short) (\(build))"
    }

    /// SF Symbol shown in the menu bar.
    static let menuBarSymbol = "list.clipboard"
    static let menuBarPausedSymbol = "pause.circle"
}
