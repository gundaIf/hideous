# Hideous design system

**Liminal: Hideous should barely be there.** It borrows everything it can from macOS and adds only two things of its own: the eye, and one accent color. The tokens live in `Sources/Hideous/DesignSystem.swift`.

## Principles

1. **Native first.** Use SF Pro, SF Symbols, system materials and semantic colors. If macOS already has a control for something, use it.
2. **One accent, one meaning, one place.** Coral (`#FF6B54`) means "people can see your screen right now". It appears only on the eye (in the menu bar and the popover), and only while Clean Mode is on. The status line and the switch use standard system colors. Coral is never decoration.
3. **Quiet when private, unmistakable when live.** When Clean Mode is off, everything is monochrome. When it's on, the eye opens and glows.
4. **Hidden things look calm, not censored.** Private windows get frosted glass, never black boxes. The calm desktop cover is tinted from your own wallpaper, so it still feels like your Mac.
5. **Short, physical motion.** Springs and fades of about a quarter second. Nothing loops.
6. **No stray values.** Every size, color, opacity and duration comes from `DesignSystem.swift`. If a view needs a new value, it becomes a token first.

## Tokens

| Group | Tokens |
| --- | --- |
| Space (4 pt grid) | xxs 2, xs 4, s 8, m 12, l 16, xl 24 |
| Radius (continuous corners) | control 6, tile 12, shield 12 |
| Size | popover 320, tile icon 28, header eye 40, desktop picker 150, shield picker 110, app icon 18, eye hit width 28, glyph inset 8, drop line item 8, overflow margin 24, « shield 28 wide at 1%, item padding 16, scan step 4 |
| Type (SF Pro) | label 12 medium, body 12, caption 11, symbol 13 medium, shield symbol 24 medium, dismiss glyph 9 bold |
| Color | primary and secondary ink, fill 5%, strong fill 9%, hairline 8%, warning orange, live coral (eye only) |
| Materials | the popover's own material; shields use `hudWindow` behind-window blur with a 28% black tint and 85% white ink |
| Eye openness | folded 0, unfolded 0.5, live 1 |
| Eye glow | coral at 45%, 6 pt radius, only while live |
| Calm cover | wallpaper's average color darkened to 22% (top left) and 34% (bottom right), a 6% white highlight at (0.3, 0.25) with a 900 pt radius; falls back to a fixed deep blue-grey gradient if the wallpaper can't be read |
| Motion | quick 0.18 s ease-out (hover), standard spring 0.35 s (toggles, layout), eye spring 0.35 s, fade 0.25 s (covers and shields), blink 0.28 s (menu bar eye), auto-fold 6 s (tucked icons), layout settle 0.3 s (checking a resized item), permission poll 2 s, measure a launched app after 2 s, menu watch 0.5 s |

## The eye

The eye is the only custom glyph. It's drawn in code (`EyeGeometry`) in a 20 × 18 box with a 1.5 pt stroke and round caps.

- **Closed (folded):** one soft curve with three short lashes. It's a template image, so it matches the menu bar.
- **Half open (unfolded):** the tucked icons are showing. Still a template, never coral.
- **Open (live):** two lids and a pupil, in coral. Only Clean Mode opens the eye fully.
- Opening and closing is a single animation where the lids part, the lashes retract and the pupil grows.

## Tucking

Hideous adds two things to the menu bar: the eye, and a drop line that's only visible while the eye is open. The line is a 1.5 × 14 pt rounded stroke (template, 45% alpha) in an 8 pt item. Icons to its left are tucked away. Folded, the line's item is made 24 pt longer than the room it has, so macOS overflows it, and everything to its left, and draws its « beside the visible icons, which stay packed against the eye. The app's menus are never touched. A 28 pt window at 1% opacity covers the « so a click there opens the eye.

## Layout

- The popover is 320 pt wide with 16 pt padding.
- Sections are spaced 16 pt apart, and tiles sit 8 pt apart.
- The order from top to bottom is: header (eye, status line, switch; no title, and the switch carries the "Clean Mode" accessibility label), a 2 × 2 grid of scene tiles, the options for the tiles that are on, a hairline divider, the menu bar section (tuck toggle, unfold on hover, and a hint until it's dismissed), detection, issues, then the footer.
- Tiles fill quietly on hover. The icon circle uses the system accent color when the tile is on.
