# ClipStack

A native, private clipboard manager for macOS. Everything stays on your Mac: no accounts, no network, no telemetry.

> **Status:** Milestones 0–4 are complete: clipboard engine, floating panel, permanent pinned items, global shortcut, automatic paste, collections, snippets, multi-select, paste queue, search filters, text recognition in images and an expanded preview.
> See [Documentation/PROGRESS.md](Documentation/PROGRESS.md).

ClipStack is a temporary name. Branding lives in [Config/Branding.xcconfig](Config/Branding.xcconfig).

## Requirements

- macOS 14 Sonoma or later, Apple Silicon (Intel builds are possible but untested)
- Xcode 16 or later to build (developed with Xcode 27.2 and Swift 6.4)

## Quick start

```bash
Scripts/setup-signing.sh   # optional, recommended: sign with your Apple Development identity
Scripts/verify.sh          # lint, warning-free Debug + Release builds, unit tests
Scripts/run.sh             # build and launch (Debug); Scripts/run.sh Release for an optimised build
```

ClipStack runs from the menu bar (it has no Dock icon). Copy a few things, then press **⇧⌘V** anywhere to open the clipboard panel. Pick an item and ClipStack pastes it into the app you were using.

## Using ClipStack

| Key (panel open) | Action |
|---|---|
| ⇧⌘V (anywhere) | Open or close the panel. You can change it in Settings › General. |
| Type | Search content, titles and text in images (see search syntax below) |
| ← / → | Move between cards |
| ⇧← / ⇧→, ⌘-click | Select several cards |
| ⏎ / double-click | Paste the selection. Several text items are pasted together, one per line. |
| ⇧⌘⏎ | Paste as plain text. On an image, pastes the text recognized in it. |
| ⇧⌘C | Copy the text in the selected image |
| ⌥⏎ | Paste the selection one by one: the first now, the rest with ⌃⌘V |
| ⌘J | Add the selection to the paste queue |
| ⇥ / ⇧⇥ | Next or previous scope: All, Pinned, Text, Code, Links, Images, Files, then your collections |
| ⌘P | Pin or unpin |
| ⌘1 … ⌘9 | Paste pinned item 1–9, from any tab |
| ⌘L | Add to or remove from a collection, or create a new one |
| ⌘R | Rename (give the item a custom title) |
| ⌘E | Edit the text of an item |
| ⌘N | New snippet |
| ⌘Y | Larger preview: full text (code is highlighted), full image, recognized text, all files |
| ⌘T | Open the item in Developer Tools › Inspect |
| ⌘D | Compare the two selected items in Developer Tools |
| ⌥← / ⌥→ | Reorder pins (Pinned tab). You can also drag them. |
| ⌘⌫ | Delete. Pinned and collected items need a second press. |
| ⌘F | Focus search |
| ⌘, | Settings |
| ⎋ | Close the editor or preview, deselect, clear the search, then close the panel |

**Search syntax.** All words must match. Use `"exact phrase"` for phrases. Filters:

| Filter | Matches |
|---|---|
| `app:safari` | Source app |
| `type:image` | Kind: `text`, `code`, `link`, `image`, `file` or `color` |
| `is:pinned` | Pinned items |
| `is:snippet`, `is:command`, `is:sql`, `is:prompt` | Snippets, or snippets of one type |
| `after:7d`, `after:yesterday`, `before:2026-11-01` | Last copied after or before a date |

**Pinned items are permanent.** They never expire, survive Clear History, keep the order you give them and can have titles. They are also listed in the menu bar menu.

**Collections** group items you reuse, for example SQL queries or reply templates. Collected items are permanent like pins. Collections appear as chips in the panel and in the menu bar menu. You can manage them in Settings › Collections.

**Snippets** are texts you write yourself (⌘N, or "New Snippet…" in the menu). They are saved as pinned items. A snippet has a type: **Text**, **Command**, **SQL** or **Prompt**. Commands and SQL are shown as highlighted code; prompts can contain `{{placeholders}}` that you fill in before copying.

**Developer Tools** (menu bar › Developer Tools…, or ⌘T / ⌘D in the panel) is a separate window, so the panel stays simple:
- **Inspect & Format:** JSON validation with the exact line and column of an error, formatting (2 spaces, 4 spaces, tabs, optional sorted keys) and minifying that keep key order and number spelling, syntax highlighting for 14 languages, and character, word, line and byte counts.
- **Compare:** line-by-line differences between two texts or two history items, optionally ignoring whitespace or case.
- **Regex:** test a pattern against text (matches, capture groups, replacement), or search the full text of your whole history with it.
- **Library:** your commands, SQL and prompts by type, with search, highlighting and placeholder filling.

Everything runs on this Mac. You can hide Developer Tools in Settings › General.

**Encryption.** Copied content, images and thumbnails are encrypted on disk with a key kept in your login Keychain. Previews and search text stay readable so that search is instant; see [PRIVACY.md](Documentation/PRIVACY.md#encryption-at-rest-milestone-6).

**Paste queue.** Select several items and press ⌥⏎. The first one is pasted now; press **⌃⌘V** in any app for each next item. The queue shortcut is only active while a queue is waiting. You can change it in Settings › General.

**Text in images.** Text in screenshots and other copied images is recognized on your Mac (Apple's Vision framework, offline), so a search finds it. Select an image in the panel and press **⇧⌘C** (or right-click › Copy Text) to copy its text, or ⇧⌘⏎ to paste it. You can turn indexing off in Settings › Privacy; Copy Text still works then, recognizing the image when you ask.

**Text from anywhere on screen** (opt-in). Turn it on in Settings › Screen Text, press **⇧⌘2** and drag over any text: in an image, a video, a PDF or an app that doesn't let you select it. The text is copied and added to your history. It needs macOS Screen Recording permission; ClipStack reads only the area you select, recognizes the text on your Mac and never stores the image. Also in the menu bar as Capture Text from Screen.

**Export and import.** Settings › History › Export… writes your history (or only pinned items, snippets and collections) to a `.clipstack` file, encrypted with a password unless you choose otherwise. Import… on another Mac adds it to that history with pins, titles, snippets and collections; items already there are merged and nothing is deleted.

**First launch** opens a short welcome guide (copy, open the panel, paste); it's in the menu bar as Welcome Guide…. **Send Feedback…** in the menu bar shows the diagnostics report and opens the feedback form.

**Automatic paste** needs Accessibility permission, which ClipStack asks for once. You can also grant it in Settings › General. Without the permission, ClipStack copies the item and shows "press ⌘V". It also falls back to copying while a password field is focused, because macOS blocks synthetic keystrokes there.

### Clipboard permission (macOS 15.4 and later)

macOS asks before an app reads the clipboard. The first time ClipStack records a copy, macOS may ask whether to allow ClipStack to paste from other apps. Choose **Allow**, or set it later in
**System Settings › Privacy & Security › Paste from Other Apps** (ClipStack › Settings › Privacy has a button that opens that page).

`setup-signing.sh` matters here. macOS remembers this decision for each code signature, and an ad-hoc signed build gets a new signature on every build, so you would be asked again each time.

## Scripts

| Script | Purpose |
|---|---|
| `Scripts/build.sh [Debug\|Release]` | Build with `xcodebuild` into `build/DerivedData` |
| `Scripts/test.sh` | Run unit tests (they never touch your real clipboard) |
| `Scripts/lint.sh [--fix]` | `swift-format` strict lint (`--fix` formats first) |
| `Scripts/verify.sh` | Lint, warning-free Debug + Release builds, tests |
| `Scripts/run.sh [Debug\|Release]` | Build and (re)launch the app |
| `Scripts/package.sh` | Release build: `dist/ClipStack.app`, a zip and a `.dmg` |
| `Scripts/release-site.sh` | Build a tester release, publish the `.dmg` as a GitHub prerelease, and point the download page (link, version, size, checksum) at it |
| `Scripts/uninstall.sh [--dry-run] [--keep-data]` | Remove the app, history, Keychain key, settings and permissions, asking before each step |
| `swift Scripts/make-icon.swift` | Redraw the app icon into the asset catalog |
| `Scripts/setup-signing.sh [--ad-hoc]` | Create or remove the gitignored `Config/Local.xcconfig` signing override |

## Install and uninstall (personal use)

```bash
Scripts/setup-signing.sh   # once
Scripts/package.sh         # dist/ClipStack.app, .zip and a drag-to-Applications .dmg
Scripts/uninstall.sh       # asks before each step; --dry-run to preview, --keep-data to keep history
```

**Tester download page.** `website/` (home, FAQ and known limitations, changelog, privacy policy, feedback form) is a static site (no scripts, cookies or analytics) deployed by Netlify from this repository (`netlify.toml`). The `.dmg` itself is a GitHub Releases asset (tag `v<version>-beta.<build>`), so GitHub counts downloads. To publish a new tester build, bump `CURRENT_PROJECT_VERSION`, push, run `Scripts/release-site.sh`, then commit `website/` and `netlify.toml` and push.

[INSTALL.md](Documentation/INSTALL.md) covers first launch, updates, where data lives and manual uninstall. [DISTRIBUTION.md](Documentation/DISTRIBUTION.md) covers what a public release would need (Developer ID, notarization).

## Documentation

- [ARCHITECTURE.md](Documentation/ARCHITECTURE.md): modules, data flow, threading
- [DECISIONS.md](Documentation/DECISIONS.md): decisions, technical risks and the reasoning behind them
- [PRIVACY.md](Documentation/PRIVACY.md): what is captured, what is not, where it is stored, what is encrypted
- [SECURITY.md](Documentation/SECURITY.md): storage map and threat model
- [INSTALL.md](Documentation/INSTALL.md) and [DISTRIBUTION.md](Documentation/DISTRIBUTION.md): installing, uninstalling, public release requirements
- [DESIGN_SYSTEM.md](Documentation/DESIGN_SYSTEM.md): visual language for the UI milestones
- [TESTING.md](Documentation/TESTING.md): automated tests and the manual checklist
- [ROADMAP.md](Documentation/ROADMAP.md) and [PROGRESS.md](Documentation/PROGRESS.md)
