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

    /// The product website (download page, privacy policy, feedback form). Opened in the browser
    /// only when the user chooses a link; ClipStack itself makes no network requests.
    static let website = URL(string: "https://clipstack-beta.netlify.app/")!
    static var feedbackURL: URL { website.appending(path: "feedback.html") }
    static var privacyURL: URL { website.appending(path: "privacy.html") }

    /// SF Symbol shown in the menu bar.
    static let menuBarSymbol = "list.clipboard"
    static let menuBarPausedSymbol = "pause.circle"
}
