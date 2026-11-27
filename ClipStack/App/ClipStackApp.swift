import SwiftUI

@main
struct ClipStackApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarIconInserted) {
            if let environment = appDelegate.environment {
                MenuBarContent(environment: environment)
            }
        } label: {
            MenuBarLabel(environment: appDelegate.environment)
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarIconInserted: Binding<Bool> {
        guard let environment = appDelegate.environment else { return .constant(false) }
        return Binding(
            get: { environment.settings.showMenuBarIcon },
            set: { environment.settings.showMenuBarIcon = $0 }
        )
    }
}
