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
                    if let count = DemoMode.argument("demo-items").flatMap(Int.init) {
                        let start = ContinuousClock.now
                        await DemoMode.seedBulk(environment.repository, count: count)
                        Log.app.info(
                            "Seeded \(count, privacy: .public) demo items in \(DiagnosticsCenter.milliseconds(ContinuousClock.now - start), privacy: .public) ms"
                        )
                    }
                    await DemoMode.seed(environment.repository)
                    await environment.history.refresh()
                    environment.recognition.schedule()
                    if CommandLine.arguments.contains("--keep-panel") { environment.panel.hidesOnResignKey = false }
                    if let filter = DemoMode.argument("panel-filter").flatMap(HistoryFilter.init(rawValue:)) {
                        environment.panelModel.filter = filter
                    }
                    if let search = DemoMode.argument("panel-search") { environment.panelModel.search = search }
                    if CommandLine.arguments.contains("--show-panel") {
                        environment.showPanel()
                        if let search = DemoMode.argument("panel-search") {
                            try? await Task.sleep(for: .milliseconds(300))
                            environment.panelModel.search = search
                        }
                        if CommandLine.arguments.contains("--select-three") {
                            try? await Task.sleep(for: .milliseconds(300))
                            environment.panelModel.moveSelection(by: 1, extend: true)
                            environment.panelModel.moveSelection(by: 1, extend: true)
                        }
                        if CommandLine.arguments.contains("--show-preview") {
                            try? await Task.sleep(for: .milliseconds(300))
                            environment.panelModel.togglePreview()
                        }
                    }
                    if CommandLine.arguments.contains("--show-settings") {
                        environment.showSettings(tab: DemoMode.argument("settings-tab").flatMap(Int.init))
                    }
                    if CommandLine.arguments.contains("--new-snippet") { environment.newSnippet() }
                    if CommandLine.arguments.contains("--onboarding") { environment.showOnboarding() }
                    if let name = DemoMode.argument("devtools"), let tool = DevTool(rawValue: name) {
                        await DemoMode.prepareDevTools(environment.devToolsModel, tool: tool)
                        environment.showDevTools(tool: tool)
                    }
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
