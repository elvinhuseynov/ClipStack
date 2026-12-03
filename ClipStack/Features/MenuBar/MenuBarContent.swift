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
            .modifier(HotkeyDisplay(hotkey: settings.panelHotkey))
        Button("New Snippet…") { environment.newSnippet() }
        if settings.screenTextEnabled {
            Button("Capture Text from Screen") { environment.captureScreenText() }
                .modifier(HotkeyDisplay(hotkey: settings.screenTextHotkey))
        } else {
            Button("Capture Text from Screen…") { environment.captureScreenText() }
        }
        if settings.developerToolsEnabled {
            Button("Developer Tools…") { environment.showDevTools() }
        }

        if environment.queue.isActive {
            Divider()
            Section("Paste Queue — \(environment.queue.remaining) left") {
                Button("Paste Next: \(environment.queue.next?.title ?? "")") { environment.pasteNextInQueue() }
                    .modifier(HotkeyDisplay(hotkey: settings.queueHotkey))
                Button("Clear Queue") { environment.clearQueue() }
            }
        }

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

        if !history.collections.isEmpty {
            Menu("Collections") {
                ForEach(history.collections, id: \.collection.id) { group in
                    Menu(group.collection.name) {
                        if group.items.isEmpty {
                            Text("Empty")
                        }
                        ForEach(group.items) { item in
                            Button {
                                Task { await history.copyToClipboard(item.id) }
                            } label: {
                                Label(
                                    item.menuTitle.isEmpty ? item.kind.displayName : item.menuTitle,
                                    systemImage: item.kind.symbolName)
                            }
                        }
                    }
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
        Button("Welcome Guide…") { environment.showOnboarding() }
        Button("Send Feedback…") { environment.sendFeedback() }
        Button("Quit \(Brand.displayName)") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        let count = environment.history.totalCount
        let items = count == 1 ? "1 item" : "\(count.formatted()) items"
        return environment.settings.isMonitoringPaused ? "\(items) — Paused" : items
    }
}

/// Shows the global hotkey next to a menu item (the global registration itself is separate).
private struct HotkeyDisplay: ViewModifier {
    let hotkey: Hotkey

    func body(content: Content) -> some View {
        if let character = hotkey.menuCharacter {
            content.keyboardShortcut(KeyEquivalent(character), modifiers: Self.modifiers(hotkey.modifierFlags))
        } else {
            content
        }
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> EventModifiers {
        var result: EventModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        return result
    }
}
