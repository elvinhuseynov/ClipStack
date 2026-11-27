import XCTest

@testable import ClipStack

@MainActor
final class SettingsStoreTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "ClipStackTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    func testDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        XCTAssertTrue(settings.showMenuBarIcon)
        XCTAssertEqual(settings.maxItems, 2_000)
        XCTAssertEqual(settings.retention, .month)
        XCTAssertEqual(settings.panelPosition, .bottom)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertTrue(settings.sensitiveDetectionEnabled)
        XCTAssertFalse(settings.isMonitoringPaused)
        XCTAssertEqual(settings.pollingInterval, 0.5)
        XCTAssertEqual(settings.excludedApplications, DefaultExclusions.applications)
    }

    func testValuesPersistAcrossInstances() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        settings.maxItems = 500
        settings.retention = .week
        settings.isMonitoringPaused = true
        settings.duplicateHandling = .keepOriginalPosition
        settings.pollingInterval = 1.0
        settings.sensitiveDetectionEnabled = false
        settings.panelPosition = .top
        settings.appearance = .dark
        settings.addExcludedApplication(ExcludedApplication(bundleID: "com.example.app", name: "Example"))

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.maxItems, 500)
        XCTAssertEqual(reloaded.retention, .week)
        XCTAssertTrue(reloaded.isMonitoringPaused)
        XCTAssertEqual(reloaded.duplicateHandling, .keepOriginalPosition)
        XCTAssertEqual(reloaded.pollingInterval, 1.0)
        XCTAssertFalse(reloaded.sensitiveDetectionEnabled)
        XCTAssertEqual(reloaded.panelPosition, .top)
        XCTAssertEqual(reloaded.appearance, .dark)
        XCTAssertTrue(reloaded.excludedApplications.contains { $0.bundleID == "com.example.app" })
    }

    func testPoliciesReflectSettings() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        settings.maxStorageMB = 256
        settings.retention = .forever
        settings.removeExcludedApplications(withIDs: ["com.bitwarden.desktop"])

        XCTAssertEqual(settings.retentionPolicy.maxBytes, 256 * 1024 * 1024)
        XCTAssertNil(settings.retentionPolicy.maxAge)
        XCTAssertFalse(settings.capturePolicy.excludedBundleIDs.contains("com.bitwarden.desktop"))
        XCTAssertTrue(settings.capturePolicy.excludedBundleIDs.contains("com.1password.1password"))
    }

    func testRestoreDefaultExclusionsKeepsCustomEntries() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        settings.removeExcludedApplications(withIDs: Set(DefaultExclusions.applications.map(\.bundleID)))
        settings.addExcludedApplication(ExcludedApplication(bundleID: "com.example.custom", name: "Custom"))
        settings.restoreDefaultExclusions()
        XCTAssertEqual(settings.excludedApplications.count, DefaultExclusions.applications.count + 1)
    }

    func testResetRestoresDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        settings.maxItems = 100
        settings.showMenuBarIcon = false
        settings.resetToDefaults()
        XCTAssertEqual(settings.maxItems, SettingsStore.Defaults.maxItems)
        XCTAssertTrue(settings.showMenuBarIcon)
        XCTAssertEqual(SettingsStore(defaults: defaults).maxItems, SettingsStore.Defaults.maxItems)
    }

    func testChangeCallbacks() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        var changes: [SettingsStore.Change] = []
        settings.onChange = { changes.append($0) }
        settings.pollingInterval = 2
        settings.maxItems = 10
        XCTAssertEqual(changes.count, 2)
        guard case .pollingInterval = changes[0], case .retention = changes[1] else { return XCTFail("Unexpected changes") }
    }

    func testInvalidStoredValuesFallBackToDefaults() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(-5, forKey: "settings.maxItems")
        defaults.set("bogus", forKey: "settings.retention")
        defaults.set(Data("not json".utf8), forKey: "settings.excludedApplications")
        let settings = SettingsStore(defaults: defaults)
        XCTAssertEqual(settings.maxItems, SettingsStore.Defaults.maxItems)
        XCTAssertEqual(settings.retention, SettingsStore.Defaults.retention)
        XCTAssertEqual(settings.excludedApplications, DefaultExclusions.applications)
    }
}
