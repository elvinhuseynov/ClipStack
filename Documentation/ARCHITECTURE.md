# Architecture

ClipStack is one macOS app target built with SwiftUI and AppKit, with SwiftData for persistence. The architecture is pragmatic: services are concrete types, and protocols exist only where tests need a seam. The main seam is `PasteboardProviding`.

## Layout

```
ClipStack/
  App/                 Entry point, AppDelegate, AppEnvironment (composition root), Brand
  Core/
    Clipboard/         Monitoring, reading, classification, writing back
    Storage/           SwiftData repository, blob store, thumbnails, retention, PayloadCipher + Keychain key, StoreCompactor
    Privacy/           Marker/exclusion filter, sensitive-content detector, default exclusions
    Hashing/           ContentHasher (CryptoKit SHA-256)
    Settings/          SettingsStore (UserDefaults) and Sendable policy snapshots
    Diagnostics/       OSLog categories, in-memory counters (no content)
    Shortcuts/         Hotkey model, HotkeyService (Carbon RegisterEventHotKey; panel + queue slots)
    Paste/             PasteService, PasteQueue, Accessibility, secure input, keyboard-layout lookup
    Recognition/       TextRecognizer (Vision OCR) and RecognitionScheduler
    System/            Launch at login (SMAppService), PowerEvents (sleep and wake)
    DevTools/          JSONTool, TextDiff (Myers), RegexPattern, PromptTemplate, TextStatistics, SyntaxHighlighter: pure, Sendable
  Models/              SwiftData schemas V1–V4 (frozen) and V5 (current), migration plan, SnippetCategory, Sendable values
  Features/
    FloatingPanel/     FloatingPanel (NSPanel), PanelController, PanelViewModel, PanelLayout, views
    Preview/           Expanded preview window (⌘Y) and its views
    Snippets/          Snippet editor window (type picker, highlighted editor)
    DevTools/          Developer Tools window: DevToolsModel and the Inspect, Compare, Regex and Library views
    MenuBar/           Menu bar icon and menu (open panel, pinned, recent)
    History/           HistoryStore — main-actor view of history for menus
    Settings/          AppKit-hosted settings window with SwiftUI panes, shortcut recorder
    Toast/             Brief non-activating confirmations
  UI/Theme, UI/Components   Design tokens and small shared views
  Resources/           Asset catalog
ClipStackTests/        XCTest unit tests and MockPasteboard
Config/                xcconfig files (branding, build settings, optional local signing)
Scripts/               build / test / lint / verify / run / package / setup-signing / uninstall, make-icon.swift
```

Search is implemented as `SearchQuery` (token parser), `HistoryQuery` and repository predicates (`Core/Storage`). Collections are managed by the repository and shown by the panel, menu and Settings, so no separate Search or Collections feature folders exist.

### Search predicate

`ClipboardRepository.predicate(for:collectionMembers:)` builds one fetch predicate from:
- the scope: kinds, pinned-only, collection membership
- the source app
- the date range
- up to four search terms, each matched against `searchIndex` (title + content + recognized text)

It is assembled from `PredicateExpressions` builders, one typed sub-expression at a time, because as a single `#Predicate` macro expression it does not type-check in reasonable time. Empty terms are guarded explicitly, because SwiftData evaluates `contains("")` as false.

## Capture data flow

```
NSPasteboard.general
     │  changeCount poll (Timer, 0.5 s default, 25% tolerance) — main actor, reads one integer
     ▼
ClipboardMonitor ──► skip? paused · self-generated · marker types · excluded app   (no content read)
     │  reads allow-listed representations only, bounded by size
     ▼  PasteboardSnapshot (Sendable)
CaptureCoordinator ── serial task chain ──► @concurrent capture(...)  (off the main thread)
     │                                         CaptureProcessor: sensitive check → classify → hash → thumbnail
     ▼  CaptureRecord (Sendable)
ClipboardRepository (actor, own ModelContext) ──► SwiftData store + BlobStore files
     │
     ▼  result
DiagnosticsCenter (counters) · HistoryStore.scheduleRefresh() · RetentionService.scheduleSoon()
```

Restoring an item goes the other way: `HistoryStore.copyToClipboard` calls `repository.pasteboardItems(for:)`, which feeds `PasteboardWriter.write`. The writer adds a self-marker type and registers the new change count with the monitor, so ClipStack never re-captures its own writes.

## Panel and paste flow

```
⇧⌘V ─► HotkeyService (Carbon) ─► PanelController.toggle()
           records targetApplication = frontmost app (ClipStack never activates)
           FloatingPanel (non-activating, key) + local key monitor
PanelViewModel ◄── repository.items(matching:offset:limit:) / count(matching:)  (pages of 100, 80 ms debounce)
   ⏎ / ⌘1–⌘9 ─► AppEnvironment.paste(item, mode)
                   repository.pasteboardItems(for:) ─► PasteService
                     1. PasteboardWriter.write (self-marked → never re-captured)
                     2. autoPaste ∧ AX trusted ∧ target ∧ ¬secure input ?
                     3. activate target if needed, wait 100 ms, post ⌘V (layout-aware key code)
                     otherwise copy only ─► ToastPresenter explains why
```

## Text recognition

```
image captured ─► repository (ocrStatus = pending)
RecognitionScheduler.schedule() (after image captures, at launch, when re-enabled)
   loop: nextPendingRecognition() ─► @concurrent TextRecognizer (Vision, ≤ 2400 px) ─► sensitive check
         ─► setRecognizedText (indexes into searchText/searchIndex, ocrStatus = done | skipped)
```

## Components

| Type | Isolation | Responsibility |
|---|---|---|
| `ClipboardMonitor` | `@MainActor` | Polls `changeCount`, runs the metadata-only privacy checks, reads the allowlisted representations |
| `SystemPasteboard` / `MockPasteboard` | `@MainActor` | `PasteboardProviding`: real `NSPasteboard` or the test double |
| `CaptureCoordinator` | `@MainActor` + `@concurrent` work | Orders captures and sends heavy work off the main thread |
| `CaptureProcessor` | `Sendable` value | Content privacy check, classification, hashing, thumbnail. Pure. |
| `ClipboardClassifier`, `CodeDetector` | `Sendable` / static | Kind, preview, search text, link host, language guess |
| `SensitiveContentDetector`, `PrivacyFilter` | `Sendable` | Heuristic secret detection; marker and exclusion rules |
| `ContentHasher` | static | Identity hashes (duplicate detection), blob keys |
| `ClipboardRepository` | `actor` | All SwiftData reads and writes, blob lifecycle, retention enforcement |
| `BlobStore` | `Sendable` | Content-addressed (or HMAC-named) files with 0600 permissions, atomic writes |
| `PayloadCipher` | `Sendable` | AES-256-GCM envelope with optional LZFSE compression; HKDF subkeys; HMAC blob names |
| `KeychainKeyStore` / `InMemoryKeyStore` | `Sendable` | `StorageKeyProviding`: the master key from the login Keychain, or memory for tests and demo |
| `StoreCompactor` | static | Requested `VACUUM` of the SQLite store before SwiftData opens it |
| `PowerEvents` | `@MainActor` | Sleep and wake notifications; the environment stops and resumes monitoring and OCR |
| `RetentionPlanner` / `RetentionService` | pure / `@MainActor` | Which items to delete; when to run (launch, debounced after capture, hourly) |
| `SettingsStore` | `@MainActor @Observable` | Preferences, plus `CapturePolicy` / `RetentionPolicy` snapshots |
| `HistoryStore` | `@MainActor @Observable` | Sendable summaries for the UI; copy back, pin, delete, clear |
| `PanelController` / `FloatingPanel` | `@MainActor` | Window, placement on the active display, show/hide, key routing |
| `PanelViewModel` | `@MainActor @Observable` | Query, filter, paging, selection, pins (order, titles, ⌘1–⌘9), delete confirmation |
| `HotkeyService` | `@MainActor` | Global hotkeys via Carbon (panel; paste-next while a queue is active); no permission needed |
| `PasteQueue` | `@MainActor @Observable` | In-memory ordered queue of items to paste one by one |
| `RecognitionScheduler` / `TextRecognizer` | `@MainActor` / static | Background OCR of pending images, one at a time |
| `PreviewController` | `@MainActor` | Non-key preview window beside the panel |
| `SnippetEditorController` | `@MainActor` | Window for writing snippets and editing item text |
| `DevToolsWindowController` / `DevToolsModel` | `@MainActor` (+ detached work) | Developer Tools window; parsing, diffing and matching run off the main thread with debouncing |
| `JSONTool`, `TextDiff`, `RegexPattern`, `SyntaxHighlighter`, `PromptTemplate`, `TextStatistics` | `Sendable` / static | Pure developer-tool logic, unit-tested without UI |
| `CodeTextView` | SwiftUI ⇄ `NSTextView` | Plain-text code editor with syntax colours and match highlights (no smart substitutions) |
| `PasteService` | `@MainActor` | Clipboard write, then optional ⌘V into the target app; copy-only fallbacks |
| `LaunchAtLogin`, `AccessibilityPermission`, `KeyboardLayout`, `SecureInput` | static | Thin wrappers over system APIs |
| `AppEnvironment` | `@MainActor` | Composition root: builds and wires everything; not created under XCTest; demo variant in DEBUG |

## Persistence

- **Metadata**: SwiftData (`SchemaV2` current, `SchemaV1` frozen, `ClipStackMigrationPlan` with a lightweight V1→V2 stage). Stored at `~/Library/Application Support/<bundle id>/History.store`. CloudKit is explicitly disabled.
  - `ClipboardItem`: one history entry. It holds:
    - kind, preview, search text and `searchIndex`
    - source, plus `sourceSearchText` for `app:` search
    - pin and pin order, custom title, snippet flag
    - recognized text and OCR status
    - sizes and other metadata
  - `ClipboardCollection` (V3): name, order, many-to-many `items`. Items in any collection are permanent.
  - `ClipboardRepresentation`: one stored pasteboard type of one pasteboard item, identified by `itemIndex` and `order`.
- **Payloads**: up to 128 KB inline in the database. Larger payloads go to `Blobs/<2-char prefix>/<sha256>`, and thumbnails to `Thumbnails/…`. Identical payloads are stored once. A file is deleted when nothing references it any more, and a sweep at launch removes orphaned files.
- **Recovery**: if the store cannot be opened, it is renamed `History-unreadable-<timestamp>.store` (never deleted) and a fresh store is created. Diagnostics report this. If Application Support cannot be used at all, the app falls back to an in-memory store and says so.

## Encryption at rest (M6)

```
capture → CaptureRecord → repository.apply
    payload ≤ 128 KB  → seal(compress?(bytes)) → ClipboardRepresentation.inlineData   (isSealed = true)
    payload > 128 KB  → seal(…) → Blobs/<HMAC name>                                      (isSealed = true)
    thumbnail         → seal(…) → Thumbnails/<HMAC name>                                 (thumbnailSealed = true)
    preview, search text, titles → plain columns (searchable by predicate)
read: payload(of:) → open → bytes; errors become PayloadError.keyUnavailable / .damaged / .missing
launch: Keychain key → PayloadCipher (or nil + "Encryption: Off") → encryptPendingPayloads (batches)
        → request compaction → next launch: StoreCompactor.compactIfRequested → ModelContainer
```

## Threading rules

- The UI never touches SwiftData models; it receives `ClipboardItemSummary` values.
- Classification, hashing, thumbnailing, blob I/O and database work all run off the main thread. Pasteboard reads happen on the main actor and are bounded by the allowlist and the size limit.
- Swift 6 language mode with complete concurrency checking. The build has no concurrency warnings.

## Testing seams

- `PasteboardProviding` → `MockPasteboard`, which records every data read so tests can prove nothing was read.
- `SettingsStore(defaults:)` → an isolated `UserDefaults` suite.
- `ClipboardRepository` → a temporary on-disk store per test.
- `ClipboardMonitor` takes closures for the policy, the frontmost app and app names.
