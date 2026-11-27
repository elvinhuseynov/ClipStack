import AppKit
import Carbon.HIToolbox
import XCTest

@testable import ClipStack

final class HotkeyTests: XCTestCase {
    func testDefaultIsCommandShiftV() {
        let hotkey = Hotkey.panelDefault
        XCTAssertEqual(hotkey.displayString, "⇧⌘V")
        XCTAssertEqual(hotkey.keyCode, UInt32(kVK_ANSI_V))
        XCTAssertEqual(hotkey.carbonModifiers, UInt32(cmdKey | shiftKey))
        XCTAssertTrue(hotkey.isValid)
        XCTAssertEqual(hotkey.menuCharacter, "v")
    }

    func testDisplayOrderFollowsMacConvention() {
        let hotkey = Hotkey(keyCode: UInt32(kVK_Space), modifiers: [.command, .option, .control, .shift], key: "Space")
        XCTAssertEqual(hotkey.displayString, "⌃⌥⇧⌘Space")
        XCTAssertEqual(hotkey.carbonModifiers, UInt32(cmdKey | optionKey | controlKey | shiftKey))
        XCTAssertNil(hotkey.menuCharacter)
    }

    func testValidation() {
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [], key: "V").isValid)
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [.shift], key: "V").isValid, "⇧ alone would steal typing")
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_Command), modifiers: [.command], key: "⌘").isValid, "Modifier keys alone")
        XCTAssertTrue(Hotkey(keyCode: UInt32(kVK_ANSI_C), modifiers: [.option], key: "C").isValid)
    }

    func testUnsupportedModifiersAreDropped() {
        let hotkey = Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [.command, .capsLock, .function], key: "V")
        XCTAssertEqual(hotkey.modifierFlags, [.command])
    }

    func testCodableRoundTrip() throws {
        let hotkey = Hotkey(keyCode: UInt32(kVK_F19), modifiers: [.control, .option], key: "F19")
        let decoded = try JSONDecoder().decode(Hotkey.self, from: JSONEncoder().encode(hotkey))
        XCTAssertEqual(decoded, hotkey)
    }

    func testCreationFromKeyEvent() throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0,
                context: nil, characters: "k", charactersIgnoringModifiers: "k", isARepeat: false,
                keyCode: UInt16(kVK_ANSI_K)))
        let hotkey = try XCTUnwrap(Hotkey(event: event))
        XCTAssertEqual(hotkey.displayString, "⌥⌘K")

        let plain = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
        XCTAssertNil(Hotkey(event: plain), "A shortcut without ⌘, ⌥ or ⌃ is rejected")
    }

    func testSpecialKeyNames() {
        XCTAssertEqual(Hotkey.keyName(keyCode: kVK_Space, characters: " "), "Space")
        XCTAssertEqual(Hotkey.keyName(keyCode: kVK_F5, characters: nil), "F5")
        XCTAssertEqual(Hotkey.keyName(keyCode: kVK_ANSI_A, characters: "a"), "A")
    }

    @MainActor
    func testRegistrationAndUnregistration() throws {
        // An unusual combination that no other app is likely to own.
        let service = HotkeyService()
        let hotkey = Hotkey(keyCode: UInt32(kVK_F19), modifiers: [.command, .option, .control, .shift], key: "F19")
        try service.register(hotkey, for: .panel)
        XCTAssertEqual(service.registered[.panel], hotkey)

        let second = Hotkey(keyCode: UInt32(kVK_F18), modifiers: [.command, .option, .control, .shift], key: "F18")
        try service.register(second, for: .queueNext)
        XCTAssertEqual(service.registered.count, 2)
        XCTAssertThrowsError(try service.register(hotkey, for: .queueNext), "One combination cannot serve two slots")

        service.unregister(.panel)
        XCTAssertNil(service.registered[.panel])
        service.unregisterAll()
        XCTAssertTrue(service.registered.isEmpty)

        XCTAssertThrowsError(try service.register(Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [], key: "V")))
    }
}

@MainActor
final class PasteServiceTests: XCTestCase {
    private final class MockPoster: PasteEventPosting {
        var posted: [CGKeyCode] = []
        var succeeds = true
        func postPaste(keyCode: CGKeyCode) -> Bool {
            posted.append(keyCode)
            return succeeds
        }
    }

    private final class MockTarget: PasteTarget {
        var isActive: Bool
        var activations = 0
        init(isActive: Bool) { self.isActive = isActive }
        func activate() {
            activations += 1
            isActive = true
        }
    }

    private struct Harness {
        let pasteboard: MockPasteboard
        let monitor: ClipboardMonitor
        let poster: MockPoster
        let service: PasteService
    }

    private func makeHarness(trusted: Bool = true, secureInput: Bool = false) -> Harness {
        let pasteboard = MockPasteboard()
        let monitor = ClipboardMonitor(pasteboard: pasteboard, policy: { .testDefault }, frontmostApplication: { nil })
        let writer = PasteboardWriter(pasteboard: pasteboard, monitor: monitor)
        let poster = MockPoster()
        let service = PasteService(
            writer: writer, poster: poster, isTrusted: { trusted }, isSecureInput: { secureInput },
            pasteKeyCode: { 42 }, settleDelay: .zero)
        return Harness(pasteboard: pasteboard, monitor: monitor, poster: poster, service: service)
    }

    func testPastesIntoInactiveTargetAfterActivatingIt() async {
        let harness = makeHarness()
        let target = MockTarget(isActive: false)
        let outcome = await harness.service.paste(Fixtures.richText("Hello"), plainText: false, target: target, autoPaste: true)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(target.activations, 1)
        XCTAssertEqual(harness.poster.posted, [42], "Uses the layout's key code for V")
        XCTAssertTrue(harness.pasteboard.items[0].contains { $0.type == PasteboardTypes.rtf }, "Original formats are restored")
        XCTAssertEqual(harness.monitor.poll(), .skipped(.selfGenerated), "Pasting never creates a history entry")
    }

    func testActiveTargetIsNotReactivated() async {
        let harness = makeHarness()
        let target = MockTarget(isActive: true)
        _ = await harness.service.paste(Fixtures.text("x"), plainText: false, target: target, autoPaste: true)
        XCTAssertEqual(target.activations, 0)
    }

    func testCopyOnlyFallbacks() async {
        let cases: [(Harness, PasteTarget?, Bool, PasteService.Outcome)] = [
            (makeHarness(), MockTarget(isActive: true), false, .copiedOnly(.autoPasteDisabled)),
            (makeHarness(trusted: false), MockTarget(isActive: true), true, .copiedOnly(.accessibilityNotGranted)),
            (makeHarness(secureInput: true), MockTarget(isActive: true), true, .copiedOnly(.secureInput)),
            (makeHarness(), nil, true, .copiedOnly(.noTarget)),
        ]
        for (harness, target, autoPaste, expected) in cases {
            let outcome = await harness.service.paste(
                Fixtures.text("copied"), plainText: false, target: target, autoPaste: autoPaste)
            XCTAssertEqual(outcome, expected)
            XCTAssertTrue(harness.poster.posted.isEmpty, "No keystroke for \(expected)")
            XCTAssertEqual(harness.pasteboard.items.first?.first?.data, Data("copied".utf8), "Item is on the clipboard")
            XCTAssertNotNil(outcome.toastMessage)
        }
    }

    func testFailedKeystrokeFallsBackToCopy() async {
        let harness = makeHarness()
        harness.poster.succeeds = false
        let outcome = await harness.service.paste(
            Fixtures.text("x"), plainText: false, target: MockTarget(isActive: true), autoPaste: true)
        XCTAssertEqual(outcome, .copiedOnly(.eventFailed))
    }

    func testPlainTextPasteWritesOnlyPlainText() async {
        let harness = makeHarness()
        let outcome = await harness.service.paste(
            Fixtures.richText("Formatted"), plainText: true, target: MockTarget(isActive: true), autoPaste: true)
        XCTAssertEqual(outcome, .pasted)
        let types = harness.pasteboard.items.flatMap { $0.map(\.type) }
        XCTAssertEqual(Set(types), [PasteboardTypes.plainText, PasteboardTypes.selfGenerated])
    }

    func testEmptyItemFails() async {
        let harness = makeHarness()
        let outcome = await harness.service.paste([], plainText: false, target: MockTarget(isActive: true), autoPaste: true)
        XCTAssertEqual(outcome, .failed)
        XCTAssertNil(PasteService.Outcome.pasted.toastMessage)
    }

    func testKeyboardLayoutResolvesAPasteKey() {
        XCTAssertLessThan(KeyboardLayout.pasteKeyCode, 128)
    }
}

@MainActor
final class SystemSettingsTests: XCTestCase {
    func testHotkeyAndPasteSettingsPersist() {
        let name = "ClipStackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = SettingsStore(defaults: defaults)
        XCTAssertEqual(settings.panelHotkey, .panelDefault)
        XCTAssertTrue(settings.autoPaste)
        XCTAssertFalse(settings.hasPromptedForAccessibility)

        let custom = Hotkey(keyCode: UInt32(kVK_ANSI_B), modifiers: [.control, .option], key: "B")
        settings.panelHotkey = custom
        settings.autoPaste = false
        settings.hasPromptedForAccessibility = true

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.panelHotkey, custom)
        XCTAssertFalse(reloaded.autoPaste)
        XCTAssertTrue(reloaded.hasPromptedForAccessibility)

        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.panelHotkey, .panelDefault)
        XCTAssertTrue(reloaded.autoPaste)
    }

    func testInvalidStoredHotkeyFallsBackToDefault() throws {
        let name = "ClipStackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let invalid = Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [], key: "V")
        defaults.set(try JSONEncoder().encode(invalid), forKey: "settings.panelHotkey")
        XCTAssertEqual(SettingsStore(defaults: defaults).panelHotkey, .panelDefault)
    }
}
