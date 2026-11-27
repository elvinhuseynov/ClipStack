import Foundation

/// Applications excluded from capture by default.
///
/// Most password managers also mark their pasteboard writes as concealed, which ClipStack
/// honours independently. This list is a second line of defence. Bundle identifiers are
/// best-effort and may change between vendor releases.
enum DefaultExclusions {
    static let applications: [ExcludedApplication] = [
        ExcludedApplication(bundleID: "com.1password.1password", name: "1Password"),
        ExcludedApplication(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        ExcludedApplication(bundleID: "com.apple.Passwords", name: "Passwords"),
        ExcludedApplication(bundleID: "com.apple.keychainaccess", name: "Keychain Access"),
        ExcludedApplication(bundleID: "com.bitwarden.desktop", name: "Bitwarden"),
        ExcludedApplication(bundleID: "com.dashlane.dashlanephonefinal", name: "Dashlane"),
        ExcludedApplication(bundleID: "in.sinew.Enpass-Desktop", name: "Enpass"),
        ExcludedApplication(bundleID: "org.keepassxc.keepassxc", name: "KeePassXC"),
        ExcludedApplication(bundleID: "com.lastpass.LastPass", name: "LastPass"),
        ExcludedApplication(bundleID: "com.hicknhacksoftware.MacPass", name: "MacPass"),
        ExcludedApplication(bundleID: "com.nordsec.nordpass", name: "NordPass"),
        ExcludedApplication(bundleID: "me.proton.pass.electron", name: "Proton Pass"),
        ExcludedApplication(bundleID: "com.markmcguill.strongbox.mac", name: "Strongbox"),
    ]
}
