# Hideous design system

**Liminal: Hideous should barely be there.** It borrows everything it can from macOS and adds only two things of its own: the eye, and one accent color. The tokens live in `Sources/Hideous/DesignSystem.swift`.

## Principles

1. **Native first.** Use SF Pro, SF Symbols, system materials and semantic colors. If macOS already has a control for something, use it.
2. **One accent, one meaning.** Coral (`#FF6B54`) means "people can see your screen right now". It shows up only while Clean Mode is on: the open eye, the status line and the main switch. It's never used for decoration.
3. **Quiet when private, unmistakable when live.** When Clean Mode is off, everything is monochrome. When it's on, the eye opens and glows.
4. **Hidden things look calm, not censored.** Private windows get frosted glass, never black boxes.
5. **Short, physical motion.** Springs and fades of about a quarter second. Nothing loops.

## Tokens

| Group | Tokens |
| --- | --- |
| Space (4 pt grid) | xxs 2, xs 4, s 8, m 12, l 16, xl 24 |
| Radius (continuous corners) | control 6, tile 12, shield 12 |
| Type (SF Pro) | title 15 semibold, label 12 medium, body 12, caption 11 |
| Color | primary and secondary ink, fill 5%, strong fill 9%, hairline 8%, warning orange, live coral |
| Materials | the popover's own material; shields use `hudWindow` behind-window blur with a 28% black tint |
| Motion | quick 0.18 s ease-out (hover), standard spring 0.35 s (toggles, layout), eye spring 0.35 s, fade 0.25 s (covers and shields), blink 0.28 s (menu bar eye) |

## The eye

The eye is the only custom glyph. It's drawn in code (`EyeGeometry`) in a 20 × 18 box with a 1.5 pt stroke and round caps.

- **Closed (private):** one soft curve with three short lashes. It's a template image, so it matches the menu bar.
- **Open (live):** two lids and a pupil, in coral.
- Opening and closing is a single animation where the lids part, the lashes retract and the pupil grows.

## Layout

- The popover is 320 pt wide with 16 pt padding.
- Sections are spaced 16 pt apart, and tiles sit 8 pt apart.
- The order from top to bottom is: header (eye, title, status, switch), a 2 × 2 grid of scene tiles, the options for the tiles that are on, a hairline divider, detection, issues, then the footer.
- Tiles fill quietly on hover. The icon circle uses the system accent color when the tile is on.
