import SwiftUI

/// The menu bar icon. Shows a distinct symbol while monitoring is paused.
struct MenuBarLabel: View {
    let environment: AppEnvironment?

    var body: some View {
        let paused = environment?.settings.isMonitoringPaused ?? false
        Image(systemName: paused ? Brand.menuBarPausedSymbol : Brand.menuBarSymbol)
            .accessibilityLabel(paused ? "\(Brand.displayName), paused" : Brand.displayName)
    }
}

/// The menu shown from the menu bar icon.
///
/// Quick access without opening the panel: pinned items and the most recent items
/// (click to copy back), plus status, pause, clear and settings.
struct MenuBarContent: View {
    let environment: AppEnvironment

    var body: some View {
        let history = environment.history
        let settings = environment.settings

        Button("Open Clipboard Panel") { environment.showPanel() }

        Text(statusLine)

        if !environment.accessStatus.isHealthy {
            Button("Clipboard Access: \(environment.accessStatus.displayName)…") {
                environment.showSettings()
            }
        }

        Divider()

        if !history.pinned.isEmpty {
            Section("Pinned") {
                ForEach(history.pinned) { item in
                    Button {
                        Task { await history.copyToClipboard(item.id) }
                    } label: {
                        Label(item.menuTitle.isEmpty ? item.kind.displayName : item.menuTitle, systemImage: item.kind.symbolName)
                    }
                    .help("Copy to the clipboard")
                }
            }
            Divider()
        }

        if history.recent.isEmpty {
            Text("No clipboard history yet")
        } else {
            Section("Recent") {
                ForEach(history.recent) { item in
                    Button {
                        Task { await history.copyToClipboard(item.id) }
                    } label: {
                        Label(
                            item.menuTitle.isEmpty ? item.kind.displayName : item.menuTitle,
                            systemImage: item.isPinned ? "pin.fill" : item.kind.symbolName)
                    }
                    .help("\(item.kind.displayName) from \(item.sourceAppName ?? "unknown app")")
                }
            }
        }

        Divider()

        Toggle(
            "Pause Monitoring",
            isOn: Binding(get: { settings.isMonitoringPaused }, set: { settings.isMonitoringPaused = $0 })
        )
        Button("Clear History…") { environment.confirmClearHistory() }
            .disabled(history.totalCount == 0)

        Divider()

        Button("Settings…") { environment.showSettings() }
            .keyboardShortcut(",")
        Button("Quit \(Brand.displayName)") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        let count = environment.history.totalCount
        let items = count == 1 ? "1 item" : "\(count.formatted()) items"
        return environment.settings.isMonitoringPaused ? "\(items) — Paused" : items
    }
}
