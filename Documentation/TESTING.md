# Testing

## Automated tests

```bash
Scripts/test.sh      # unit tests only
Scripts/verify.sh    # lint + warning-free Debug/Release builds + unit tests
```

The tests are XCTest tests, hosted by the app. When `AppEnvironment` detects XCTest it does not start, so tests never monitor or modify your real clipboard and never touch your real history:

- `MockPasteboard` replaces the pasteboard in monitor and pipeline tests. It records every payload read.
- Tests that exercise the real `NSPasteboard` code use uniquely named private pasteboards (`NSPasteboard(name:)`), never `.general`.
- Every repository test uses its own temporary on-disk store, which is deleted afterwards.
- Settings tests use isolated `UserDefaults` suites.

| Suite | Tests | Covers |
|---|---|---|
| `ClipboardClassifierTests` | 22 | Kinds, link hosts, code language guesses (and prose and SQL-like prose that must not be detected as code), rich text, HTML-only, images, files, truncation |
| `ContentHasherTests` | 7 | SHA-256 known-answer test, cross-representation identity, normalization, image and file identity |
| `SensitiveContentDetectorTests` | 8 | Keys and tokens, JWT, card numbers with Luhn, entropy check, false-positive guard, scan cost |
| `PrivacyFilterTests` | 7 | Marker types, exclusions, default list, processor drops secrets before persistence, size limit |
| `ClipboardMonitorTests` | 18 | Change detection, pause, markers and exclusions **with zero content reads**, self-change suppression, allowlist, image preference, multiple items, denied access, timer |
| `ClipboardRepositoryTests` | 12 | Insert, duplicate merge and move to top, persistence across reopen, blobs and thumbnails, multi-item restore, clear, orphan sweep, permissions, path traversal, corrupted-store recovery |
| `PinnedItemsAndQueryTests` | 10 | Pin order (append, unpin, re-pin), reorder by offset and to an index, pins survive Clear History and duplicates, titles (trim, search, clear), kind filters, search combined with filters, paging, filter cycling |
| `SchemaMigrationTests` | 1 | A real V1 store opened with the current schema: data, pins and payloads intact; pin order normalized |
| `RetentionTests` | 7 | Age, count and size limits; **pins permanent even when every limit is exceeded**; repository integration |
| `SettingsStoreTests` | 7 | Defaults, persistence, policies, exclusions, reset, change callbacks, invalid stored values |
| `SystemSettingsTests` | 2 | Hotkey, auto-paste and prompt-flag persistence; invalid stored hotkey falls back |
| `PasteboardRestorationTests` | 4 | Real-NSPasteboard round trip of several items and representations, writer self-marker, plain-text write |
| `CapturePipelineTests` | 4 | End to end from mock pasteboard to repository: stored, duplicate, secret never persisted, order kept |
| `PanelLayoutTests` | 4 | Frame inside the visible area on small, large and offset displays for every position; width cap; card sizing |
| `PanelViewModelTests` | 10 | Initial selection, clamped navigation, paging near the end, filter and search, ⌘1–⌘9 mapping and paste, double-press delete for pins, pin toggling and reorder, rename, Escape behaviour |
| `HotkeyTests` | 8 | Display order ⌃⌥⇧⌘, Carbon modifiers, validation, Codable, creation from key events, key names, real register/unregister |
| `PasteServiceTests` | 7 | Pastes into the target (activating it if needed) with the layout key code; each copy-only fallback (disabled, no Accessibility, secure input, no target, failed event); plain-text paste; never re-captured |
| `PerformanceTests` | 3 | 10k-item history including panel page and search timings, processor throughput, 4000×3000 thumbnail. Timings are printed as `PERF` lines. |

Total: **141 tests**.

The global hotkey being pressed, real ⌘V delivery to other apps, and the window behaviour of the panel can't be unit-tested; they are in the manual checklist below. Panel visuals are checked with DEBUG demo mode:
`ClipStack.app/Contents/MacOS/ClipStack --demo --show-panel [--panel-filter=pinned] [--appearance=light|dark]`.
Demo mode uses sample data in memory and never reads your clipboard.

## Manual integration checklist

Record results in PROGRESS.md, and do not mark anything as passed without actually running it.

Before starting: run `Scripts/setup-signing.sh`, then `Scripts/run.sh Release` (or install `dist/ClipStack.app`).

| # | Scenario | Steps | Expected |
|---|---|---|---|
| 1 | Pasteboard permission | Copy text in any app right after first launch | macOS may ask about ClipStack pasting from other apps. Choose Allow, and Settings › Privacy shows "Always allowed". |
| 2 | Permission denied | In System Settings, set ClipStack to Deny, then copy | Nothing is recorded; the menu shows a clipboard-access warning |
| 3 | Safari | Copy text from a page and the address bar URL; ⇧⌘V in TextEdit; paste each | Rich text keeps formatting; the link card shows the host; both paste correctly |
| 4 | Google Chrome | Same as 3 | Same as 3 |
| 5 | VS Code | Copy a snippet; paste it into another file with ⏎ and with ⇧⌘⏎ | Code card with language label; plain-text paste carries no formatting |
| 6 | Terminal | Paste a multi-line command | Pasted as-is (Terminal may warn about multi-line paste; that's expected) |
| 7 | Finder | Copy 1 and 3 files; paste into another Finder folder from the panel | File cards; the files are copied |
| 8 | Notes | Paste formatted text from history | Formatting preserved |
| 9 | Password managers | Copy a password from 1Password, Bitwarden or Apple Passwords | Not recorded |
| 10 | Password field | Focus a password field, open the panel, choose an item | Not typed automatically. The toast says secure input is on and the item is on the clipboard. |
| 11 | Screenshots | ⌘⌃⇧4 to the clipboard; paste into Preview › New from Clipboard | Image card with dimensions; pastes correctly |
| 12 | Duplicates | Copy A, B, A | Two cards, A first; pasting from the panel creates no new entry |
| 13 | Restart | Quit, relaunch | History, pins, pin order and titles intact |
| 14 | Pins | Pin 3 items (⌘P), rename one (⌘R), reorder (⌥→, drag), ⌘2 from the All tab, Clear History, wait past retention | ⌘2 pastes the second pin; pins survive Clear History; the menu bar Pinned section matches |
| 15 | Pause | Pause, copy, resume | Nothing recorded while paused |
| 16 | Global shortcut | ⇧⌘V in several apps; press again | Opens on the display with the mouse pointer; second press closes; the frontmost app stays active (its menu bar remains) |
| 17 | Custom shortcut | Settings › General: record ⌃⌥V; try ⇧⌘V and ⌃⌥V | Only the new combination works; Reset restores ⇧⌘V |
| 18 | Accessibility granted | Allow ClipStack in Privacy & Security › Accessibility; paste into TextEdit | The item is pasted into TextEdit automatically |
| 19 | Accessibility denied | Remove ClipStack from Accessibility; paste | The toast says to allow Accessibility; the item is on the clipboard; ⌘V works |
| 20 | Multiple monitors | Move the mouse to display 2, press ⇧⌘V | Panel on display 2, inside its visible area |
| 21 | Fullscreen apps and Spaces | ⇧⌘V over a fullscreen Safari and in another Space; paste | Panel appears over the fullscreen app; paste lands in it |
| 22 | Launch at login | Toggle on, log out and back in | ClipStack starts; the toggle reflects the System Settings › Login Items state |
| 23 | Sleep and wake | Sleep 1 min, wake, copy, ⇧⌘V | Capture and hotkey keep working |
| 24 | Light and dark mode | Switch the appearance setting (System, Light, Dark) | Panel and Settings legible in both |
| 25 | Reduce Motion | Accessibility › Display › Reduce Motion on; open and close the panel | No fade |
| 26 | Idle CPU | Activity Monitor for 5 minutes | Under 1% CPU on average |

## Measuring performance

- **Idle CPU:** compare the process's CPU time over 60 s (`ps -o cputime= -p <pid>`), or use Activity Monitor.
- **Memory:** `footprint -p <pid>`.
- **Engine timings:** `PERF` lines in `build/test.log` after `Scripts/test.sh`.
- **Panel open time:** Settings › Advanced › Diagnostics ("Copy Diagnostics" includes it), or `log show --predicate 'subsystem == "app.clipstack.ClipStack"' --info | grep 'Panel opened'`.
