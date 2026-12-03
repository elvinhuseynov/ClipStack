import AppKit
import SwiftUI

/// Native settings window with toolbar-style tabs.
///
/// Built with AppKit rather than the SwiftUI `Settings` scene so it can be opened reliably from
/// an agent (menu bar only) app — including when the menu bar icon is hidden.
@MainActor
final class SettingsWindowController: NSWindowController {
    static let paneWidth: CGFloat = 560

    init(environment: AppEnvironment) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        tabs.addTabViewItem(Self.tab("General", symbol: "gearshape", GeneralSettingsPane(environment: environment)))
        tabs.addTabViewItem(Self.tab("History", symbol: "clock.arrow.circlepath", HistorySettingsPane(environment: environment)))
        tabs.addTabViewItem(Self.tab("Collections", symbol: "folder", CollectionsSettingsPane(environment: environment)))
        tabs.addTabViewItem(
            Self.tab("Screen Text", symbol: "text.viewfinder", ScreenTextSettingsPane(environment: environment)))
        tabs.addTabViewItem(Self.tab("Privacy", symbol: "hand.raised", PrivacySettingsPane(environment: environment)))
        tabs.addTabViewItem(Self.tab("Advanced", symbol: "slider.horizontal.3", AdvancedSettingsPane(environment: environment)))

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
        if !window.isVisible { window.center() }
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private static func tab<Content: View>(_ title: String, symbol: String, _ content: Content) -> NSTabViewItem {
        let controller = NSHostingController(rootView: content.frame(width: paneWidth))
        controller.sizingOptions = [.preferredContentSize]
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}
