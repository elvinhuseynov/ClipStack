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
| `ClipboardClassifierTests` | 22 | Kinds, link hosts, code language guesses (and prose that must not be detected as code), rich text, HTML-only, images, files, truncation |
| `ContentHasherTests` | 7 | SHA-256 known-answer test, cross-representation identity, normalization, image and file identity |
| `SensitiveContentDetectorTests` | 8 | Keys and tokens, JWT, card numbers with Luhn, entropy check, false-positive guard, scan cost on large text |
| `PrivacyFilterTests` | 7 | Marker types, exclusions, default list, processor drops secrets before persistence, size limit |
| `ClipboardMonitorTests` | 18 | Change detection, pause, markers and exclusions **with zero content reads**, self-change suppression, allowlist, image preference, multiple items, denied access, timer |
| `ClipboardRepositoryTests` | 12 | Insert, duplicate merge and move to top, keep position, **persistence across reopen**, blobs and thumbnails, multi-item restore, clear keeping pinned, orphan sweep, permissions, path-traversal guard, corrupted-store recovery |
| `RetentionTests` | 7 | Age, count and size limits, pinned preservation, repository integration |
| `SettingsStoreTests` | 7 | Defaults, persistence, policies, exclusions, reset, change callbacks, invalid stored values |
| `PasteboardRestorationTests` | 4 | Real-NSPasteboard round trip of several items and representations, writer self-marker, plain-text write |
| `CapturePipelineTests` | 4 | End to end from mock pasteboard to repository: stored, duplicate, secret never persisted, order kept |
| `PerformanceTests` | 3 | 10k-item history, processor throughput, 4000×3000 thumbnail. Timings are printed as `PERF` lines. |

Total: **99 tests**.

Search tests arrive with search in Milestone 2.

## Manual integration checklist

Not every item applies to Milestone 1: auto-paste, the shortcut and the panel come later. The **M1** column marks what can be checked now. Record results in PROGRESS.md, and do not mark anything as passed without actually running it.

Before starting: run `Scripts/setup-signing.sh`, then `Scripts/run.sh Release`. Copied items appear in menu bar icon › Recent.

| # | Scenario | Steps | Expected | M1 |
|---|---|---|---|---|
| 1 | Pasteboard permission | Copy text in any app right after first launch | macOS may ask about ClipStack pasting from other apps. Choose Allow, and Settings › Privacy shows "Always allowed". | ✅ |
| 2 | Permission denied | In System Settings, set ClipStack to Deny, then copy | Nothing is recorded. The menu shows a clipboard-access warning, and Advanced › Diagnostics counts "Pasteboard access denied". | ✅ |
| 3 | Safari | Copy text from a page; copy the address bar URL | Rich text item with formatting; Link item with the host | ✅ |
| 4 | Google Chrome | Same as 3 | Same as 3 | ✅ |
| 5 | VS Code | Copy a Swift or JS snippet | Code item. Restoring it pastes the same text. | ✅ |
| 6 | Terminal | Copy a command and multi-line output | Text or code item | ✅ |
| 7 | Finder | Copy one file, then three files | File items ("name", "name + 2 more"). Restoring and pasting in Finder duplicates the files. | ✅ |
| 8 | Notes | Copy formatted text; restore it; paste into Notes | Formatting preserved | ✅ |
| 9 | Password managers | Copy a password from 1Password, Bitwarden or Apple Passwords | Not recorded (concealed marker or exclusion) | ✅ |
| 10 | Secrets | Copy an API key or private key header from a text editor | Not recorded; skip counter "Sensitive content detected" increases | ✅ |
| 11 | Screenshots | ⌘⌃⇧4 to the clipboard | Image item with dimensions; restoring and pasting into Preview (File › New from Clipboard) works | ✅ |
| 12 | Duplicates | Copy A, B, A | Two items, A on top | ✅ |
| 13 | Restart | Quit from the menu, relaunch | History intact; content copied while quit is not imported | ✅ |
| 14 | Pause | Pause, copy, resume | Nothing recorded while paused; icon changes while paused | ✅ |
| 15 | Clear history | Menu › Clear History… | Asks for confirmation; pinned items kept when that option is on | ✅ |
| 16 | Excluded app | Exclude TextEdit, copy from it | Not recorded | ✅ |
| 17 | Hidden menu bar icon | Turn the icon off, then `open` the app | Settings window appears | ✅ |
| 18 | Sleep and wake | Sleep for 1 min, wake, copy | Capture resumes | ✅ |
| 19 | Idle CPU | Activity Monitor for 5 minutes | Under 1% CPU on average | ✅ |
| 20 | Multiple monitors | Panel on the active display | — | M2/M3 |
| 21 | Fullscreen apps and Spaces | Panel over fullscreen apps | — | M3 |
| 22 | Accessibility granted / denied | Auto-paste and fallback | — | M3 |
| 23 | Light and dark mode | Settings and menu legible in both | ✅ (Settings) | ✅ |

## Measuring performance

- **Idle CPU:** compare the process's CPU time over 60 s (`ps -o cputime= -p <pid>`), or use Activity Monitor.
- **Memory:** `footprint -p <pid>`.
- **Engine timings:** `PERF` lines in `build/test.log` after `Scripts/test.sh`.
