# Progress

## 2026-12-03: Export dialog fix (after beta 0.2.0 (3))

- Reported by the user: after cancelling, Export asked for the password and its confirmation all over again.
- Return in the Password field now moves to Confirm password instead of pressing Export… with the confirmation empty (which showed "The passwords don't match").
- Cancelling the save panel goes back to the export options with the scope and both passwords kept. A mismatch clears only the confirmation, and typing resumes in the first empty field.
- Passwords are still not remembered between separate exports (cancelling the options dialog forgets them).
- Tests: `ExportOptionsFormTests` (Return moves focus, focus after a mismatch).
- Released as beta 0.2.0 (4), GitHub prerelease `v0.2.0-beta.4` (SHA-256 `14088340f8d14a0c928980b4d1eae1a8d49098c96cdaccbc2cdf4876eb7819af`), built from 79deaac.

## 2026-12-03: Beta 0.2.0 (3) released

- GitHub prerelease `v0.2.0-beta.3` (asset `ClipStack.dmg`, SHA-256 `7a450dd693ee145a4a2b4991ae6735a7e109f3de3127895f758cad13eb1a257b`), built from f600fee. It includes image Copy Text, opt-in screen text capture, export/import and Settings that fit the screen.
- Website: download button, checksum and `/downloads/ClipStack.dmg` redirect point at the new asset. Changelog entry added; privacy policy (effective 3 December 2026) covers Screen Recording and export files; FAQ answers both and lists Screen Recording in the uninstall steps.
- `Scripts/release-site.sh`: uploads a copy named `ClipStack.dmg` (gh's `#label` suffix only sets a display label, so the first upload was named `ClipStack-0.2.0.dmg` and was renamed through the API), and waits for GitHub to compute the asset digest before comparing it.

## 2026-12-03: Settings fit the screen (post-beta)

### Done
- **General is 792 pt instead of 949 pt** (window 868 pt instead of 1021 pt), so it fits 13" and 14" MacBooks at default scaling without scrolling. Nothing was removed: Launch at login joined the menu bar icon section, Developer tools is one row (Open… + switch), the version moved into a footer, two footers are shorter (D49).
- **Every Settings pane is capped at the screen's usable height** and scrolls when taller (Privacy and Advanced on 13" screens, any pane with larger text). Panes that fit are unchanged.
- The tab list is defined once (`SettingsWindowController.panes`).

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **253/253 tests** (new: capped panes take the screen height, short panes keep theirs, minimum height).
- All six panes measured offscreen (natural and capped at 600 pt) and General rendered in light and dark. Live demo-mode windows: General 868, Privacy 920, Advanced 924, Screen Text 201, Collections 468 pt on a 16" display (not capped there).

### Not verified
- Scrolling on a real small screen (TESTING.md row 60): this Mac's displays have room for every pane.

## 2026-12-03: Text capture and export/import (post-beta)

### Done
- **Copy text from images (D46).**
  - ⇧⌘C in the panel, or right-click › Copy Text, copies the text in the selected image.
  - ⇧⌘⏎ on an image pastes its text.
  - Uses the stored recognition result, or recognizes the image on demand (indexing off, pending, skipped, or capped). On-demand text isn't stored.
  - The footer shows the ⇧⌘C hint when an image is selected.
- **Screen text capture, opt-in (D47).**
  - New Settings › Screen Text tab: on/off (off by default), a shortcut (⇧⌘2), "Capture Text…" to try it, and the Screen Recording status with Allow….
  - Menu bar › Capture Text from Screen; when the feature is off it explains and offers Turn On.
  - A dimmed overlay on every display with a size label; ⎋, a click or switching apps cancels.
  - ScreenCaptureKit captures only the dragged rectangle, without ClipStack's windows; Vision recognizes it; the text is copied and recorded as "Screen Text" through the normal pipeline. The image is never stored.
- **Export and import (D48).**
  - Settings › History › Export…: all history or only pinned items, snippets and collections; password encryption on by default (PBKDF2 600k + AES-256-GCM); file mode 0600.
  - Import…: password prompt (retries), a confirmation with counts and a retention warning, then a merging import. Nothing is deleted; duplicates merge; pins are appended in exported order; collections match by identity, then name.
- Docs: README, PRIVACY (Screen Recording, export files), SECURITY (storage map and threat model rows), DECISIONS D46–D48, ROADMAP, TESTING rows 53–59, INSTALL and `uninstall.sh` (Screen Recording reset).

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **252/252 tests** (22 new):
  - image text: stored vs on-demand recognition, nothing stored on demand, real Vision recognition, panel action only for images;
  - screen regions: coordinate conversion on main and offset secondary displays, clipping, rejecting clicks; recognition from a decoded image; settings opt-in, persistence and reset;
  - export file: plain and encrypted round trips, no plaintext in encrypted files, Unicode-normalized passwords, wrong or missing password, tampered ciphertext and header, truncated or bit-flipped plain files, foreign files, newer versions;
  - export and import: everything survives (pin order, titles, rich text, snippet type, collections, recognized text, thumbnails, identical payloads, encrypted at rest), permanent-only scope, merging into existing history, importing twice, unreadable items skipped.
- Settings › Screen Text, Settings › History and the export form rendered offscreen in light and dark and inspected. The General pane is unchanged (949 pt).

### Not verified
- The selection overlay and an actual screen capture: the build environment has no Screen Recording permission. Needs TESTING.md rows 54–56 on a real Mac.
- Export and import through the real dialogs, and ⇧⌘C writing to the real clipboard (tests never touch your clipboard): rows 53, 57–59.
- Not deployed to the live app or website, and the build number is unchanged.

## 2026-11-30: Safe private beta (milestone M1 of the launch plan)

Based on the review in `ClipStack_Improvement_and_Launch_Plan.docx`; no new features.

### Done
- **P0.2 Storage audit.**
  - `Documentation/SECURITY.md`: a storage map of every file, the Keychain item, settings, logs and memory, saying for each what's encrypted and when it's removed, plus a threat model with residual risks.
  - Deleting items (⌘⌫) and Clear History now request database compaction at the next launch, so deleted text, including its readable search text, leaves the file.
  - The logs were checked: every logged value is a count, kind, timing or error type.
- **P0.4 Feedback.**
  - Menu bar › Send Feedback… and Settings › Advanced › Send Feedback… show the diagnostics report first. It contains no clipboard content, no paths and no identifiers.
  - The report can be copied, then the website's feedback form opens. That form is a Netlify Form with a honeypot field against spam and an optional email field.
- **P1.2 Welcome guide** on first launch, shown only when history is empty:
  - copy, open the panel and pick-and-paste, each ticking itself when done;
  - an explanation of local storage and an optional Accessibility button;
  - Skip at any time; menu bar › Welcome Guide… reopens it.
- **P1.3 Accessibility.**
  - Cards now have VoiceOver actions: paste, paste as plain text, pin or unpin, preview, delete.
  - Decorative icons in Developer Tools are hidden from VoiceOver.
  - The guide works fully with the keyboard (⏎ continues, ⎋ skips).
- **P1.6 Credibility.** The website now has a privacy policy, a FAQ with known limitations, a changelog, the feedback form with a thank-you page, and a navigation bar on every page. One claim was corrected: secret detection covers keys, tokens and card numbers, not ordinary passwords.
- Build number 2.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **230/230 tests** (new: deleted text is absent from the database file after compaction).
- Screenshots of the welcome guide (3 steps, light and dark).
- New website pages rendered in headless Chrome; all internal links resolve.

### Not verified
- Netlify form submission: needs form detection enabled in the Netlify dashboard and a deploy.
- Real VoiceOver use, and rows 49–52 of TESTING.md.
- Notarization (P0.1) is still blocked on the Apple Developer membership.

## 2026-11-29: Milestone 6, performance, privacy and release

### Done
- **Encryption at rest:**
  - AES-256-GCM for every stored payload and thumbnail. Payloads that compress well are LZFSE-compressed first.
  - The key lives in the login Keychain; HKDF subkeys; HMAC file names.
  - Schema V5 flags. Existing history is encrypted in background batches, and the store is compacted at the next launch.
  - Settings › Privacy shows the status and exactly what isn't encrypted.
  - Without a key ClipStack keeps working and says so.
- **Image storage:** lossless compression before encryption. Uncompressed TIFF shrinks dramatically (4.3 MB → 16 KB for a screenshot-like image); PNG and JPEG are stored as they are. Deduplication is unchanged.
- **Error handling:**
  - Damaged, missing or undecryptable data gives a specific toast and a preview message, and the item can still be deleted.
  - OCR skips unreadable images.
  - Storage errors (for example, disk full) are described without content and shown in Settings › Advanced › Diagnostics.
  - The queue tells apart a deleted item and an unreadable one.
- **Sleep and wake:** polling and OCR stop before sleep and the panel closes. On wake ClipStack resumes and checks the clipboard immediately.
- **Release build:**
  - New app icon (vector-drawn by `Scripts/make-icon.swift`).
  - Stripped symbols (dSYM kept) and no `get-task-allow`: 15 MB → 5.8 MB universal.
  - `Scripts/package.sh` now also builds a drag-to-Applications `.dmg`.
- **Install and uninstall:** `Documentation/INSTALL.md`, `Documentation/DISTRIBUTION.md`, and `Scripts/uninstall.sh` (asks before each step; `--dry-run`, `--keep-data`).
- **Profiling support:** DEBUG `--demo-items=N` seeds a large synthetic history for live measurements.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **229/229 tests** (18 new). Every repository test now runs with encryption on.
- Tests cover restart (reopen with the same key), wrong or missing keys, encryption of existing history and compaction, truncated stores and garbage write-ahead logs, V4 → V5 migration, damaged and missing files, and sleep and wake.
- **Package:**
  - `dist/ClipStack.app` 5.8 MB, zip 2.7 MB, dmg 2.9 MB (verified with `hdiutil verify`).
  - `codesign --verify --deep --strict` passes; the Hardened Runtime flag is set; no `get-task-allow`.
  - `spctl` rejects it, as expected for a build that isn't notarized (D42).
- `Scripts/uninstall.sh --dry-run` listed the right items and changed nothing. The real uninstall was not run.
- **Live app:**
  - History backed up to `Backup-pre-v5-20261129-222640`, then the M6 Release build was launched.
  - The V4 → V5 migration needed no recovery.
  - 102 existing payloads were encrypted in 20 ms, and the Keychain item was created without a prompt.
  - The second launch compacted the store (WAL truncated); all 102 payloads are sealed and all 74 items are intact.

### Measurements

| Metric | Result |
|---|---|
| Idle CPU (60 s, live Release, M6) | **0.03%** |
| Memory footprint (live, 74 items) | **24 MB** |
| 10k-item history, demo (Debug build, in-memory store) | first panel open 128 ms, then 10–13 ms; footprint 77 MB (the whole store in RAM; an upper bound); **0 leaks** (`leaks`); idle CPU 0.03% |
| 10k items with encryption (tests) | first page 15.6 ms; search + count 18.8–24.8 ms; batch insert 4.5 s (4.3 s before encryption) |
| Encrypting existing history | 102 payloads in 20 ms (live) |
| TIFF screenshot storage | 4.3 MB → 16 KB on disk |
| App size | 5.8 MB (universal, stripped); dmg 2.9 MB |

### Not verified automatically
TESTING.md rows 43–48:
- a real sleep and wake (I didn't put your Mac to sleep)
- installing from the dmg by drag and drop
- Gatekeeper on another Mac
- the real uninstall
- the Keychain prompt behaviour of ad-hoc builds

### Known limitations
- Previews, search text, titles and recognized text are stored readable (D37). For text items most of the content is therefore readable to anything that can read the database.
- Compaction runs only after encrypting existing history, not after every deletion.
- `Backup-pre-v*` folders from earlier upgrades are plain copies. Delete them once you're satisfied.
- Not notarized; other Macs need Open Anyway.
- Deleting the Keychain item makes encrypted history unreadable (items stay listed and deletable).

## 2026-11-29: Milestone 5, developer tools

### Done
- **Developer Tools window** (menu bar › Developer Tools…, ⌘T / ⌘D from the panel, Settings › General): four tools in a sidebar, kept out of the panel.
- **Inspect & Format:**
  - Live JSON validation with line, column and a plain-language message; clicking the message selects the position.
  - Format (2 spaces, 4 spaces, tabs) and minify that keep key order and number spelling; optional sorted keys; duplicate-key warning; key, array and depth summary.
  - Automatic or manual highlighting for 14 languages; character, word, line, byte and longest-line counts.
  - Copy the output, use it as input, or save it as a snippet.
- **Compare:** line diff (Myers) of two texts or two history items (older on the left), ignore whitespace or case, swap, +/− counts, line numbers on both sides.
- **Regex:** test text with highlighted matches, capture groups and `$1` replacement; or search the full text of the whole history (newest first, cancellable). Invalid patterns get specific messages, and each text is time-limited.
- **Library:** snippets by type (Text, Commands, SQL, Prompts) with search, highlighting, Edit and Copy. Prompts with `{{placeholders}}` get a field per placeholder; Copy fills them in.
- **Snippet types:** the snippet editor has a Type picker and a highlighted plain-text editor (no smart quotes). Commands and SQL are stored as code. Search tokens `is:snippet`, `is:command`, `is:sql`, `is:prompt`.
- **Highlighting everywhere:** code cards in the panel and the ⌘Y preview.
- **Schema V4** (snippet category) with a lightweight migration.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **211/211 tests** (39 new). Three consecutive clean runs.
- **Visual checks** (demo mode): all four tools, highlighted code cards, the snippet editor. Two layout fixes came out of them: the diff result was centred instead of top-left, and the snippet editor's counts wrapped.
- **Live app:** history backed up to `Backup-pre-v4-20261129-220842`, then the Release build relaunched. The V3 store migrated without recovery.

### Measurements

| Metric | Result |
|---|---|
| Idle CPU (60 s, live Release) | **0.07%** |
| Memory footprint after launch | **26 MB** |
| First panel page / search + count (10k items) | 20 ms / 22–28 ms |
| Diff of two 20,000-line texts | under 2 s (test bound) |
| Highlighting 10,000 lines of Swift | under 1 s (test bound) |

### Not verified automatically
TESTING.md rows 36–42: Developer Tools with your real clipboard content, ⌘T / ⌘D from the panel, prompt filling and pasting, and hiding the feature.

### Known limitations
- Highlighting is lexical: unusual syntax may be coloured imperfectly. Texts over 200,000 characters are not highlighted.
- The diff is line-based; changes within a line are shown as a removed and an added line. Very different large texts (edit distance over 2,000 lines) are shown as a block replacement.
- History regex search reads every text item, so it takes longer with very large histories; it stops at 200 results.
- JSON only (no JSON5, comments or YAML).

## 2026-11-27: Milestone 4, productivity

### Done
- **Collections:**
  - Named groups. Items in a collection are permanent, like pins.
  - Chips in the panel after the filters, reached with ⇥ as well.
  - ⌘L menu (✓ in it, – partly in it, New Collection… with an inline name field), plus a context-menu submenu.
  - Settings › Collections to create, rename, reorder and delete.
  - Menu bar submenus.
- **Snippets:**
  - ⌘N, the panel button or the menu bar opens an editor window: title, text, optional collection.
  - Snippets are saved pinned.
  - ⌘E edits the text of any text item; rich text becomes plain, and the editor says so.
- **Multi-select:**
  - ⇧←/⇧→ and ⌘-click (or ⇧-click), with numbered badges.
  - ⏎ pastes text items together, one per line.
  - ⌘P, ⌘⌫ (confirmation needed for permanent items) and ⌘L act on the whole selection.
- **Paste queue:**
  - ⌥⏎ pastes the first selected item now and queues the rest.
  - ⌘J or the context menu adds items to the queue.
  - ⌃⌘V pastes the next item in any app. It can be changed in Settings and is registered only while a queue is active.
  - Toasts show "n of N"; the menu bar shows the queue and a Clear Queue item.
- **Search filters:** `app:`, `type:`, `is:pinned`, `after:` / `before:` (dates or relative such as `7d` and `yesterday`), `"phrases"`. Words are combined with AND.
- **Classification:** a new Color kind (hex, rgb, hsl) with a swatch card. Bare emails and domains are recognized as links; file names such as `notes.txt` are not.
- **Text recognition:**
  - On-device Vision OCR runs in the background on copied images, including images already in history after migration.
  - Recognized text is searchable and shown in the preview with Copy Text.
  - Sensitive recognized text is not indexed. A Privacy setting turns this off.
- **Expanded preview (⌘Y):**
  - A window beside the panel that follows the selection.
  - Shows full text with character, word and line counts, the full image with its recognized text, the full file list, or a large colour swatch with hex and RGB.
  - The header has metadata and collection names.
- **Schema V3** with a lightweight migration and a launch-time backfill. Migration tests cover both V1 and V2 stores.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **172/172 tests** (31 new). Three consecutive clean runs after fixing a test-teardown race.
- **Visual checks** (demo mode, no real data):
  - the panel with a 3-item selection, collection chips, a colour card and the recognized-text indicator
  - OCR search ("revenue" finds a screenshot)
  - the preview window
  - Settings › Collections
  - the snippet editor (initial size fixed after the check)
- **Live app:** the store was backed up to `Backup-pre-v3-*`, then the Release build replaced the M3 instance. Your V2 history migrated without recovery, and maintenance backfilled 4 items.

### Measurements

| Metric | Result |
|---|---|
| Idle CPU (60 s, live Release) | **0.05%** |
| Memory footprint | **23 MB** |
| First panel page (10k items) | 13–15 ms |
| Search + count (10k items) | 16–25 ms |
| OCR of a 1600×1000 screenshot | ~0.4 s (background, first run includes model load) |

### Not verified automatically
TESTING.md rows 27–35 need real interaction:
- the queue shortcut pasting into other apps
- pasting several items into TextEdit
- the snippet and edit flows
- OCR on a real screenshot
- ⌘L menu keyboard navigation

### Known limitations
- Search matches at most 4 separate words; further words are joined into the last one.
- Several selected items containing images or files are pasted as a queue, not all at once.
- Editing an item's text stores plain text; formatting is removed (the editor warns).
- OCR results depend on Vision. Handwriting and very small text may not be recognized.
- The paste queue is not kept across restarts.


## 2026-11-27: Milestone 3, system integration

### Done
- **Global shortcut ⇧⌘V** (Carbon `RegisterEventHotKey`, no permission needed). It can be changed with a shortcut recorder in Settings › General, and registration errors are shown there.
- **Automatic paste** into the app that was active when the panel opened:
  - The item is written to the clipboard (self-marked, so no duplicate entry), the target app is re-activated if needed, and ⌘V is posted with the key code from the current keyboard layout.
  - ⇧⌘⏎ and ⇧⌘1–9 paste as plain text.
- **Copy-only fallbacks with a toast:**
  - automatic paste turned off
  - no Accessibility permission (the system prompt is shown once)
  - secure input active (password fields)
  - no target app
  - the keystroke failed
- **Settings › General:** Accessibility status with an Allow… button. The status refreshes when you return from System Settings.
- **Launch at login** (`SMAppService`) showing the live system status, including "requires approval".
- **Multiple displays:** the panel opens on the display under the mouse pointer. Fullscreen apps and Spaces are handled by the panel's collection behavior.
- **Menu bar:** the shortcut is shown next to "Open Clipboard Panel".
- Panel open time is shown in Settings › Advanced › Diagnostics.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **141/141 tests** (17 new for M3).
- Settings › General screenshot checked (light mode, demo).
- The live Release build replaced the M1 instance:
  - Your V1 history was migrated to V2 without triggering recovery.
  - A copy of the pre-migration store was kept in `Backup-pre-v2-*` inside the data folder.
  - The logs show "Registered global hotkey ⇧⌘V".

### Measurements (Release build on this Mac unless noted)

| Metric | Result | Target |
|---|---|---|
| Idle CPU (60 s, monitor + hotkey + prepared panel) | **0.17%** | < 1% |
| Memory footprint | **23 MB** (was 15 MB in M1; the panel window is pre-built) | < 100 MB |
| Panel open, first time (DEBUG demo, `--panel-benchmark`) | 65 ms (100 ms on a cold launch) | ~150 ms |
| Panel open, subsequent | 25–31 ms | ~150 ms |

### Not verified automatically (needs your hands, see TESTING.md rows 16–26)
Pressing ⇧⌘V, real ⌘V delivery into other apps, the Accessibility grant and deny flows, fullscreen apps and Spaces, multiple displays, launch at login and sleep/wake. My session has no Accessibility access to press keys, and I deliberately never wrote to your clipboard.

### Known limitations
- The previous clipboard contents are not restored after a paste; the pasted item stays on the clipboard.
- If the panel is opened while ClipStack's own Settings window is active, there is no target app, so the item is copied only.
- Some apps bind ⇧⌘V to "Paste and Match Style". ClipStack's global shortcut takes priority; choose another combination in Settings if you need theirs.
- Synthetic paste depends on the target app accepting ⌘V. A few apps (some remote desktops and games) may ignore it; copy-only still works.


## 2026-11-27: Milestone 2, clipboard panel and permanent pins

### Done
- **Floating panel** (non-activating `NSPanel`):
  - Placed on the display under the mouse pointer, at the bottom, center or top, inside the visible area so it avoids the Dock and menu bar.
  - Blur material with rounded corners; fades in, or appears instantly when Reduce Motion is on.
- **Cards for each kind:**
  - text, code (with a language label), link (host + URL, no network), image (lazily loaded thumbnail and its dimensions), file (type icon, name, "+N more")
  - every card shows the source app, a pin badge and a relative time
- **Search and filters:**
  - Live search over content and titles (debounced), loaded in pages of 100.
  - Filters: All, Pinned, Text, Code, Links, Images, Files.
  - Empty states for no history, no matches and no pins.
- **Footer:** item count and shortcut hints.
- **Keyboard:** ←/→, ⏎, ⇧⌘⏎, ⎋, ⌘F, ⌘P, ⌘R, ⌘⌫, ⌥←/→, ⌘1–⌘9, ⇥/⇧⇥, ⌘,. Mouse: click selects, double-click pastes, context menu.
- **Permanent pinned items (your request):**
  - never expire and survive Clear History
  - manual order (⌥←/→, context menu, drag)
  - custom titles (⌘R), searchable
  - ⌘1–⌘9 quick paste with number badges
  - a Pinned section in the menu bar menu
  - deleting a pin needs ⌘⌫ twice
- **Settings › General:** panel position and appearance (System / Light / Dark).
- **Schema V2** with a lightweight migration and a migration test.
- **Demo mode** (DEBUG) for screenshots that never show real clipboard data.

### Verification
- `Scripts/verify.sh` passed: lint, warning-free Debug and Release builds, **124/124 tests**.
- Visual check in demo mode: screenshots of the All tab in dark mode and the Pinned tab in light mode, with every card layout rendering correctly.

### Measurements (10,000 items)

| Query | Time |
|---|---|
| First page of 100 | 9–13 ms |
| Narrow search + count | 16–19 ms |
| Broad search + count | 17–28 ms |

### Known limitations
- In M2, selecting an item copies it and closes the panel. Automatic pasting arrives in M3.
- The panel opens from the menu bar ("Open Clipboard Panel") or Settings. The global shortcut arrives in M3.
- ←/→ always navigate cards, so the search field's text cursor cannot be moved with the arrow keys.
- Drag-to-reorder uses SwiftUI drag and drop. It works inside the Pinned tab; dragging a card out of the panel drops its internal ID as text.


## 2026-11-27: Milestones 0 and 1

### Done
- **M0:**
  - Git repository (nothing committed yet; waiting for approval) and a hand-written Xcode project with synchronized folders.
  - xcconfig-based branding and signing; a menu bar agent app; a native settings window.
  - Design tokens, documentation, and the `build` / `test` / `lint` / `verify` / `run` / `package` / `setup-signing` scripts.
- **M1:** the complete clipboard engine. Details are in ARCHITECTURE.md, and the menu bar menu is the review surface.

### Verification (run on the development machine)
- `Scripts/verify.sh` **passed**:
  - swift-format strict lint
  - Debug and Release builds with warnings treated as errors
  - **99/99 unit tests**
- The Release build was signed with the Apple Development identity and Hardened Runtime. It launched successfully.
- The menu bar agent was running, and the Settings window opened and rendered correctly in dark mode (screenshot checked).
- The store directory was created with mode `0700` and the database files with `0600`.

### Measurements (Apple Silicon, macOS 26.6.2, Release build)

| Metric | Result | Target |
|---|---|---|
| Idle CPU (60 s CPU-time delta, 0.5 s polling) | **0.25%** | < 1% |
| Memory footprint at idle (`footprint`) | **15 MB** (RSS 67 MB, which includes shared system frameworks) | < 100 MB |
| Process a text capture (privacy, classify, hash) | 0.11 ms | — |
| Thumbnail of a 4000×3000 PNG | 40 ms (off the main thread) | — |
| Batch insert of 10,000 text items | 3.9–4.3 s (one-off; import or seed path) | — |
| Fetch all 10,000 summaries | 0.68–0.73 s | M2 will page or limit this |
| Fetch the 10 most recent items | 6–10 ms | — |
| Upsert a new item into 10k history | 28–29 ms (off the main thread) | — |
| Upsert a duplicate into 10k history | 4 ms | — |
| Retention deleting 1,001 of 10,001 items | 1.0–1.2 s (background, rare) | — |

### Not yet verified manually
The live clipboard scenarios in TESTING.md (Safari, Chrome, Finder, password managers, screenshots, the pasteboard permission prompt, sleep and wake) were **not run**. The automated session deliberately avoided writing to the user's real clipboard.

### Known limitations
- No UI to browse the full history yet (M2). The menu shows the 10 most recent items, and clicking one copies it back.
- Pasteboard reads happen on the main actor. They are bounded by the size limit and the allowlist, but a very large image (tens of MB) may cause a short hitch. To be profiled in M6.
- Retention deletes items one model at a time. Fine for the typical case (a few items per pass); one large purge of 1k items takes about 1 s in the background.
- Fetching all 10k summaries takes about 0.7 s. M2 must use limited or paged fetches, or a lightweight search index, to stay responsive.
- Source app attribution is best-effort: frontmost app, or the `org.nspasteboard.source` marker.
- Code detection is heuristic. Short one-line shell commands are usually classified as text.
- Encryption at rest is not implemented (M6, see DECISIONS.md D14).
- App-private pasteboard formats (for example Office objects) are not preserved (allowlist, D7).
- The app icon is a placeholder (empty asset). The menu bar uses SF Symbols.

### Next (after review)
Milestone 2: floating panel, cards, filters, live search, pinned access, keyboard navigation.
