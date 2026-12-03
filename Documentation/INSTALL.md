# Installing and uninstalling ClipStack

ClipStack is built from source for personal use. You don't need a paid Apple Developer membership.

## Requirements
- A Mac with Apple silicon (Intel works too: the build is universal), macOS 14 Sonoma or later.
- Xcode 16 or later (developed with Xcode 27.2).
- Optional but recommended: a free Apple ID signed in to Xcode (Xcode › Settings › Accounts), so the app gets a stable signature.

## Install

```bash
git clone <this repository> ClipStack && cd ClipStack
Scripts/setup-signing.sh      # once: uses your Apple Development certificate if you have one
Scripts/package.sh            # Release build → dist/ClipStack.app, dist/ClipStack-<version>.zip and .dmg
```

Then either:
- open `dist/ClipStack-<version>.dmg` and drag **ClipStack** onto **Applications**, or
- copy `dist/ClipStack.app` to `/Applications` yourself.

Open ClipStack from Applications. It runs in the menu bar (no Dock icon). Press **⇧⌘V** to open the clipboard panel.

### First launch
1. **Clipboard access (macOS 15.4 and later).** The first time ClipStack records a copy, macOS may ask whether it may paste from other apps. Choose **Allow**. You can change this later in System Settings › Privacy & Security › Paste from Other Apps.
2. **Automatic paste (optional).** The first time you paste from the panel, ClipStack asks for Accessibility access so it can press ⌘V for you. Without it, ClipStack copies the item and you press ⌘V yourself.
3. **Keychain.** ClipStack creates its history encryption key in your login Keychain without asking. With an ad-hoc signed build (no Apple ID in Xcode), macOS may ask "ClipStack wants to use your confidential information stored in 'ClipStack history encryption key'" after each rebuild. Choose **Always Allow**.
4. **Launch at login.** Settings › General › Launch at login.

**Why `setup-signing.sh` matters.** macOS remembers privacy permissions and Keychain access per code signature. An ad-hoc signature changes with every build, so permissions would be requested again after each update. An Apple Development signature stays the same.

### Opening a copy built on another Mac
Builds are not notarized (that needs a paid membership; see DISTRIBUTION.md). If you copy the zip or dmg to another Mac, macOS blocks the first launch. Open System Settings › Privacy & Security, scroll to "ClipStack was blocked…", click **Open Anyway** and confirm. Only do this for a build you made yourself.

## Update

1. Quit ClipStack (menu bar icon › Quit).
2. Run `Scripts/package.sh` again and replace `/Applications/ClipStack.app`.
3. Open it.

Your history, pins, snippets and settings stay. When the storage format changes, ClipStack migrates the history automatically. If a migration ever fails, the old store is moved aside (renamed with `-unreadable-<date>`), never deleted. Before upgrading between milestones you may want to copy the data folder yourself (see below).

## Where ClipStack keeps data

| What | Where |
|---|---|
| History database | `~/Library/Application Support/app.clipstack.ClipStack/History.store` (+ `-wal`, `-shm`) |
| Large payloads and thumbnails (encrypted) | `…/app.clipstack.ClipStack/Blobs`, `…/Thumbnails` |
| Upgrade backups (if any) | `…/app.clipstack.ClipStack/Backup-pre-v*` |
| Settings | `~/Library/Preferences/app.clipstack.ClipStack.plist` (use `defaults`, not the file) |
| Encryption key | login Keychain, item "ClipStack history encryption key" |
| Logs (no clipboard content) | unified log, subsystem `app.clipstack.ClipStack` |

All of it stays on this Mac. ClipStack makes no network connections.

## Uninstall

### With the script

```bash
Scripts/uninstall.sh --dry-run     # shows what would be removed
Scripts/uninstall.sh               # asks before each step
Scripts/uninstall.sh --keep-data   # removes the app but keeps history, key and settings
```

The script:
1. quits ClipStack;
2. moves the app to the Trash;
3. deletes the data folder, including upgrade backups;
4. deletes the Keychain key;
5. deletes the settings;
6. resets ClipStack's privacy permissions (`tccutil reset All app.clipstack.ClipStack`).

### By hand
1. Quit ClipStack from its menu.
2. Move `/Applications/ClipStack.app` to the Trash.
3. Delete the history: `rm -rf ~/Library/Application\ Support/app.clipstack.ClipStack`
4. Delete the key: `security delete-generic-password -s app.clipstack.ClipStack.storage-key`, or delete "ClipStack history encryption key" in Keychain Access.
5. Delete the settings: `defaults delete app.clipstack.ClipStack`
6. Remove ClipStack from System Settings › Privacy & Security › Accessibility, › Paste from Other Apps and › Screen & System Audio Recording, or run `tccutil reset All app.clipstack.ClipStack`.
7. If you had turned on Launch at login, check System Settings › General › Login Items.

Deleting the key without deleting the history makes the encrypted content unreadable: items stay listed but can't be pasted.
