# Decisions

This file records each significant decision: its context, the choice made and the reasoning behind it. Newest entries go at the end.

## Environment at project start (2026-11-27)

- Host: macOS 26.6.2 (25G83), Apple Silicon (arm64)
- Xcode 27.2 (27B52), macOS SDK 27.2, Swift 6.4.2, `swift-format` 6.4.4 (included in the toolchain)
- No XcodeGen, Tuist or SwiftLint installed, and none added.
- One "Apple Development" signing identity available.

## D1. Hand-written Xcode project with synchronized folders

**Choice:** `ClipStack.xcodeproj` uses `PBXFileSystemSynchronizedRootGroup` (objectVersion 77). Build settings live in `Config/*.xcconfig`. There is a shared scheme.
**Why:** A real app project gives a proper bundle, asset catalog, signing, archiving and `SMAppService` (M3). Synchronized folders mean files are never listed in the pbxproj one by one, so adding a file means creating it on disk and nothing else. This avoids depending on XcodeGen or Tuist.
**Trade-off:** The pbxproj was written by hand. It is small and stable, and `xcodebuild -list` and Xcode both open it.

## D2. Branding isolated in `Config/Branding.xcconfig`

Product name, display name, bundle ID, copyright and version all live there. The Swift module name is pinned to `ClipStack`, so a rename does not break `@testable import`. In code, `Brand` reads these values from the bundle. A rename also needs the scheme's `BuildableName` and `APP_NAME` in `Scripts/common.sh` updated (both are noted in the file).

## D3. Not sandboxed; Hardened Runtime in Release

Automatic paste in M3 sends ⌘V events to the previously active app. That needs Accessibility trust, and the App Sandbox does not allow it. Maccy makes the same choice for the same reason. Hardened Runtime is on for Release. It is off for Debug so that hosted unit tests can be injected into ad-hoc signed builds.
**Revisit** if Mac App Store distribution is ever wanted. That would need copy-only behaviour or a different paste mechanism.

## D4. Stable code signing via an optional local xcconfig

macOS ties its privacy decisions (pasteboard access, Accessibility) to the code signature. Ad-hoc signatures change on every build, so the user would be asked again after each rebuild. `Scripts/setup-signing.sh` writes a gitignored `Config/Local.xcconfig` that uses the developer's Apple Development identity. Without it, builds fall back to ad-hoc signing. No personal team ID is committed.

## D5. Polling `changeCount`

NSPasteboard has no change notification. The monitor reads `changeCount` on a `Timer`: every 0.5 s by default (0.25 to 2 s available in Settings), with 25% tolerance so the system can coalesce wake-ups. Reading `changeCount` does not read any content, so it does not trigger the macOS pasteboard prompt.
Measured idle cost: about 0.25% CPU on average (see PROGRESS.md).

## D6. Privacy checks before any content is read

The order is: paused, then self-generated, then marker types, then excluded source app, and only then reading content. Types are metadata. The only data read before the exclusion check is the `org.nspasteboard.source` marker, which holds a bundle ID. Content-based detection (secrets) runs after reading but **before anything is persisted**.
Exclusion uses every plausible source: if either the declared source or the frontmost app is excluded, the copy is skipped.

## D7. Allowlist of representations

The following types are captured:

| Content | Types captured |
|---|---|
| Text | plain text, RTF, RTFD, HTML, URL |
| Images | one per item, in order of preference: PNG, JPEG, TIFF |
| Files | the file URL only (the file is referenced, not copied) |

Private and dynamic (`dyn.*`) types are not read.
**Why:** Formatting survives, the size of each capture stays bounded, and less private app data is ingested. Restoring writes back exactly what was stored.
**Trade-off:** App-private formats (such as Office drawing objects) are not preserved. If that matters, it can be added later as an opt-in.

## D8. Duplicate identity is the primary content, not all representations

Hash namespaces:

| Kind | Hash |
|---|---|
| Text-like (text, rich text, code, link) | Normalized text (line endings unified, surrounding whitespace trimmed) |
| Image | Image bytes |
| File | Sorted file paths |

Copying the same text again therefore moves the existing item to the top, by default, and replaces its stored representations with the newest copy. "Keep original position" is available in Settings.

## D9. Repository is a plain actor owning its ModelContext

The repository is not a `@ModelActor`. It is an `actor` that creates its `ModelContext` lazily on first use. On macOS 14, a `@ModelActor` created on the main thread can end up running its work on the main thread. Creating the context inside the actor avoids that. The UI reads `Sendable` summaries through `HistoryStore`, which also avoids the macOS 14 problem of a main-thread context not seeing background saves.

## D10. Inline threshold and blob store

Payloads of 128 KB or less are stored inline in SQLite. That covers almost all text, and the whole item is fetched in one read. Larger payloads go to content-addressed files. This keeps the database small and gives one place to add encryption (see D14).

## D11. Settings window built with AppKit

An `NSTabViewController` with toolbar-style tabs holds SwiftUI `Form` panes. The SwiftUI `Settings` scene was not used because opening it from an agent (menu-bar-only) app is unreliable, and it is impossible when the menu bar icon is hidden. Reopening the app (Finder, Spotlight, `open`) shows Settings.

## D12. Global hotkey: Carbon `RegisterEventHotKey` (M3)

The hotkey will use Carbon `RegisterEventHotKey`. It needs no permission, has no dependencies, still works on current macOS, and only fires for the registered combination. A small Swift package such as KeyboardShortcuts would mainly add a recorder UI, which can be built in about 100 lines if needed. To be confirmed when M3 starts.

## D13. Floating panel: non-activating `NSPanel` (M2/M3)

The panel will be a `.nonactivatingPanel` that can become key (`canBecomeKey` overridden), with `.canJoinAllSpaces` and `.fullScreenAuxiliary`. The previously active app stays frontmost, so pasting means writing to the pasteboard and posting ⌘V, with no fragile focus restoration. This is how Spotlight and Raycast behave.

## D14. Encryption at rest: deferred to M6, design prepared (superseded by D37)

The planned approach:
- AES-GCM (CryptoKit) with a key stored in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- It would apply to blob files and the inline payload columns.
- Search text and previews are a harder problem: encrypting them prevents SQLite-level search. Options are to search in memory over decrypted summaries, or to encrypt only payloads.

Until then, files are protected by owner-only permissions and FileVault.

## D15. Deployment target macOS 14

macOS 14 covers SwiftData, `@Observable`, `MenuBarExtra(isInserted:)` and `NSApp.activate()`. The newer pasteboard-access API (macOS 15.4) is used behind `#available` checks.

## D16. Content on the clipboard at launch is not captured

The monitor starts from the current `changeCount`. This avoids importing whatever happened to be on the clipboard, which might be sensitive, every time the app launches.

## Technical risks

| Risk | Status / mitigation |
|---|---|
| **macOS pasteboard prompt** (15.4+): reading content prompts unless the user picks *Allow* | Status shown in the menu and in Settings › Privacy, with a deep link to `Privacy_Pasteboard`. A *deny* setting is detected and reported as `accessDenied`. Stable signing keeps the decision. The exact prompt behaviour on macOS 26 must be checked manually (TESTING.md). |
| Accessibility for auto-paste (M3) | `AXIsProcessTrustedWithOptions`. Copy-only fallback. Secure Input (`IsSecureEventInputEnabled`) blocks synthetic events, so the app must detect it and explain. |
| ⌘⇧V conflicts with "Paste and Match Style" in some apps | Make the shortcut configurable in M3. |
| Huge images or files | 50 MB capture limit, a single image representation, ImageIO thumbnails without full decode, all heavy work off the main thread. |
| Main-thread pasteboard reads of large data | Reads happen on the main actor because `NSPasteboard` thread safety is not documented. They are bounded by the size limit. Profile in M6. |
| SwiftData maturity on macOS 14 | Plain actor and DTOs (D9), a versioned schema, and store recovery. |
| Source attribution is wrong sometimes | Treated as best-effort metadata, and exclusion checks every candidate source. |

## D17. Pinned items are permanent (Milestone 2, user request)

Pinned items never expire, do not count toward the history limits, and survive Clear History. The M1 setting "Never remove pinned items" was removed because pins are now always protected. To delete a pinned item, either unpin it or press ⌘⌫ twice in the panel. A single key press never deletes a pin.

Pins have a manual order (`pinOrder`, ascending):
- A new pin is appended at the end, so existing ⌘1–⌘9 numbers never shift.
- Reordering renumbers all pins 1…n.

Pins can have a custom title, which is shown on the card and in the menu and is searchable.

## D18. Schema V2 with a lightweight migration

V2 adds `customTitle`, `titleSearchText` and `pinOrder`. `SchemaV1` stays frozen, and `Models/Schema.swift` points `CurrentSchema` at V2 with a `.lightweight` stage between them. Pins created in V1 have no order, so `normalizePinOrder()` assigns one at launch. A V1→V2 migration test creates a real V1 store and opens it with the current schema.

## D19. Panel window and keyboard handling

- **Window:** a `FloatingPanel` (non-activating, borderless) at level `.statusBar`, with `.canJoinAllSpaces` and `.fullScreenAuxiliary`. It is created once at launch and kept hidden, so opening it is cheap.
- **Content:** an `NSVisualEffectView` (`.hudWindow`) with a stretchable rounded mask, so the blur and the shadow follow the 22 pt corners.
- **Keys:** a local `keyDown` monitor is installed only while the panel is visible. It handles navigation and commands; any other key reaches the focused search field, so typing searches immediately. Side effect: ←/→ move between cards, not the text cursor in the search field.
  - ⌘1–⌘9 match the physical number-row keys, so they work on AZERTY and other layouts and with ⇧.
  - Letter shortcuts (⌘F, ⌘P, ⌘R) match the typed character, so they follow the keyboard layout.
- **Rename:** titles are edited inline on the card, not in a popover. A popover is a separate window and would make the panel lose key status and close.
- **Loading:** results load in pages of 100, plus a count query. Search is debounced by 80 ms and stale loads are cancelled. Over 10,000 items, the first page takes about 12 ms and a search with its count about 20–30 ms.

## D20. Demo mode (DEBUG only)

`--demo` runs with an in-memory store, sample items and a separate volatile settings domain, and never monitors the clipboard. `--show-panel`, `--panel-filter=` and `--appearance=` support screenshots. UI verification therefore never shows or reads the user's real clipboard history. The code is compiled out of Release builds.

## D21. Global shortcut implementation (Milestone 3, confirms D12)

The global shortcut is registered with `RegisterEventHotKey`. The C callback hops to the main actor with `assumeIsolated`; Carbon delivers application-target events on the main thread.

- **Model:** the `Hotkey` model stores the key code, the modifiers and a display name. It is not called `KeyboardShortcut`, to avoid clashing with SwiftUI.
- **Validation:** a shortcut must include ⌘, ⌥ or ⌃.
- **Recording:** while you record a new shortcut, the current one is unregistered so it can be recorded rather than firing.
- **Errors:** if registration fails, for example because the combination is taken, the reason appears in Settings.

## D22. Automatic paste (Milestone 3)

The paste sequence is:
1. Always write the item to the clipboard first, with the self marker, so it is never recaptured.
2. If automatic paste is on, Accessibility is trusted, a target app is known and secure input is off:
   - Activate the target if it is not frontmost.
   - Wait 100 ms.
   - Check secure input again.
   - Post ⌘V through `CGEvent` at `.cgSessionEventTap`. The flags are set explicitly to ⌘ only, so a held ⇧ from ⇧⌘⏎ doesn't turn it into "Paste and Match Style".

The V key code is looked up in the current keyboard layout (`UCKeyTranslate`), with a fallback to the ANSI position. Every other case is a copy-only outcome with a toast explaining why. The Accessibility prompt is shown automatically once.

The previous clipboard contents are **not** restored after pasting. The pasted item stays on the clipboard, matching normal copy-and-paste behaviour.

## D23. Launch at login

Launch at login uses `SMAppService.mainApp`. The toggle always shows the live system status, including "requires approval", rather than a stored flag.

## D24. Milestone 4 scope

The spec lists nine M4 features, each implemented so the core panel stays simple:

| Feature | How it was done |
|---|---|
| Collections | Named, many-to-many groups |
| Snippets | Written by the user and saved as pinned items |
| Multi-selection | ⇧←/⇧→ and ⌘-click |
| Paste queue | Pastes the next item on a global shortcut |
| Improved classification | Colors, bare emails and domains |
| Search filters | Tokens in the search field |
| OCR | On-device Vision |
| Preview expansion | A separate preview window |
| Paste as plain text | Already done in M3 |

Everything new is reachable from the keyboard and the context menu. The footer hints and the empty states teach it.

## D25. Collections are permanent

Items in any collection never expire and survive Clear History, like pins (D17). Deleting a collection does not delete its items; they become ordinary history again.

Collection scope is applied by first loading the collection's member IDs, then filtering with `members.contains(id)`. This uses an IN query and avoids a to-many predicate.

## D26. Schema V3 and the search index

V3 adds:
- the `ClipboardCollection` entity
- `searchIndex` (title + content, plus recognized text for images)
- `sourceSearchText`
- `recognizedText` and `ocrStatus`
- `isSnippet`

The migration from V2 is lightweight. `performMaintenance()` backfills `searchIndex` and `sourceSearchText` at launch; migrated images are queued for text recognition. The fetch predicate is built from `PredicateExpressions` builders (see ARCHITECTURE.md › Search predicate).

## D27. Paste queue uses a shortcut, not keystroke monitoring

Some clipboard managers advance a "paste stack" by watching every ⌘V the user types. That requires observing all keystrokes (Input Monitoring). ClipStack instead registers a second Carbon hotkey (default ⌃⌘V), which:
- needs no extra permission
- sees only that one combination
- is registered **only while a queue is active**, so it never blocks the combination otherwise

The queue lives in memory and is not persisted.

## D28. Pasting several items

| Selection | ⏎ does |
|---|---|
| All text-based | Pastes once as plain text, joined with newlines |
| Includes images or files | Starts a paste queue instead |

Images and files can't be concatenated, and posting several ⌘V events quickly would race with the target app reading the clipboard.

## D29. Text recognition (OCR)

Recognition uses `VNRecognizeTextRequest` (accurate level, automatic language detection) on an image downscaled to at most 2,400 px. It runs one image at a time in the background, after capture rather than during it. The capture path stays fast, and existing images are processed after migration.

Recognized text that looks sensitive (with detection on) is not indexed. It can be turned off in Settings › Privacy.

## D30. Snippets skip sensitive-content detection

A snippet is text the user typed and saved on purpose, so the heuristic secret filter is not applied. Editing a rich-text item saves plain text, and the editor says so. A snippet is pinned when saved, so it is permanent.

## D31. Preview window never becomes key

The ⌘Y preview is a separate non-activating panel that cannot become key. The clipboard panel therefore keeps keyboard focus (←/→ change the previewed item), while the mouse can still scroll and click in the preview.

## D32. Developer tools live in their own window (M5)

The panel stays a fast picker. JSON, compare, regex and the library are in a separate, normal window (it activates the app and takes the keyboard). The panel only gains ⌘T (inspect), ⌘D (compare two) and matching context-menu items. A setting hides all of it.

## D33. Own JSON parser instead of `JSONSerialization`

`JSONSerialization` reorders keys, rewrites numbers (`2.50` → `2.5`, `1e3` → `1000`) and reports errors without a usable position. A small recursive-descent parser (RFC 8259, about 300 lines) keeps member order and literal spelling, gives line and column for every error, rejects nesting deeper than 512 levels instead of overflowing the stack, and reports duplicate keys. Formatting is printing the parsed tree, so minify followed by format is lossless.

## D34. Syntax highlighting is a lexer, not a grammar

A single-pass lexer per language family (comments, strings, numbers, keywords, types, calls, JSON keys, shell variables, HTML tags) is dependency-free, works offline and highlights 10,000 lines in well under a second. It is not a parser: unusual constructs may be coloured imperfectly, which only affects appearance. Text over 200,000 characters is not highlighted; previews over 60,000 characters are shown plain.

## D35. Regex uses ICU (`NSRegularExpression`) with a time limit

ICU syntax matches what most developers know, supports capture groups and `$1` replacement, and reports progress, which lets each text be cut off after 500 ms so a pathological pattern cannot hang the window. History search reads the full text of text items on the repository actor, newest first, in batches of 200, stops at 200 hits and can be cancelled.

## D36. Snippet types are a stored category (schema V4)

Commands, SQL and prompts are snippets with a category (`snippetCategoryRaw`), not built-in collections: they cannot be renamed or deleted by accident, they combine with collections, and `is:command` style search works through the same predicate. Command and SQL snippets are stored as code with a fixed language, so they are monospaced and highlighted everywhere. Migration V3 → V4 is lightweight; existing snippets become Text snippets.

## D37. Encryption at rest: payloads sealed, search index readable (M6)

**Options considered:**

| Option | Verdict |
|---|---|
| Encrypt the whole SQLite file (SQLCipher) | Not possible with SwiftData/Core Data without replacing the persistence layer |
| Encrypt everything, including previews and search text, and search in memory | 10k items × up to 50k characters does not fit the 100 MB memory target, and it would slow the panel's first page and search (now 16–25 ms) |
| Rely on FileVault only | Leaves screenshots and full content readable to any process running as the user and in copies of the folder |
| **Encrypt payloads and thumbnails; keep preview/search text readable (chosen)** | Protects images, screenshots, rich content and long texts; keeps search instant |

**Design:**
- AES-256-GCM (CryptoKit) with a 6-byte versioned header authenticated as associated data.
- LZFSE compression before encryption when it saves at least 10%.
- HKDF-derived subkeys for encryption and HMAC file naming.
- Schema V5 flags (`isSealed`, `thumbnailSealed`) make the format explicit rather than sniffed.
- Existing history is encrypted in background batches, then the store is compacted with `VACUUM` at the next launch (it can't run while SwiftData has the store open).

**Key storage:** the master key is a login-Keychain generic password (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronisable). The data-protection keychain would need a provisioning profile, which personal builds don't have. Only "item not found" creates a new key. Any other Keychain error leaves encryption off for that session, so a temporarily locked Keychain can never make existing data unreadable.

**Trade-off, stated in PRIVACY.md and Settings:** for text items most of the content also exists in the readable search index.

## D38. Image storage optimisation is lossless (M6)

Original representations are kept byte for byte, so pasting back gives exactly what was copied. The saving comes from compressing each payload before encryption. Uncompressed TIFF, which many apps put on the clipboard next to or instead of PNG, compresses dramatically: a 4.3 MB screenshot-like TIFF is stored as 16 KB. PNG and JPEG are already compressed and stored as they are. Images are still deduplicated by content. Dropping the TIFF when a PNG is also present was rejected because some apps only accept TIFF.

## D39. Sleep and wake (M6)

On `NSWorkspace.willSleepNotification`: stop polling, cancel background OCR and close the panel. On `didWakeNotification`: restart polling, poll once immediately (Universal Clipboard can change the clipboard during sleep), and schedule retention and OCR. Carbon hotkeys and the SwiftData store need nothing; the paste queue is kept.

## D40. Error handling: report, never crash, never show content (M6)

- Storage errors carry only their type, or a fixed description such as "The disk is full".
- An unreadable item (damaged, missing or undecryptable data) gives a specific toast and a message in the preview, and can still be found and deleted.
- Text recognition marks unreadable images as skipped instead of retrying them forever.
- A store that can't be opened is moved aside (existing behaviour, now also tested with a truncated file and a garbage write-ahead log).
- Counts of unreadable items and the last storage error appear in Settings › Advanced › Diagnostics.

## D41. Release builds are stripped and not debuggable (M6)

Release builds:
- strip symbols (the dSYM keeps them), which takes the app from 15 MB to 5.8 MB, universal;
- don't receive the `get-task-allow` entitlement that development signing injects;
- keep the Hardened Runtime and stay unsandboxed (D3).

Packaging produces `dist/ClipStack.app`, a zip and a drag-to-Applications disk image.

## D42. Distribution without a paid membership (M6)

With an Apple Development certificate (free Apple ID) or ad-hoc signing, the app runs on the Mac that built it. Locally built files carry no quarantine flag, so Gatekeeper doesn't check them. On another Mac, Gatekeeper rejects it (`spctl` says "rejected"), and users must allow it under Privacy & Security › Open Anyway. Public distribution needs a Developer ID certificate and notarization; DISTRIBUTION.md lists the steps. Nothing in the code depends on the signing type, except that TCC and Keychain approvals follow the signing identity.

## D43. Feedback through the website, diagnostics opt-in (post-M6, private beta)

The app has no network code, so it never sends feedback itself.
- "Send Feedback…" first shows the diagnostics report: counts, settings and versions, never content or paths. The user can copy it and then opens the form in the browser.
- The form is a static Netlify Form: no JavaScript, a honeypot field against spam, and the CSP allows posting only to the site itself.
- Submissions stay in the Netlify account. The privacy policy states that they're deleted once handled, and after 12 months at the latest.
- Email is optional; asking for it would only invite personal data.

## D44. Welcome guide on first launch only (post-M6)

A four-step guide that the user actually performs: copy, open, paste, done. Each step ticks itself when done, and every step can be skipped.
- **When it shows:** only when the history is empty. People upgrading from an earlier build aren't interrupted.
- **Permissions:** it never asks by itself; Accessibility is requested only from its "Allow…" button.
- **Afterwards:** reachable from the menu bar (Welcome Guide…).

## D45. Compaction after deletions (post-M6)

Previews and search text are readable in the database (D37), so deleted text could otherwise stay in free SQLite pages. ⌘⌫ and Clear History therefore request a `VACUUM` at the next launch; retention deletions don't, to keep launches fast. SECURITY.md has the full storage map and threat model.

## D46. Copy text from images in the panel (post-beta)

**Choice:** ⇧⌘C (and the card's context menu) copies an image's text; ⇧⌘⏎ on an image pastes it as plain text.
- The stored recognition result is used when it's complete. Otherwise (indexing off, not run yet, skipped as sensitive, or capped at 50,000 characters for search) the image is recognized on demand.
- On-demand text is copied, not stored or indexed, so turning indexing off still keeps recognized text out of the database.
- The user asked for this text explicitly, so sensitive-content detection doesn't block it (as for snippets).
- The copy isn't recorded as a new history item: the image is already there.

## D47. Screen text capture is opt-in (post-beta)

**Choice:** a global shortcut (⇧⌘2 by default, registered only while the feature is on) shows a selection overlay on every display; the dragged rectangle is captured with ScreenCaptureKit (`SCScreenshotManager`, macOS 14), recognized with Vision and copied.
- **Permission:** Screen Recording is a much larger request than anything else ClipStack needs, so the feature is off by default, lives in its own Settings tab, and asks only when the user turns it on. `CGWindowListCreateImage` is deprecated and unavailable on macOS 15, so ScreenCaptureKit is the only supported API.
- **Scope of capture:** one rectangle on one display (where the drag starts), at the display's native scale, excluding ClipStack's own windows via the content filter. A click or ⎋ cancels; so does switching apps.
- **History:** the text is recorded like a copy from an app named "Screen Text", through the normal capture pipeline (sensitive-content detection, paused monitoring respected). The image is never stored.
- **Settings tab:** the General pane is already 949 pt tall (measured offscreen); the section added 159 pt, which would have made the window taller than a 16" MacBook Pro's default 1117 pt, so screen text has its own tab. (General itself was then shortened; see D49.)

## D48. Export and import format (post-beta)

**Choice:** a single `.clipstack` file: a binary property list of the items' representations and the user's organisation (pins and order, titles, snippet types, collections, recognized text), LZFSE-compressed, optionally sealed with a password.
- **Why not copy the database:** payloads are encrypted with a Keychain key that must not leave the Mac, and the schema changes between versions. Derived data (previews, search text, thumbnails) is rebuilt on import, so old exports keep working.
- **Password:** PBKDF2-HMAC-SHA256 (CommonCrypto; CryptoKit has no password KDF), 600,000 iterations (OWASP 2023), 16-byte random salt, AES-256-GCM with the whole header as associated data. On by default; without it the file carries a SHA-256 checksum and the save panel warns.
- **Import merges, never deletes:** identity is the content hash, as for captures. Existing items gain the archive's pin, title, snippet type and collections; collections match by identity, then by name. New pins are appended after existing ones in their exported order, so ⌘1–⌘9 keep their meaning. Importing the same file twice changes nothing.
- **Untrusted input:** the version, iteration count and uncompressed size are checked before any work; decompression writes into a buffer of the declared size only; content is processed by the normal classifier.
- **Limits:** the archive is built in memory, which is fine for typical histories (hundreds of MB at most) but not for multi-GB ones. Imported items older than the retention period are removed by retention unless permanent; the import dialog says how many.

## D49. Settings fit the screen (post-beta)

The General pane was 949 pt; with the 72 pt title bar and toolbar the window was 1021 pt, taller than the usable height of a 14" MacBook Pro (~945 pt) or 13" MacBook Air (~919 pt) at default scaling. Privacy and Advanced (~920 pt windows) didn't fit 13" screens either.
- **General shortened to 792 pt without removing anything:** Launch at login and the menu bar icon share one section; Developer tools is one row (Open… and the switch) with its description in the footer; the version moved from its own section into that footer; two footers were tightened.
- **Every pane is capped at the screen:** panes sit in a `ScrollView` limited to the screen's visible height minus the window chrome (measured from the window, 16 pt margin, 240 pt minimum), recalculated each time Settings opens. Panes that fit keep their natural height and never show a scroll bar; taller ones scroll instead of running off the screen, which also covers larger-text display scaling.
