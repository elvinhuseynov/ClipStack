# Design System

The goal is to feel like a first-party macOS utility: quiet, fast and precise. Spotlight's restraint is the model, with PastePal-style visual cards for history. No custom branding assets are copied from other apps.

Tokens live in [`UI/Theme/DesignTokens.swift`](../ClipStack/UI/Theme/DesignTokens.swift). Views use tokens, never hard-coded numbers.

## Principles

1. **System first.** Use system fonts, system colours, materials (`.regularMaterial` / `NSVisualEffectView` with `.hudWindow` or `.popover`) and SF Symbols.
2. **Content is the hero.** Cards show the copied content. Chrome stays low-contrast.
3. **Restrained colour.** The accent colour marks selection and focus only. Content-type colour appears only as small glyph tints, if at all.
4. **Keyboard first.** Every action has a key, and selection is always visible.
5. **Short motion.** 120–260 ms. Nothing bounces. With Reduce Motion on, nothing animates.

## Spacing (4-pt scale)

| Token | Value | Use |
|---|---|---|
| `xxs` | 2 | hairline gaps |
| `xs` | 4 | icon to label |
| `s` | 8 | inside cards |
| `m` | 12 | card padding |
| `l` | 16 | between cards, panel padding |
| `xl` | 24 | section spacing |
| `xxl` | 32 | large separations |

## Radii

`small` 6 (badges) · `medium` 10 (controls) · `card` 14 · `panel` 22. A nested shape's radius equals its container's radius minus the padding between them.

## Typography

| Token | Spec | Use |
|---|---|---|
| `panelTitle` | 13 semibold | panel header |
| `search` | 15 regular | search field |
| `cardBody` | 12 regular | text previews |
| `cardCode` | 11 monospaced | code previews |
| `cardMeta` | 10.5 medium, secondary | app name, time, type |

## Colour

- Text: `primary` / `secondary` / `tertiary` label colours only.
- Card fill: `controlBackgroundColor` at 60% on top of the panel material.
- Selection: a 2 pt accent-colour ring plus a subtle accent tint (10–15%).
- Status: green (healthy), orange (needs attention), red (blocked), always paired with text.
- Both appearances are verified for every component. No colour is hard-coded for only light or only dark mode.

## Elevation

- Cards: shadow radius 6, opacity 0.12. Removed when Increase Contrast is on, and replaced by a separator-colour border.
- Panel: shadow radius 24, opacity 0.25. Material background, 22 pt corner radius.

## Motion

`DesignTokens.Motion.animation(_:reduceMotion:)` must wrap every animation.

| Token | Spec | Use |
|---|---|---|
| `quick` | easeOut 0.12 s | selection changes |
| `standard` | easeInOut 0.18 s | filter changes, list updates |
| `panel` | spring 0.26 s, damping 0.9 | panel appear and disappear |

## Card anatomy (M2)

```
┌──────────────────────────────┐
│ [app icon] App Name     📌   │  ← cardMeta, secondary
│                              │
│  Content preview             │  ← cardBody / cardCode / thumbnail
│  (kind-specific layout)      │
│                              │
│ [kind glyph] Text · 2m ago   │  ← cardMeta, tertiary
└──────────────────────────────┘
```

Each kind gets its own preview:

| Kind | Preview |
|---|---|
| Text | Up to about 8 lines, truncated at the tail |
| Code | Monospaced, with a language badge |
| Image | Aspect-fit thumbnail and its dimensions |
| Link | Host large, full URL small |
| File | Native file icon, name, type, and "+N more" for several files |

## Accessibility

- Every icon-only control has an accessibility label.
- Cards expose kind, source and relative time as one accessibility element.
- The app respects Reduce Motion, Increase Contrast and Reduce Transparency (which falls back to an opaque window background).
- No information is conveyed by colour alone.

## Settings

Settings use native toolbar tabs (`NSTabViewController`, `.toolbar` style) and `Form` with `.formStyle(.grouped)`. Explanations go in footers in footnote style, written in plain language.

## Card states (implemented in M2)

| State | Treatment |
|---|---|
| Default | `cardFill` with a hairline `separator` border at 50% and a subtle shadow (no shadow with Increase Contrast) |
| Selected | 2 pt accent-colour border; the strip scrolls to keep it visible |
| Pending delete (pinned) | 2 pt red border plus a footer notice "Press ⌘⌫ again…" |
| Pinned | Header badge: "⌘N" in an accent capsule for pins 1–9, otherwise a pin glyph |
| Titled | The custom title as a semibold line under the header; the content preview follows |
| Renaming | The title line becomes a rounded text field; ⏎ saves, ⎋ cancels |

Filter chips are capsules: the selected chip has a 18% accent fill and semibold text, the others secondary text only. Empty states use a light 30 pt SF Symbol, a semibold title and one or two lines of secondary text.

Toasts are a material capsule near the bottom of the active display, 13 pt medium text with an SF Symbol. They show for 1.8 s, never take focus, and are announced to VoiceOver.

## Milestone 4 additions

| Element | Treatment |
|---|---|
| Multi-selection | Every selected card gets a 1.5 pt accent border and a 6% accent tint, plus a numbered accent circle (selection order) in the header. The keyboard cursor keeps the 2 pt border. The footer switches to selection actions. |
| Collection chips | Follow the filter chips after a thin divider, with a `folder` glyph. The chip row scrolls horizontally when it overflows. |
| Collected items | A small `folder.fill` glyph in the card header |
| Snippets | The header shows `square.and.pencil` and "Snippet" instead of a source app |
| Colour cards | A rounded swatch (hairline border) filling the preview area, the literal below in monospaced type, and the hex value in the footer |
| Recognised text | A `text.viewfinder` glyph in the image card footer |
| Inline "new collection" field | A material capsule with an accent border, floating over the card strip |
| Preview window | Same material and radius as the panel, 760 × up to 520 pt, above (or below) the panel. The header shows the title and a metadata line; the body depends on the kind. Text shows character, word and line counts. |

## Milestone 5 additions

| Element | Treatment |
|---|---|
| Syntax colours | `SyntaxTheme`: keyword `systemPink`, string `systemRed`, number and literal `systemPurple`, comment `secondaryLabelColor`, type `systemTeal`, call and tag `systemBlue`, key and attribute `systemOrange`, variable `systemGreen`. System colours, so both appearances work. Used in code cards, the preview and every Developer Tools editor. |
| Developer Tools window | Standard titled window, 980 × 640 pt (minimum 760 × 480), sidebar with the four tools (symbol, title, subtitle). Each tool starts with a header (accent symbol, title, subtitle, actions on the right). Editors are monospaced 12 pt on `textBackgroundColor` with a 6 pt radius and separator border. |
| Status line | Valid JSON: green check plus key/array/depth summary; duplicate keys in orange; errors in red with line and column, clickable to select the position. Never colour alone. |
| Diff rows | Old and new line numbers, a `+` / `−` marker, monospaced text; inserted rows tinted green 14%, deleted rows red 12%. Rows span the full width. |
| Regex matches | `findHighlightColor` at 45% behind each match; the match list shows capture groups as `$1 = …`. |
| Snippet types | Command `terminal`, SQL `cylinder.split.1x2`, Prompt `text.bubble`, Text `square.and.pencil`. The card header and preview show the type instead of a source app. |

## Milestone 6 additions

| Element | Treatment |
|---|---|
| App icon | Drawn by `Scripts/make-icon.swift` as vectors at every size: an 824 pt squircle (185 pt radius) on the 1024 pt macOS grid with the standard drop shadow; a blue gradient (`#6C9BFF` → `#4A6CF6` → `#2F3FC8`) with a soft top light; a stack of three cards, the front one white with an accent bar and two text lines, bold enough to read at 16 px |
| Encryption status | Settings › Privacy: "Encryption" row with a green "On" or orange "Off" badge, the reason when off, progress while existing items are encrypted, and a footer that states what is and isn't encrypted |
| Unreadable items | Toast "This item's stored data is damaged; delete it with ⌘⌫"; the preview shows a warning symbol, "This item can't be shown" and the reason |
