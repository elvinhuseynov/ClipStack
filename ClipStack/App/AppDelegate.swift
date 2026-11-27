import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `nil` while hosting unit tests, so tests never touch the real pasteboard or the user's history.
    let environment: AppEnvironment?

    override init() {
        environment = AppEnvironment.isRunningTests ? nil : AppEnvironment.makeLive()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        environment?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment?.stop()
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows Settings. This is also how the
    /// user reaches ClipStack when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        environment?.showSettings()
        return true
    }
}
