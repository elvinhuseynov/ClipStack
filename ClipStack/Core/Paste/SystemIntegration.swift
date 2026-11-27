import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Accessibility trust, required to post the synthetic ⌘V used for automatic pasting.
enum AccessibilityPermission {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads the user to System Settings. Never bypasses it.
    @discardableResult
    static func requestWithPrompt() -> Bool {
        // The literal value of `kAXTrustedCheckOptionPrompt` (a mutable C global that Swift 6 rejects).
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return }
        }
    }
}

enum SecureInput {
    /// True while a password field (or similar) has secure event input enabled; synthetic
    /// keystrokes are then blocked by macOS, so ClipStack falls back to copy-only.
    static var isEnabled: Bool { IsSecureEventInputEnabled() }
}

/// Finds the key code that types a character in the current keyboard layout.
enum KeyboardLayout {
    /// The key code for "v" in the current layout (e.g. it differs on Dvorak). Falls back to
    /// the ANSI position, which non-Latin layouts use for ⌘ shortcuts.
    static var pasteKeyCode: CGKeyCode {
        keyCode(for: "v") ?? CGKeyCode(kVK_ANSI_V)
    }

    static func keyCode(for character: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let target = String(character).lowercased()

        return layoutData.withUnsafeBytes { raw -> CGKeyCode? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for code in 0..<128 {
                var deadKeyState: UInt32 = 0
                var characters = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(
                    layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, characters.count, &length, &characters)
                if status == noErr, length > 0, String(utf16CodeUnits: characters, count: length).lowercased() == target {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }
}
