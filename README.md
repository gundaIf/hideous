# Hideous

A quiet macOS menu bar app that hides everything you don't want seen the moment someone can see your screen.

## Tuck menu bar icons inside the eye

Hideous keeps your menu bar down to one eye. Everything to the left of the eye is tucked away.

- **Click** the eye to unfold the tucked icons. The eye opens halfway. Click again to fold them, or just wait: they fold away after 6 seconds unless your pointer is over the menu bar.
- To keep an icon always visible, unfold, hold ⌘ and drag it to the right of the eye.
- If an icon stays visible while folded, unfold and ⌘-drag it a little further left.
- With **Unfold on hover** on (the default), resting the pointer on the eye unfolds the icons too.
- Icons always stay folded while Clean Mode is on. Turn tucking off in the popover to show every icon.

macOS shows its own « at the left of the status area while icons are hidden.

How it works: while folded, the eye's menu bar item grows leftward, with the glyph pinned to its right end, until it fills the status area. Icons to its left have no room, so macOS takes them off the menu bar. macOS won't lay out an item wider than the room available (or wider than about half the screen), so Hideous measures the widest size it accepts each time it folds and whenever another app comes to the front. A second, invisible item just left of the eye takes whatever room the eye can't. No private APIs.

## Clean Mode

Hideous notices when you start sharing your screen, recording it or mirroring a display. It then switches on **Clean Mode**:

- **Desktop:** icons disappear behind your wallpaper, or behind a calm gradient
- **Notifications:** a Focus turns on through Shortcuts
- **Private apps:** apps you choose are covered with frosted glass, or hidden
- **Dock:** auto-hides, then returns to how it was

When sharing stops, everything goes back exactly as it was. If Hideous quits unexpectedly, the next launch restores everything.

The menu bar eye is closed while your icons are tucked away, half open while they're showing, and fully open in coral while you're live.

## Requirements

- macOS 14 or later
- Xcode 15 or later, or the Xcode Command Line Tools

## Install a release

Download the zip from the Releases page, unzip it and drag Hideous.app to Applications. The app isn't notarized by Apple yet, so the first time you open it macOS says "Hideous" Not Opened. Click Done, then open System Settings > Privacy & Security, scroll down to the line about Hideous and click Open Anyway. Or run this in Terminal before opening it:

```sh
xattr -dr com.apple.quarantine /Applications/Hideous.app
```

## Build and run

```sh
scripts/build-app.sh          # builds build/Hideous.app
open build/Hideous.app
```

To work in Xcode, open `Package.swift`. For permission prompts to behave, run the built app rather than the bare executable.

## Controls

- **Click** the eye to unfold or fold the tucked icons. (With tucking turned off, a click opens the popover.)
- **Right-click** or **Option-click** the eye to open the popover.
- Press **⌃⌥⌘H** anywhere, or use the switch in the popover, to toggle Clean Mode.

## One-time setup

| Feature | What macOS needs |
| --- | --- |
| Noticing when you share | Screen Recording permission, so Hideous can read window titles such as "is sharing your screen". The popover has an Allow button. |
| Silencing notifications | Two shortcuts in the Shortcuts app named **Hideous On** and **Hideous Off**. Each one uses "Set Focus" to turn Do Not Disturb, or any Focus you like, on or off. |
| Hiding the Dock | Permission to control System Events. macOS asks the first time. |

The build is ad hoc signed, so macOS may ask for these permissions again after each rebuild.

## How sharing is detected

macOS has no single public "screen is being shared" signal, so Hideous checks for a few hints every two seconds:

- a mirrored display
- Zoom's or Teams' sharing toolbar
- a browser's "is sharing your screen" bar (Chrome, Edge, Brave, Arc)
- the macOS screenshot and recording controls

These are heuristics, so if your app isn't caught, use the hotkey. See `Sources/Hideous/ShareDetector.swift`.

## Project layout

| File | What it does |
| --- | --- |
| `CleanMode.swift` | Turns the scene on and off, restores it, and runs the crash safety net |
| `ShareDetector.swift` | Detects screen sharing, recording and mirroring |
| `DesktopCover.swift` | Covers the desktop icons on every screen |
| `WindowShield.swift` | Covers or hides private apps |
| `SystemControls.swift` | Controls Dock auto-hide and Focus through Shortcuts |
| `MenuBarTucker.swift` | Makes the eye tuck the other menu bar icons away |
| `EyeIcon.swift` | Draws the eye for the menu bar and SwiftUI |
| `PopoverView.swift` | The popover UI |
| `DesignSystem.swift` | Design tokens (see `DESIGN.md`) |

## Privacy

No account, no analytics, no network. Nothing leaves your Mac.
