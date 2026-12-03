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
| `SearchQueryTests` | 6 | Words, phrases, AND semantics, term cap, `app:` `type:` `is:` tokens and aliases, unknown keys and URLs as words, absolute and relative dates |
| `ColorAndLinkClassificationTests` | 5 | Colour literals (hex, rgb, hsl, alpha) and look-alikes that are not colours; bare emails and domains as links; file names that are not links; one-line shell commands as code |
| `SearchFilterIntegrationTests` | 1 | Tokens against a real store: app name and bundle ID, type ∩ tab, date ranges, AND words, phrases, `is:pinned` |
| `CollectionsTests` | 3 | Create, rename, reorder, delete; membership (idempotent), scoped queries and search; collected items survive Clear History and retention; deleting a collection keeps its items |
| `SnippetTests` | 2 | New snippet is pinned, titled, collected and searchable; editing replaces the content (plain text) and later copies merge into it |
| `TextRecognitionTests` | 3 | Real Vision OCR on a rendered image; the scheduler indexes text, skips sensitive text, notifies, and does nothing when disabled |
| `SchemaV2MigrationTests` | 1 | A real V2 store opened with V3: pins and titles intact, search index and app search backfilled |
| `PasteQueueTests` | 2 | Advance, numbering, change callbacks; append to an active queue versus start a new one |
| `PanelMultiSelectionTests` | 8 | ⇧-arrow extend and shrink, ⌘-click toggle, Esc collapse, multi paste and queue, bulk pin, bulk delete confirmation, scope cycling into collections, membership toggling, new collection from the selection, edit is text-only, preview follows the selection |
| `JSONToolTests` | 7 | Order- and literal-preserving format and lossless minify, sorted keys, indent styles, error line/column/message for 9 malformed inputs, deep nesting rejected, summary and duplicate keys, string decoding |
| `TextDiffTests` | 6 | Insert/delete with line numbers, empty and identical texts, whitespace and case options, 50 random scripts that must rebuild both inputs, 20k-line speed, fallback for very different texts |
| `RegexToolTests` | 6 | Matches and groups (UTF-16 ranges with accents), options, helpful errors, limits and `$1` replacement, catastrophic pattern time limit, excerpts |
| `PromptTemplateAndStatisticsTests` | 2 | Placeholder parsing and filling; character, word, line, byte and longest-line counts |
| `SyntaxHighlighterTests` | 7 | Swift, JSON, SQL, shell and HTML token kinds; every language stays in bounds on malformed input; 10k-line speed and cap |
| `SnippetLibraryTests` | 4 | `is:snippet/command/sql/prompt` tokens; categories stored, filtered and turned into code; regex history search (case, newest first, files skipped, limit); full text |
| `SchemaV3MigrationTests` | 1 | A real V3 store opened with V4: snippet becomes a Text snippet, collection kept |
| `DevToolsModelTests` | 5 | Live JSON validation with error position, minify with sorted keys, language detection, compare and inspect from history, regex tester and replacement, library filter, search and prompt filling |
| `PanelDeveloperActionsTests` | 1 | ⌘T and ⌘D from the panel, two-item rule, disabled setting |
| `PayloadCipherTests` | 6 | Round trip for 0 B–300 KB, fresh nonces, compression only when it helps, tampering, header flags, wrong key and invalid format detected, keyed blob names, real Keychain create/read/delete under a throwaway service, unavailable key reported |
| `EncryptedStorageTests` | 8 | Payloads, blobs and thumbnails encrypted on disk (no plaintext in files), TIFF compression, deleted text gone from the database file after ⌘⌫ / Clear History and compaction, reopen with the same key (restart), wrong key and no key fail gracefully while metadata stays usable, existing plain history encrypted in batches with old files removed and the store compacted, compaction removes deleted text from the database file, damaged and missing files reported and deletable, unreadable images skipped by OCR |
| `StoreRecoveryTests` | 3 | Truncated store and garbage write-ahead log never prevent startup; a real V4 store migrates to V5 and is then encrypted |
| `PowerEventsTests` | 2 | Sleep and wake callbacks (repeated sleep ignored, no callbacks after stop); a change made during sleep is captured right after wake |
| `PerformanceTests` | 3 | 10k-item history including panel page and search timings, processor throughput, 4000×3000 thumbnail. Timings are printed as `PERF` lines. |

Total: **230 tests**. Since M6, every repository in the suite encrypts its payloads (`TemporaryStorage.makeRepository()`), so all storage tests exercise the encrypted path.

The global hotkey being pressed, real ⌘V delivery to other apps, and the window behaviour of the panel can't be unit-tested; they are in the manual checklist below. Panel visuals are checked with DEBUG demo mode:
`open -n build/DerivedData/Build/Products/Debug/ClipStack.app --args --demo --keep-panel --show-panel [--panel-filter=pinned] [--panel-search=revenue] [--select-three] [--show-preview] [--appearance=light|dark]`, `--show-settings --settings-tab=2`, `--new-snippet`, `--devtools=inspect|compare|regex|library`, or `--demo-items=10000` (large synthetic history for profiling).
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
| 27 | Collections | ⌘L › New Collection… on a card; add two more items with ⌘L; ⇥ to the collection chip; Clear History | Chip shows the 3 items; they survive Clear History; the menu bar Collections submenu lists them |
| 28 | Snippet | ⌘N, type a title and text, Save; search for the title; paste it | Pinned "Snippet" card; found by title; pastes the text |
| 29 | Edit | ⌘E on a text card, change the text, Save | The card shows the new text; pasting gives the new text |
| 30 | Paste together | Select 3 text cards (⇧→), ⏎ in TextEdit | All three pasted, one per line |
| 31 | Paste queue | Select 3 items including an image, ⌥⏎ in TextEdit, then ⌃⌘V twice | Each press pastes the next one; toast shows "n of 3"; the queue section in the menu bar counts down; ⌃⌘V is free again afterwards |
| 32 | Search filters | `app:safari`, `type:image`, `after:today`, `"exact phrase"` | Results narrow as described in the README |
| 33 | Text in images | Take a screenshot of text to the clipboard (⌘⌃⇧4); wait a second; search a word from it | The screenshot is found; ⌘Y shows the recognized text; Copy Text works |
| 34 | Preview | ⌘Y on text, code, image, file and colour cards; ←/→ while open | Larger preview beside the panel, following the selection; ⎋ closes it first |
| 35 | Colours and links | Copy `#4A7AF6`, `someone@example.com`, `apple.com` | Colour swatch card; link cards with the host |
| 36 | Inspect JSON | Copy a JSON response from a browser or API tool; open the panel, ⌘T | Developer Tools opens on Inspect with the JSON; "Valid JSON"; Format JSON / Minify / Sort keys work; Copy puts the output on the clipboard without a new history item |
| 37 | JSON error | Remove a comma in the input | Red status "Line …, column …"; clicking it selects the position |
| 38 | Compare | Copy two versions of a paragraph; select both cards (⇧→), ⌘D | Compare shows the older on the left and the changed lines |
| 39 | Regex history | Regex › Search History with `\b[A-Z]{2,}-\d+\b` | Items containing ticket numbers are listed newest first; Inspect opens one |
| 40 | Library and prompts | Library › New › Prompt…, text `Translate {{text}} to {{language}}`; fill the fields; Copy; paste into TextEdit | The filled-in prompt is pasted; the prompt also appears in the panel as a pinned card |
| 41 | Command snippet | New › Command…, `git status -sb` | The card is monospaced and highlighted; `is:command` finds it |
| 42 | Hide developer tools | Settings › General › Developer tools off | The menu item and context-menu entries disappear; ⌘T / ⌘D do nothing |
| 43 | Sleep and wake | Apple menu › Sleep with the panel open; wake; copy something | The panel was closed; the new copy appears in history; ⇧⌘V still works |
| 44 | Restart | Quit ClipStack from the menu; open it again | Same history, pins, snippets and collections; Settings › Privacy shows Encryption On |
| 45 | Upgrade from M5 | Install the M6 build over an M5 install that has images in history | Images still paste; Settings › Privacy shows On (and briefly "Encrypting N items"); no `-unreadable-` file in the data folder |
| 46 | Keychain | Keychain Access › login › search "ClipStack" | One "ClipStack history encryption key" item; ClipStack never asked for access (Apple Development signing) |
| 47 | Package and install | `Scripts/package.sh`; open the .dmg; drag to Applications; launch | Icon in Finder and the Dock-less app runs; `codesign -dv` shows Runtime and no `get-task-allow` |
| 48 | Uninstall | `Scripts/uninstall.sh --dry-run`, then for real on a test account | Each step asks first; afterwards no data folder, key, settings or permissions remain |
| 49 | Welcome guide | Fresh Mac account (or `defaults delete app.clipstack.ClipStack` with an empty history); launch | The guide opens; each step ticks when done (copy, ⇧⌘V); Skip and ⎋ close it; menu bar › Welcome Guide… reopens it |
| 50 | Send Feedback | Menu bar › Send Feedback…; read the report; Copy Report & Open Form; submit the form | Report shows counts/settings/versions only; the browser opens the form; pasting works; the submission appears in Netlify › Forms |
| 51 | Deleted text | Copy a unique word; delete the item (⌘⌫); quit and relaunch; `grep -c <word> ~/Library/Application\ Support/app.clipstack.ClipStack/History.store*` | 0 matches after relaunch |
| 52 | VoiceOver | ⌘F5; open the panel; move between cards; VO-⌘-Space for actions | Cards read kind, title, app and time; actions Paste, Paste as plain text, Pin, Preview, Delete work |
| 53 | Copy text from an image | Take a screenshot of some text to the clipboard (⌃⇧⌘4); open the panel; select the card; ⇧⌘C; paste into TextEdit | Toast "Text copied"; TextEdit gets the text. ⇧⌘⏎ on the card pastes it directly. A text card shows a hint instead |
| 54 | Screen text: opt-in | Menu bar › Capture Text from Screen… with the feature off | Explanation with Turn On; Turn On shows the macOS Screen Recording prompt; Settings › Screen Text shows the shortcut and "Not allowed" until granted |
| 55 | Screen text: capture | Allow Screen Recording, relaunch; open a PDF or a video; ⇧⌘2; drag over a paragraph | Dimmed overlay with the size label on every display; the text is on the clipboard and appears in history as "Screen Text"; ⎋ and a click cancel |
| 56 | Screen text: privacy | Pause monitoring; capture again. Then capture an area showing an API key | Paused: copied but not in history. API key: copied but not in history (sensitive) |
| 57 | Export | Settings › History › Export…, All history, password; then again without a password | Files saved with mode `-rw-------`; the encrypted file contains no readable text (`strings file.clipstack \| head`) |
| 58 | Import on another Mac | Import the encrypted file on a second Mac (or user account); wrong password first | Wrong password asks again; the confirmation lists items, pins, snippets, collections; afterwards pins keep their order and collections and snippets are there |
| 59 | Import twice | Import the same file again | "0 new items added", everything merged; no duplicates |
| 60 | Settings on a small screen | System Settings › Displays › "More Space" off / "Larger Text" on a 13" or 14" Mac (or a 1280×800 display); open each Settings tab | Every window fits on screen; General needs no scrolling at default scaling; taller panes scroll |

## Measuring performance

- **Idle CPU:** compare the process's CPU time over 60 s (`ps -o cputime= -p <pid>`), or use Activity Monitor.
- **Memory:** `footprint -p <pid>`.
- **Engine timings:** `PERF` lines in `build/test.log` after `Scripts/test.sh`.
- **Panel open time:** Settings › Advanced › Diagnostics ("Copy Diagnostics" includes it), or `log show --predicate 'subsystem == "app.clipstack.ClipStack"' --info | grep 'Panel opened'`.
