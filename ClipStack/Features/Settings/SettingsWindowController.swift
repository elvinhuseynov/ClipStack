import AppKit
import SwiftUI

/// Native settings window with toolbar-style tabs.
///
/// Built with AppKit rather than the SwiftUI `Settings` scene so it can be opened reliably from
/// an agent (menu bar only) app — including when the menu bar icon is hidden.
@MainActor
final class SettingsWindowController: NSWindowController {
    static let paneWidth: CGFloat = 560
    /// Title bar and preference toolbar, measured; used until the window can be measured itself.
    static let estimatedChromeHeight: CGFloat = 72

    private let layout = SettingsLayout()

    init(environment: AppEnvironment) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        for pane in Self.panes(environment: environment) {
            tabs.addTabViewItem(Self.tab(pane.title, symbol: pane.symbol, pane.view, layout: layout))
        }

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("SettingsWindow")
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(tab: Int? = nil) {
        guard let window else { return }
        if let tab, let tabs = window.contentViewController as? NSTabViewController, tabs.tabViewItems.indices.contains(tab) {
            tabs.selectedTabViewItemIndex = tab
        }
        fitToScreen()
        if !window.isVisible { window.center() }
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    /// Limits panes to the screen's usable height (below the menu bar, above the Dock); a taller pane
    /// scrolls instead of running off small or scaled displays.
    private func fitToScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let content = window.contentView?.frame.height ?? 0
        let chrome = content > 0 ? max(window.frame.height - content, 0) : Self.estimatedChromeHeight
        layout.maxPaneHeight = Self.maxPaneHeight(visibleHeight: screen.visibleFrame.height, chromeHeight: chrome)
    }

    /// The tallest a pane may be on a screen with `visibleHeight` points, leaving a small margin.
    nonisolated static func maxPaneHeight(visibleHeight: CGFloat, chromeHeight: CGFloat) -> CGFloat {
        max(visibleHeight - chromeHeight - 16, 240)
    }

    /// The tabs, in order. `--settings-tab=<index>` (demo mode) counts from 0.
    static func panes(environment: AppEnvironment) -> [(title: String, symbol: String, view: AnyView)] {
        [
            ("General", "gearshape", AnyView(GeneralSettingsPane(environment: environment))),
            ("History", "clock.arrow.circlepath", AnyView(HistorySettingsPane(environment: environment))),
            ("Collections", "folder", AnyView(CollectionsSettingsPane(environment: environment))),
            ("Screen Text", "text.viewfinder", AnyView(ScreenTextSettingsPane(environment: environment))),
            ("Privacy", "hand.raised", AnyView(PrivacySettingsPane(environment: environment))),
            ("Advanced", "slider.horizontal.3", AnyView(AdvancedSettingsPane(environment: environment))),
        ]
    }

    private static func tab<Content: View>(
        _ title: String, symbol: String, _ content: Content, layout: SettingsLayout
    ) -> NSTabViewItem {
        let controller = NSHostingController(rootView: SettingsPaneContainer(layout: layout, content: content))
        controller.sizingOptions = [.preferredContentSize]
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}

/// The space available to Settings panes, updated when the window is shown.
@MainActor
@Observable
final class SettingsLayout {
    var maxPaneHeight: CGFloat = .infinity
}

/// A pane at its natural height, or scrolling when that is taller than the screen allows.
struct SettingsPaneContainer<Content: View>: View {
    let layout: SettingsLayout
    let content: Content

    var body: some View {
        ScrollView(.vertical) {
            content.frame(width: SettingsWindowController.paneWidth)
        }
        .frame(width: SettingsWindowController.paneWidth)
        .frame(maxHeight: layout.maxPaneHeight)
    }
}
