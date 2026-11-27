# Progress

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
