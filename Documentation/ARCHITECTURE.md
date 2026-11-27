# Architecture

ClipStack is one macOS app target built with SwiftUI and AppKit, with SwiftData for persistence. The architecture is pragmatic: services are concrete types, and protocols exist only where tests need a seam. The main seam is `PasteboardProviding`.

## Layout

```
ClipStack/
  App/                 Entry point, AppDelegate, AppEnvironment (composition root), Brand
  Core/
    Clipboard/         Monitoring, reading, classification, writing back
    Storage/           SwiftData repository, blob store, thumbnails, retention
    Privacy/           Marker/exclusion filter, sensitive-content detector, default exclusions
    Hashing/           ContentHasher (CryptoKit SHA-256)
    Settings/          SettingsStore (UserDefaults) and Sendable policy snapshots
    Diagnostics/       OSLog categories, in-memory counters (no content)
  Models/              SwiftData schema (versioned), Sendable value types
  Features/
    MenuBar/           Menu bar icon and menu (M1 review surface)
    History/           HistoryStore — main-actor view of history for the UI
    Settings/          AppKit-hosted settings window with SwiftUI panes
  UI/Theme, UI/Components   Design tokens and small shared views
  Resources/           Asset catalog
ClipStackTests/        XCTest unit tests and MockPasteboard
Config/                xcconfig files (branding, build settings, optional local signing)
Scripts/               build / test / lint / verify / run / package / setup-signing
```

Later milestones add `Core/Shortcuts`, `Core/Paste`, `Features/FloatingPanel`, `Features/Search` and `Features/Collections`. These folders are not created until there is code to put in them.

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
| `BlobStore` | `Sendable` | Content-addressed files with 0600 permissions, atomic writes |
| `RetentionPlanner` / `RetentionService` | pure / `@MainActor` | Which items to delete; when to run (launch, debounced after capture, hourly) |
| `SettingsStore` | `@MainActor @Observable` | Preferences, plus `CapturePolicy` / `RetentionPolicy` snapshots |
| `HistoryStore` | `@MainActor @Observable` | Sendable summaries for the UI; copy back, pin, delete, clear |
| `AppEnvironment` | `@MainActor` | Composition root: builds and wires everything; not created under XCTest |

## Persistence

- **Metadata**: SwiftData (`SchemaV1` in a `VersionedSchema`, with `ClipStackMigrationPlan`). Stored at `~/Library/Application Support/<bundle id>/History.store`. CloudKit is explicitly disabled.
  - `ClipboardItem`: one history entry (kind, preview, search text, source, pin, sizes, metadata).
  - `ClipboardRepresentation`: one stored pasteboard type of one pasteboard item, identified by `itemIndex` and `order`.
- **Payloads**: up to 128 KB inline in the database. Larger payloads go to `Blobs/<2-char prefix>/<sha256>`, and thumbnails to `Thumbnails/…`. Identical payloads are stored once. A file is deleted when nothing references it any more, and a sweep at launch removes orphaned files.
- **Recovery**: if the store cannot be opened, it is renamed `History-unreadable-<timestamp>.store` (never deleted) and a fresh store is created. Diagnostics report this. If Application Support cannot be used at all, the app falls back to an in-memory store and says so.

## Threading rules

- The UI never touches SwiftData models; it receives `ClipboardItemSummary` values.
- Classification, hashing, thumbnailing, blob I/O and database work all run off the main thread. Pasteboard reads happen on the main actor and are bounded by the allowlist and the size limit.
- Swift 6 language mode with complete concurrency checking. The build has no concurrency warnings.

## Testing seams

- `PasteboardProviding` → `MockPasteboard`, which records every data read so tests can prove nothing was read.
- `SettingsStore(defaults:)` → an isolated `UserDefaults` suite.
- `ClipboardRepository` → a temporary on-disk store per test.
- `ClipboardMonitor` takes closures for the policy, the frontmost app and app names.
