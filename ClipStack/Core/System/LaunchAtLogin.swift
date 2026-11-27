import ServiceManagement

/// Launch at login via `SMAppService.mainApp` (macOS 13+). The status always comes from the
/// system rather than a stored flag, because the user can change it in System Settings.
@MainActor
enum LaunchAtLogin {
    enum Status: Equatable {
        case enabled
        case disabled
        /// Registered, but the user must approve it in System Settings › General › Login Items.
        case requiresApproval
        case unavailable
    }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .disabled
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
