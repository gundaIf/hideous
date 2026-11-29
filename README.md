# Hideous

<img src="docs/icon.png" width="128" alt="The Hideous icon: a closed eye on a dark rounded square">

A quiet macOS menu bar app that hides everything you don't want seen the moment someone can see your screen.

## Tuck menu bar icons inside the eye

1. **Click** the eye. It opens halfway, and a faint drop line appears in the menu bar.
2. Hold **⌘** and drag the icons you want hidden to the **left** of the line.
3. **Click** the eye again. It closes, and those icons are tucked away inside it.

Icons to the right of the line stay visible. The line starts at the far left, so nothing is hidden until you drag icons past it. The eye folds by itself 6 seconds after you open it, unless your pointer is over the menu bar. With **Unfold on hover** on (the default), resting the pointer on the eye opens it too. Icons always stay folded while Clean Mode is on, and you can turn tucking off in the popover.

Tucking needs **Accessibility** permission (see One-time setup). While icons are tucked, macOS shows its own « just left of the visible icons. Clicking it opens the eye, so the icons come back in place on the right. Hideous never touches the app's menus on the left.

How it works: folded, the line's menu bar item is made just too long to fit, so macOS moves it, and every icon to its left, into its overflow, and draws its « beside the visible icons. Hideous reads exactly where every app's menus end through Accessibility (ahead of time, so folding never pauses to measure) and checks them again after every fold. If they moved, or macOS ever shows the tucked icons over them, the eye opens at once. A faint, invisible window sits over the « so that clicking it opens the eye. No private APIs.

To fold or unfold from a script, post the distributed notification `app.hideous.toggleTuck`.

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

To keep permissions across rebuilds, run `scripts/make-signing-cert.sh` once. It creates a self-signed "Hideous Local Signing" identity in your login keychain, and `build-app.sh` signs with it from then on. Without it, builds are signed ad hoc and macOS asks for permissions again after each one.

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
| Tucking menu bar icons | Accessibility permission, so Hideous can see where the app's menus are. The popover has an Allow button, or add Hideous in System Settings › Privacy & Security › Accessibility. |

The build is ad hoc signed, so macOS may ask for these permissions again after each rebuild.

## How sharing is detected

macOS has no single public "screen is being shared" signal, so Hideous checks for a few hints every two seconds:

- a mirrored display
- Zoom's or Teams' sharing toolbar
- a browser's "is sharing your screen" bar (Chrome, Edge, Brave, Arc)
- the macOS screenshot and recording controls

These are heuristics, so if your app isn't caught, use the hotkey. See `Sources/Hideous/ShareDetector.swift`.

## App icon

The icon is drawn in code by `scripts/make-icon.swift` (the menu bar eye, closed, on a graphite squircle). Run `swift scripts/make-icon.swift` to regenerate `Resources/AppIcon.icns` and `docs/icon.png`.

## Project layout

| File | What it does |
| --- | --- |
| `CleanMode.swift` | Turns the scene on and off, restores it, and runs the crash safety net |
| `ShareDetector.swift` | Detects screen sharing, recording and mirroring |
| `DesktopCover.swift` | Covers the desktop icons on every screen |
| `WindowShield.swift` | Covers or hides private apps |
| `SystemControls.swift` | Controls Dock auto-hide and Focus through Shortcuts |
| `MenuBarTucker.swift` | Tucks menu bar icons away inside the eye |
| `MenuBarAX.swift` | Reads the app's menus through Accessibility, for safe tucking |
| `EyeIcon.swift` | Draws the eye for the menu bar and SwiftUI |
| `PopoverView.swift` | The popover UI |
| `DesignSystem.swift` | Design tokens (see `DESIGN.md`) |

## Privacy

No account, no analytics, no network. Nothing leaves your Mac.
