import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `nil` while hosting unit tests, so tests never touch the real pasteboard or the user's history.
    let environment: AppEnvironment?

    override init() {
        if AppEnvironment.isRunningTests {
            environment = nil
        } else {
            #if DEBUG
                environment = DemoMode.isRequested ? DemoMode.makeEnvironment() : AppEnvironment.makeLive()
            #else
                environment = AppEnvironment.makeLive()
            #endif
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let environment else { return }
        environment.start()
        #if DEBUG
            if environment.isDemo {
                Task {
                    await DemoMode.seed(environment.repository)
                    await environment.history.refresh()
                    if let filter = DemoMode.argument("panel-filter").flatMap(HistoryFilter.init(rawValue:)) {
                        environment.panelModel.filter = filter
                    }
                    if CommandLine.arguments.contains("--show-panel") { environment.showPanel() }
                    if CommandLine.arguments.contains("--show-settings") { environment.showSettings() }
                    if CommandLine.arguments.contains("--panel-benchmark") {
                        // Opens and closes the panel repeatedly; open times are logged ("Panel opened in …").
                        for _ in 0..<5 {
                            environment.showPanel()
                            try? await Task.sleep(for: .milliseconds(600))
                            environment.panel.hide()
                            try? await Task.sleep(for: .milliseconds(400))
                        }
                    }
                }
            }
        #endif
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
