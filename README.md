# ClipStack

A native, private clipboard manager for macOS. Everything stays on your Mac: no accounts, no network, no telemetry.

> **Status:** Milestone 1 (clipboard engine) is complete. The floating clipboard panel comes in Milestone 2.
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

ClipStack runs from the menu bar (it has no Dock icon). Copy something, then open the menu bar icon to see it under **Recent**.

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
| `Scripts/package.sh` | Release build copied to `dist/ClipStack.app` plus a zip |
| `Scripts/setup-signing.sh [--ad-hoc]` | Create or remove the gitignored `Config/Local.xcconfig` signing override |

## Install and uninstall (personal use)

**Install.** Run `Scripts/package.sh`, then drag `dist/ClipStack.app` to `/Applications`.

**Uninstall:**
1. Quit ClipStack from its menu.
2. Delete `/Applications/ClipStack.app`.
3. Delete the history: `rm -rf ~/Library/Application\ Support/app.clipstack.ClipStack`
4. Delete the settings: `defaults delete app.clipstack.ClipStack`
5. Optionally remove ClipStack from System Settings › Privacy & Security › Paste from Other Apps.

## Documentation

- [ARCHITECTURE.md](Documentation/ARCHITECTURE.md): modules, data flow, threading
- [DECISIONS.md](Documentation/DECISIONS.md): decisions, technical risks and the reasoning behind them
- [PRIVACY.md](Documentation/PRIVACY.md): what is captured, what is not, where it is stored
- [DESIGN_SYSTEM.md](Documentation/DESIGN_SYSTEM.md): visual language for the UI milestones
- [TESTING.md](Documentation/TESTING.md): automated tests and the manual checklist
- [ROADMAP.md](Documentation/ROADMAP.md) and [PROGRESS.md](Documentation/PROGRESS.md)
