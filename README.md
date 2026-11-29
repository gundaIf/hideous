# Hideous

A quiet macOS menu bar app that hides everything you don't want seen the moment someone can see your screen.

Hideous notices when you start sharing your screen, recording it or mirroring a display. It then switches on **Clean Mode**:

- **Desktop:** icons disappear behind your wallpaper, or behind a calm gradient
- **Notifications:** a Focus turns on through Shortcuts
- **Private apps:** apps you choose are covered with frosted glass, or hidden
- **Dock:** auto-hides, then returns to how it was

When sharing stops, everything goes back exactly as it was. If Hideous quits unexpectedly, the next launch restores everything.

The menu bar eye is closed while you're private, and opens in coral while you're live.

## Requirements

- macOS 14 or later
- Xcode 15 or later, or the Xcode Command Line Tools

## Build and run

```sh
scripts/build-app.sh          # builds build/Hideous.app
open build/Hideous.app
```

To work in Xcode, open `Package.swift`. For permission prompts to behave, run the built app rather than the bare executable.

## Controls

- **Click** the eye to open the popover.
- **Option-click** or **right-click** the eye to toggle Clean Mode.
- Press **⌃⌥⌘H** anywhere to toggle Clean Mode.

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
| `EyeIcon.swift` | Draws the eye for the menu bar and SwiftUI |
| `PopoverView.swift` | The popover UI |
| `DesignSystem.swift` | Design tokens (see `DESIGN.md`) |

## Privacy

No account, no analytics, no network. Nothing leaves your Mac.
