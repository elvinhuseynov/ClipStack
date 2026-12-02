# Distribution (if ClipStack is ever released publicly)

ClipStack is built for personal installation (INSTALL.md). This document lists what public distribution would require. None of it has been done.

## Current state

| Aspect | Personal build |
|---|---|
| Signing | Apple Development (free Apple ID) or ad-hoc |
| Hardened Runtime | On in Release |
| Debug entitlement (`get-task-allow`) | Off in Release (D41) |
| App Sandbox | Off (D3: global hotkey, automatic paste, pasteboard polling and reading other apps' metadata are simpler unsandboxed) |
| Notarization | No |
| Gatekeeper on other Macs | Rejected; needs Open Anyway |
| Updates | Rebuild and replace |

## Tester download site (current)

`website/` holds a static download page that links to the latest tester `.dmg` on GitHub Releases (prerelease tag `v<version>-beta.<build>`, asset `ClipStack.dmg`), its SHA-256, and step-by-step "Open Anyway" instructions for a build that isn't notarized. The old `/downloads/ClipStack.dmg` URL redirects to the same asset. Download counts: `gh api repos/elvinhuseynov/ClipStack/releases --jq '.[] | [.tag_name, (.assets[] | select(.name == "ClipStack.dmg") | .download_count)] | @tsv'`.
- Netlify serves it (`netlify.toml`: publish `website/`, no build step, strict security headers, and redeploys only when `website/` changes).
- `Scripts/release-site.sh` builds the release, publishes the GitHub prerelease and updates the page.
- The page, the `.dmg` and the source repository are public.
- Switching to Option A only changes how the `.dmg` is signed; the site stays the same.

## Option A: direct download (Developer ID)

1. **Apple Developer Program** membership (paid, yearly).
2. Create a **Developer ID Application** certificate. Set `CODE_SIGN_IDENTITY = Developer ID Application` and `DEVELOPMENT_TEAM` in `Config/Local.xcconfig` (or a dedicated `Distribution.xcconfig`) with manual signing.
3. Keep the Hardened Runtime on. No extra runtime exceptions are needed: ClipStack does not load unsigned code, use JIT, or need debugger access.
4. Archive and sign: `xcodebuild archive`, then `xcodebuild -exportArchive` with `method = developer-id`, or sign `dist/ClipStack.app` with `codesign --force --options runtime --timestamp --sign "Developer ID Application: …"`.
5. Sign and **notarize** the disk image:
   ```bash
   xcrun notarytool store-credentials clipstack --apple-id <id> --team-id <team>   # once, app-specific password
   xcrun notarytool submit dist/ClipStack-<version>.dmg --keychain-profile clipstack --wait
   xcrun stapler staple dist/ClipStack-<version>.dmg
   spctl --assess --type open --context context:primary-signature -v dist/ClipStack-<version>.dmg
   ```
6. Choose an update mechanism. Sparkle is the usual choice: it needs an appcast feed and EdDSA-signed updates. That adds a network request (an update check), which today's privacy promise ("no network requests") rules out. It would have to be opt-in and disclosed in PRIVACY.md.
7. Change the bundle identifier (`Config/Branding.xcconfig`) to one you own before the first public build. TCC permissions and the Keychain key are tied to it, so it should not change afterwards.

**Effect on users:**
- Gatekeeper opens the app without warnings.
- Permissions and the Keychain key follow the Developer ID signature, so they survive updates.
- People who used a personal build are asked for permissions again, and they get a new key. Their old encrypted history can't be read, so export or clear it before switching.

## Option B: Mac App Store

This needs the App Sandbox, which conflicts with core features:
- Automatic paste posts a CGEvent and needs Accessibility. That is allowed for sandboxed apps only with a temporary-exception style justification, and App Review rejects it routinely for clipboard managers.
- Polling `NSPasteboard.general` is allowed, but reading the frontmost app's bundle ID for exclusions works differently.
- Launch at login would use `SMAppService` (already used).
- History would move into the app container.

**Conclusion:** possible only without automatic paste (copy-only mode). Not recommended.

## Checklist before a public release
- [ ] Bundle ID and name you own (`Config/Branding.xcconfig`)
- [ ] Developer ID signing, Hardened Runtime, notarized and stapled dmg
- [ ] `Scripts/verify.sh` passes; manual checklist (TESTING.md) done on a clean Mac and a clean user account
- [ ] Privacy policy published (PRIVACY.md is the basis), including the trade-offs in D37
- [ ] Decide on updates (Sparkle opt-in, or manual)
- [ ] Crash reporting: none today (no network). Rely on users sending `.ips` files.
- [ ] Version numbers: `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `Config/Branding.xcconfig`
