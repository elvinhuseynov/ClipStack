import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut: a physical key plus modifiers.
///
/// Named `Hotkey` (not `KeyboardShortcut`) to avoid clashing with SwiftUI's type.
struct Hotkey: Codable, Equatable, Sendable {
    /// Virtual key code (`kVK_*`), i.e. the physical key.
    var keyCode: UInt32
    /// `NSEvent.ModifierFlags` raw value, limited to ⌘ ⌥ ⌃ ⇧.
    var modifiers: UInt
    /// Display name of the key in the layout active when it was recorded, e.g. "V" or "Space".
    var key: String

    static let panelDefault = Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [.command, .shift], key: "V")
    /// ⌃⌘V: pastes the next item of the paste queue. Registered only while a queue is active.
    static let queueNextDefault = Hotkey(keyCode: UInt32(kVK_ANSI_V), modifiers: [.command, .control], key: "V")
    /// ⇧⌘2: capture text from the screen. Registered only while screen text capture is turned on.
    static let screenTextDefault = Hotkey(keyCode: UInt32(kVK_ANSI_2), modifiers: [.command, .shift], key: "2")

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.supportedModifiers).rawValue
        self.key = key
    }

    /// Creates a hotkey from a key-down event, or `nil` if the event is not a usable shortcut.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.supportedModifiers)
        let name = Self.keyName(keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers)
        self.init(keyCode: UInt32(event.keyCode), modifiers: flags, key: name)
        guard isValid else { return nil }
    }

    static let supportedModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// A global shortcut needs ⌘, ⌥ or ⌃; ⇧ alone would steal ordinary typing.
    var isValid: Bool {
        !modifierFlags.intersection([.command, .option, .control]).isEmpty && !Self.modifierKeyCodes.contains(Int(keyCode))
    }

    /// Modifiers in Carbon's format, for `RegisterEventHotKey`.
    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// Standard macOS notation, modifiers in the order ⌃⌥⇧⌘, e.g. "⇧⌘V".
    var displayString: String {
        let flags = modifierFlags
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + key
    }

    /// A single lower-case character for SwiftUI menu display, when the key has one.
    var menuCharacter: Character? {
        key.count == 1 ? key.lowercased().first : nil
    }

    private static let modifierKeyCodes: Set<Int> = [
        kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
        kVK_Control, kVK_RightControl, kVK_CapsLock, kVK_Function,
    ]

    private static let specialKeyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    static func keyName(keyCode: Int, characters: String?) -> String {
        if let special = specialKeyNames[keyCode] { return special }
        let trimmed = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "Key \(keyCode)" : trimmed
    }
}
