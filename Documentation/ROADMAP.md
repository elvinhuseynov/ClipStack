# Roadmap

Each milestone stays in scope: features from a later milestone are not started early.

## Milestone 0: Project foundation ✅
Environment inspection, Git repository, Xcode project, xcconfig-based branding, menu bar app, settings window, design tokens, documentation, and the build / test / lint / verify / run / package scripts.

## Milestone 1: Clipboard engine ✅
- `changeCount` monitoring
- Capture of text, rich text, HTML, URLs, images (including screenshots) and file URLs, preserving multiple items and representations
- Classification: text, rich text, code with a language guess, link, image, file
- SwiftData persistence plus a blob store; thumbnails
- Duplicate detection, retention (age, count, size), pinned items kept
- Marker and exclusion privacy, sensitive-content detection, pause, clear
- Self-write suppression; restoring items to the clipboard
- 99 unit tests

## Milestone 2: Premium clipboard interface ✅
Also delivered: **permanent pinned items** (titles, ordering, ⌘1–⌘9, menu bar section).

- Floating horizontal panel (non-activating `NSPanel`) near the bottom of the active display, respecting the Dock and menu bar
- Cards for each kind, using the design system; lazy thumbnails
- Category filters, live search (with search tests), pinned access, item count, shortcut hints, empty states
- Keyboard navigation (←/→, ⏎, ⎋, ⌘F, ⌘P, ⌘⌫); light and dark appearance; Reduce Motion
- Appearance and panel-position settings
- Responsive with 10k items

## Milestone 3: System integration ✅
- Global ⌘⇧V (Carbon `RegisterEventHotKey`), customizable
- Auto-paste via a synthetic ⌘V, Accessibility onboarding, copy-only fallback, Secure Input detection
- Paste as plain text (⌘⇧⏎)
- Launch at login (`SMAppService.mainApp`)
- Multiple displays, fullscreen apps, Spaces

## Milestone 4: Productivity ✅
Collections, permanent snippets, multi-select, sequential paste queue, better classification, search filters, Vision OCR for images, expanded previews.

## Milestone 5: Developer tools ✅
A separate Developer Tools window (Inspect & Format, Compare, Regex, Library); JSON validation and order-preserving formatting; syntax highlighting in cards, preview and tools; regex testing and history search; snippet types (command, SQL, prompt with placeholders); text diff; character, word, line and byte counts. Schema V4. The panel gains only ⌘T, ⌘D and two context-menu items, all hidden when the feature is off.

## Milestone 6: Performance, privacy and release ✅
- Profiling: idle CPU, memory, leaks, 10k-item history in the live UI and in tests
- Image storage: lossless compression before encryption (uncompressed TIFF shrinks dramatically), deduplication kept
- Encryption at rest: AES-256-GCM payloads and thumbnails, key in the Keychain, background encryption of existing history, store compaction (schema V5)
- Error handling for damaged, missing or undecryptable data, disk-full and storage errors
- Sleep and wake handling; restart, migration (V1–V5) and corruption-recovery tests
- App icon; stripped, hardened Release build; `.app`, zip and `.dmg`; install, uninstall and distribution docs, uninstall script

## Post-beta: text capture and portability ✅
- Copy the text in an image from the panel (⇧⌘C, context menu), and paste it as plain text (⇧⌘⏎)
- Opt-in screen text capture: global ⇧⌘2, drag a rectangle on any display, text is copied and added to history (Screen Recording permission, own Settings tab)
- Export and import of history with pins, titles, snippets and collections; password-encrypted `.clipstack` files; merging import

## Possible next steps (not planned)
- Encrypted search index (needs a different persistence layer, D37)
- Developer ID signing and notarization for public release (DISTRIBUTION.md)
- Opt-in update checks
