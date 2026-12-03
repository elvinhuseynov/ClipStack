# Security: storage map and threat model

This describes what ClipStack stores, where, how it is protected, and what it deliberately doesn't protect against. PRIVACY.md is the user-facing summary; DECISIONS.md D37–D42 give the reasoning. Everything here describes the code as of Milestone 6 and is backed by tests where noted.

## Storage map

| Where | What | Encrypted? | Removed when |
|---|---|---|---|
| `~/Library/Application Support/app.clipstack.ClipStack/History.store` (SQLite, via SwiftData) | **Per item:** preview (≤ 2,000 characters), lower-cased search text (≤ 50,000 characters), custom title, recognized image text, source app name and bundle ID, file *names*, link host, language, timestamps, sizes, pin and collection membership. **Per representation:** type identifier, size, and the payload itself if ≤ 128 KB. **Collections:** names and order. | **Payloads: yes** (AES-256-GCM envelope, `isSealed`). **All other columns: no**, so that search works in SQLite. | The item is deleted (⌘⌫, Clear History, retention). The file is compacted (`VACUUM`) at the next launch after a deletion, so the deleted rows don't stay in free pages. *Test: `testDeletedItemsLeaveNoTextAfterCompaction`.* |
| `History.store-wal`, `History.store-shm` (SQLite journal) | Recent changes to the database, in the same form as above | As above | Checkpointed by SQLite; truncated by compaction |
| `…/Blobs/<2 hex>/<64 hex>` | Payloads > 128 KB (large text, images, rich text). File names are keyed HMACs, so they reveal nothing about the content. | **Yes** (envelope; LZFSE-compressed first when it helps) | Immediately when no item references the file any more; orphans are swept at launch |
| `…/Thumbnails/<2 hex>/<64 hex>` | 512 px thumbnails of images | **Yes** | As for blobs |
| `…/History.store.compact` | Empty marker: "compact at next launch" | — | After compaction |
| Login Keychain, generic password "ClipStack history encryption key" (service `app.clipstack.ClipStack.storage-key`) | The 256-bit master key | Protected by the Keychain (your login password); not synchronised; readable only by ClipStack's signature | `Scripts/uninstall.sh`, or by hand in Keychain Access |
| `~/Library/Preferences/app.clipstack.ClipStack.plist` | Settings: shortcuts, retention, the excluded-apps list (bundle IDs and names), toggles. **No clipboard content.** | No | `defaults delete app.clipstack.ClipStack` |
| Unified log (subsystem `app.clipstack.ClipStack`) | Events only: kinds, byte counts, timings, error types, file names of moved-aside stores. **Never content** (all log calls use counts or fixed strings). | — | Rotated by macOS |
| Memory only | Panel summaries, thumbnail cache, the paste queue, Developer Tools input, recognized text before it's saved | — | Quit |
| The system clipboard | Whatever you paste from ClipStack (written with a marker so ClipStack doesn't record it again) | — | Replaced by the next copy |
| Screen text capture (memory only) | The pixels of the rectangle you dragged, then the recognized text | — | Discarded right after recognition; only the text is copied and recorded in history |
| `.clipstack` export files, wherever you save them | Decrypted content of the exported items with titles, pins, snippets, collections and recognized text | **With a password: yes** (AES-256-GCM, PBKDF2-HMAC-SHA256 600,000 iterations, header authenticated). **Without: no** (SHA-256 checksum against damage only); file mode 0600 | When you delete the file. ClipStack never deletes or keeps track of exports. |

**Never stored:**
- copies made while an excluded app is frontmost or declared as the source (not even read);
- copies marked concealed, transient or auto-generated, such as from password managers (not even read);
- text that looks like a secret, while detection is on;
- payloads over 50 MB;
- whatever was on the clipboard at launch.

*Tests: `ClipboardMonitorTests` (zero content reads for markers and exclusions), `PrivacyFilterTests`, `CapturePipelineTests.testSensitiveTextIsNeverPersisted`.*

**Files are referenced by path, not copied.** A copied file's *contents* never enter ClipStack's storage.

## Threat model

**Assets:** clipboard content (it may contain personal messages, code, credentials that slipped through, screenshots), and the history's metadata (what was copied, from which app, when).

| Adversary or situation | Protected? | How / why not |
|---|---|---|
| Network attacker, cloud provider | **Yes** | ClipStack makes no network connections at all |
| Someone with the Mac switched off, or a stolen disk | **Yes** | FileVault (always-on disk encryption on Apple silicon); payloads are additionally sealed |
| A copy of the data folder (shared disk, careless backup, another user account with admin rights reading files) | **Partly** | Payloads, images and thumbnails are unreadable without the Keychain key. **Previews, search text, titles and recognized text are readable** (D37). |
| Another app running as you, without your Keychain | **Partly** | It can read the folder (macOS doesn't restrict `Application Support`), so as above: metadata and search text yes, payloads no. Reading the key prompts for your Keychain password. |
| Malware with your password or an unlocked Keychain, or root | **No** | It can read the key or attach to processes. Out of scope for any app. |
| Someone using your unlocked Mac | **No** | They can open the panel like you can. Use the lock screen; pause recording for sensitive work. |
| Time Machine / other backups | **Partly** | `Application Support` is backed up: the database with its readable search text, and sealed payloads. The key is in the login Keychain (in the backup too, protected by your login password). Use an encrypted backup disk. |
| Password managers and secure fields | **Yes, best effort** | Concealed and transient types are never read; known password managers are excluded by default; secret-looking text is dropped. Detection is heuristic and can miss things; snippets aren't checked (you typed them). |
| Someone who gets an export file | **Yes with a password**; **no without** | A password-protected export is as strong as the password: PBKDF2 slows guessing but can't save a weak password. An export without a password is readable by anyone. |
| Screen capture beyond what you selected | **Yes** | The capture API is only called after you drag a rectangle with screen text turned on; ScreenCaptureKit captures that rectangle of one display; the image is never written to disk |
| Synthetic paste into the wrong app | **Mitigated** | ⌘V is only posted to the app that was frontmost when the panel opened, never while secure input is active, and only with Accessibility permission you granted |

## Residual risks and limits

- **Readable search text (D37).** Encrypting it would need a different database engine.
- **Compaction runs at launch**, so until ClipStack restarts, deleted rows can remain in free database pages. Retention deletions don't trigger compaction; only ⌘⌫, Clear History and the first encryption do.
- **Disk blocks aren't overwritten** when files are deleted. FileVault covers this when the Mac is off.
- **Not notarized yet.** Testers must trust the download; the SHA-256 on the website lets them check it's the published file.
- **No independent security audit** has been done. The protections above are implemented and unit-tested, not externally reviewed.
