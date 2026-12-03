import Foundation
import Observation

/// User preferences, persisted in `UserDefaults`.
///
/// Defaults are chosen so that nothing needs configuring before first use.
@MainActor
@Observable
final class SettingsStore {
    enum Change: Sendable {
        case menuBarIcon
        case appearance
        case panel
        case hotkey
        case paste
        case recognition
        case screenText
        case developerTools
        case monitoring
        case pollingInterval
        case capture
        case retention
    }

    enum Defaults {
        static let showMenuBarIcon = true
        static let maxItems = 2_000
        static let maxStorageMB = 512
        static let retention = RetentionPeriod.month
        static let panelPosition = PanelPosition.bottom
        static let appearance = AppearancePreference.system
        static let panelHotkey = Hotkey.panelDefault
        static let autoPaste = true
        static let queueHotkey = Hotkey.queueNextDefault
        static let recognizeText = true
        /// Screen text capture needs Screen Recording permission, so it is opt-in.
        static let screenTextEnabled = false
        static let screenTextHotkey = Hotkey.screenTextDefault
        static let developerTools = true
        static let duplicateHandling = DuplicateHandling.moveToTop
        static let sensitiveDetection = true
        static let pollingInterval: TimeInterval = 0.5
        static let maxCaptureMB = 50
    }

    static let maxItemsOptions = [100, 500, 1_000, 2_000, 5_000, 10_000]
    static let maxStorageOptionsMB = [128, 256, 512, 1_024, 2_048, 5_120]
    static let pollingIntervalOptions: [TimeInterval] = [0.25, 0.5, 1.0, 2.0]

    private enum Key {
        static let prefix = "settings."
        static let showMenuBarIcon = prefix + "showMenuBarIcon"
        static let maxItems = prefix + "maxItems"
        static let maxStorageMB = prefix + "maxStorageMB"
        static let retention = prefix + "retention"
        static let panelPosition = prefix + "panelPosition"
        static let appearance = prefix + "appearance"
        static let panelHotkey = prefix + "panelHotkey"
        static let autoPaste = prefix + "autoPaste"
        static let queueHotkey = prefix + "queueHotkey"
        static let recognizeText = prefix + "recognizeText"
        static let screenTextEnabled = prefix + "screenTextEnabled"
        static let screenTextHotkey = prefix + "screenTextHotkey"
        static let developerTools = prefix + "developerTools"
        static let hasPromptedForAccessibility = prefix + "hasPromptedForAccessibility"
        static let hasCompletedOnboarding = prefix + "hasCompletedOnboarding"
        static let duplicateHandling = prefix + "duplicateHandling"
        static let excludedApplications = prefix + "excludedApplications"
        static let sensitiveDetection = prefix + "sensitiveDetection"
        static let isMonitoringPaused = prefix + "isMonitoringPaused"
        static let pollingInterval = prefix + "pollingInterval"

        static let all = [
            showMenuBarIcon, maxItems, maxStorageMB, retention, duplicateHandling, panelPosition, appearance, panelHotkey,
            autoPaste, queueHotkey, recognizeText, screenTextEnabled, screenTextHotkey, developerTools,
            excludedApplications, sensitiveDetection, isMonitoringPaused, pollingInterval,
        ]
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Called after a setting changes. Used by the composition root to reconfigure services.
    @ObservationIgnored var onChange: ((Change) -> Void)?

    var showMenuBarIcon: Bool {
        didSet { store(showMenuBarIcon, Key.showMenuBarIcon, .menuBarIcon) }
    }
    var maxItems: Int {
        didSet { store(maxItems, Key.maxItems, .retention) }
    }
    var maxStorageMB: Int {
        didSet { store(maxStorageMB, Key.maxStorageMB, .retention) }
    }
    var retention: RetentionPeriod {
        didSet { store(retention.rawValue, Key.retention, .retention) }
    }
    var panelPosition: PanelPosition {
        didSet { store(panelPosition.rawValue, Key.panelPosition, .panel) }
    }
    var appearance: AppearancePreference {
        didSet { store(appearance.rawValue, Key.appearance, .appearance) }
    }
    /// Global shortcut that opens and closes the clipboard panel.
    var panelHotkey: Hotkey {
        didSet { store(try? JSONEncoder().encode(panelHotkey), Key.panelHotkey, .hotkey) }
    }
    /// Paste into the previous app after choosing an item (needs Accessibility); otherwise copy only.
    var autoPaste: Bool {
        didSet { store(autoPaste, Key.autoPaste, .paste) }
    }
    /// Global shortcut that pastes the next item of an active paste queue.
    var queueHotkey: Hotkey {
        didSet { store(try? JSONEncoder().encode(queueHotkey), Key.queueHotkey, .hotkey) }
    }
    /// Recognise text in copied images (on-device) so they can be found by search.
    var recognizeText: Bool {
        didSet { store(recognizeText, Key.recognizeText, .recognition) }
    }
    /// Capture text from any area of the screen with a global shortcut (needs Screen Recording permission).
    var screenTextEnabled: Bool {
        didSet { store(screenTextEnabled, Key.screenTextEnabled, .screenText) }
    }
    /// Global shortcut that starts screen text capture.
    var screenTextHotkey: Hotkey {
        didSet { store(try? JSONEncoder().encode(screenTextHotkey), Key.screenTextHotkey, .hotkey) }
    }
    /// Show Developer Tools (JSON, compare, regex, command/SQL/prompt library) in menus and the panel's context menu.
    var developerToolsEnabled: Bool {
        didSet { store(developerToolsEnabled, Key.developerTools, .developerTools) }
    }
    /// The welcome guide was finished or skipped. Not affected by Reset Settings.
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Key.hasCompletedOnboarding) }
    }
    /// The Accessibility prompt is shown automatically at most once; afterwards only from Settings.
    var hasPromptedForAccessibility: Bool {
        didSet { store(hasPromptedForAccessibility, Key.hasPromptedForAccessibility, .paste) }
    }
    var duplicateHandling: DuplicateHandling {
        didSet { store(duplicateHandling.rawValue, Key.duplicateHandling, .capture) }
    }
    var excludedApplications: [ExcludedApplication] {
        didSet {
            let data = try? JSONEncoder().encode(excludedApplications)
            store(data, Key.excludedApplications, .capture)
        }
    }
    var sensitiveDetectionEnabled: Bool {
        didSet { store(sensitiveDetectionEnabled, Key.sensitiveDetection, .capture) }
    }
    /// Persisted deliberately: if the user paused capture, a restart must not silently resume it.
    var isMonitoringPaused: Bool {
        didSet { store(isMonitoringPaused, Key.isMonitoringPaused, .monitoring) }
    }
    var pollingInterval: TimeInterval {
        didSet { store(pollingInterval, Key.pollingInterval, .pollingInterval) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showMenuBarIcon = defaults.object(forKey: Key.showMenuBarIcon) as? Bool ?? Defaults.showMenuBarIcon
        maxItems = Self.positive(defaults.object(forKey: Key.maxItems) as? Int) ?? Defaults.maxItems
        maxStorageMB = Self.positive(defaults.object(forKey: Key.maxStorageMB) as? Int) ?? Defaults.maxStorageMB
        retention = (defaults.string(forKey: Key.retention)).flatMap(RetentionPeriod.init(rawValue:)) ?? Defaults.retention
        panelPosition =
            (defaults.string(forKey: Key.panelPosition)).flatMap(PanelPosition.init(rawValue:)) ?? Defaults.panelPosition
        appearance =
            (defaults.string(forKey: Key.appearance)).flatMap(AppearancePreference.init(rawValue:)) ?? Defaults.appearance
        duplicateHandling =
            (defaults.string(forKey: Key.duplicateHandling)).flatMap(DuplicateHandling.init(rawValue:))
            ?? Defaults.duplicateHandling
        if let data = defaults.data(forKey: Key.excludedApplications),
            let decoded = try? JSONDecoder().decode([ExcludedApplication].self, from: data)
        {
            excludedApplications = decoded
        } else {
            excludedApplications = DefaultExclusions.applications
        }
        sensitiveDetectionEnabled = defaults.object(forKey: Key.sensitiveDetection) as? Bool ?? Defaults.sensitiveDetection
        if let data = defaults.data(forKey: Key.panelHotkey), let hotkey = try? JSONDecoder().decode(Hotkey.self, from: data),
            hotkey.isValid
        {
            panelHotkey = hotkey
        } else {
            panelHotkey = Defaults.panelHotkey
        }
        autoPaste = defaults.object(forKey: Key.autoPaste) as? Bool ?? Defaults.autoPaste
        if let data = defaults.data(forKey: Key.queueHotkey), let hotkey = try? JSONDecoder().decode(Hotkey.self, from: data),
            hotkey.isValid
        {
            queueHotkey = hotkey
        } else {
            queueHotkey = Defaults.queueHotkey
        }
        recognizeText = defaults.object(forKey: Key.recognizeText) as? Bool ?? Defaults.recognizeText
        screenTextEnabled = defaults.object(forKey: Key.screenTextEnabled) as? Bool ?? Defaults.screenTextEnabled
        if let data = defaults.data(forKey: Key.screenTextHotkey),
            let hotkey = try? JSONDecoder().decode(Hotkey.self, from: data), hotkey.isValid
        {
            screenTextHotkey = hotkey
        } else {
            screenTextHotkey = Defaults.screenTextHotkey
        }
        developerToolsEnabled = defaults.object(forKey: Key.developerTools) as? Bool ?? Defaults.developerTools
        hasPromptedForAccessibility = defaults.bool(forKey: Key.hasPromptedForAccessibility)
        hasCompletedOnboarding = defaults.bool(forKey: Key.hasCompletedOnboarding)
        isMonitoringPaused = defaults.object(forKey: Key.isMonitoringPaused) as? Bool ?? false
        let interval = defaults.object(forKey: Key.pollingInterval) as? Double ?? Defaults.pollingInterval
        pollingInterval = min(max(interval, 0.1), 5.0)
    }

    var capturePolicy: CapturePolicy {
        CapturePolicy(
            isPaused: isMonitoringPaused,
            excludedBundleIDs: Set(excludedApplications.map(\.bundleID)),
            detectSensitiveContent: sensitiveDetectionEnabled,
            maxCaptureBytes: Defaults.maxCaptureMB * 1024 * 1024,
            duplicateHandling: duplicateHandling
        )
    }

    var retentionPolicy: RetentionPolicy {
        RetentionPolicy(
            maxItems: maxItems,
            maxAge: retention.maxAge,
            maxBytes: maxStorageMB * 1024 * 1024
        )
    }

    func addExcludedApplication(_ application: ExcludedApplication) {
        guard !excludedApplications.contains(where: { $0.bundleID == application.bundleID }) else { return }
        excludedApplications.append(application)
        excludedApplications.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func removeExcludedApplications(withIDs ids: Set<String>) {
        excludedApplications.removeAll { ids.contains($0.bundleID) }
    }

    func restoreDefaultExclusions() {
        var merged = excludedApplications
        for application in DefaultExclusions.applications where !merged.contains(where: { $0.bundleID == application.bundleID }) {
            merged.append(application)
        }
        excludedApplications = merged.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Restores every setting to its default value.
    func resetToDefaults() {
        for key in Key.all { defaults.removeObject(forKey: key) }
        showMenuBarIcon = Defaults.showMenuBarIcon
        maxItems = Defaults.maxItems
        maxStorageMB = Defaults.maxStorageMB
        retention = Defaults.retention
        panelPosition = Defaults.panelPosition
        appearance = Defaults.appearance
        panelHotkey = Defaults.panelHotkey
        autoPaste = Defaults.autoPaste
        queueHotkey = Defaults.queueHotkey
        recognizeText = Defaults.recognizeText
        screenTextEnabled = Defaults.screenTextEnabled
        screenTextHotkey = Defaults.screenTextHotkey
        developerToolsEnabled = Defaults.developerTools
        duplicateHandling = Defaults.duplicateHandling
        excludedApplications = DefaultExclusions.applications
        sensitiveDetectionEnabled = Defaults.sensitiveDetection
        isMonitoringPaused = false
        pollingInterval = Defaults.pollingInterval
    }

    private func store(_ value: Any?, _ key: String, _ change: Change) {
        defaults.set(value, forKey: key)
        onChange?(change)
    }

    private static func positive(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }
}
