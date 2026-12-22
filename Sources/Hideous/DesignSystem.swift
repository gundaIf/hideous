import AppKit
import SwiftUI

// Hideous design system ("liminal"): see DESIGN.md.
//
// The idea: Hideous should barely be there. It borrows everything it can from
// macOS (SF Pro, SF Symbols, system materials, semantic colors) and adds only
// two things of its own: the eye, and one accent color that means "people can
// see your screen right now". Every value below sits on a 4 pt grid.

/// The only custom colors in the app.
enum Palette {
    /// Live accent. Used only by the eye, and only while Clean Mode is on.
    static let live = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.33, alpha: 1)
    static let liveColor = Color(nsColor: live)
}

enum DS {
    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let control: CGFloat = 6
        static let tile: CGFloat = 12
        static let shield: CGFloat = 12
    }

    enum Size {
        static let popoverWidth: CGFloat = 320
        static let tileIcon: CGFloat = 28
        static let headerEye: CGFloat = 40
        /// Segmented picker for the desktop style (Wallpaper / Calm).
        static let desktopPicker: CGFloat = 150
        /// Segmented picker for the shield style (Blur / Hide).
        static let shieldPicker: CGFloat = 110
        /// App icons in the private apps list.
        static let appIcon: CGFloat = 18
        /// The part of the eye's item that answers clicks and hover, at its right end.
        static let eyeHitWidth: CGFloat = 28
        /// Keeps the glyph off the item's very right edge when it's drawn into a wide item.
        static let eyeEdgeInset: CGFloat = 8
        /// The divider while open: just room for its drop line.
        static let dividerOpen: CGFloat = 8
        /// The width of macOS's « control, which the click shield covers.
        static let overflowControlWidth: CGFloat = 28
        /// The shield's fill: enough to catch clicks, too faint to see.
        static let shieldAlpha: CGFloat = 0.01
        /// Folded, the line is this much longer than the room it has, so macOS overflows
        /// it, and everything left of it, behind its «.
        static let overflowMargin: CGFloat = 24
        /// The widest one menu bar item can be, as a share of the screen. macOS drops
        /// anything wider on its own instead of overflowing the icons beside it. Measured
        /// on macOS 27.2 at 1440 pt: 704 pt works, 705 doesn't (half, less item padding).
        static let maxItemFraction: CGFloat = 0.48
        /// Spacing of the hit-test probes used to find menu bar items.
        static let scanStep: CGFloat = 4
        /// The menu bar adds this much padding to every item's length.
        static let itemPadding: CGFloat = 16
    }

    /// Type is always SF Pro at system sizes. No custom fonts, no all caps.
    enum Font {
        static let label = SwiftUI.Font.system(size: 12, weight: .medium)
        static let body = SwiftUI.Font.system(size: 12)
        static let caption = SwiftUI.Font.system(size: 11)
        static let symbol = SwiftUI.Font.system(size: 13, weight: .medium)
        /// The eye.slash glyph in the middle of a window shield.
        static let shieldSymbol = SwiftUI.Font.system(size: 24, weight: .medium)
        /// The small remove (xmark) glyph on app rows.
        static let dismissGlyph = SwiftUI.Font.system(size: 9, weight: .bold)
    }

    /// Semantic colors only, so light and dark mode come for free.
    enum Ink {
        static let primary = Color.primary
        static let secondary = Color.secondary
        static let fill = Color.primary.opacity(0.05)
        static let fillStrong = Color.primary.opacity(0.09)
        static let hairline = Color.primary.opacity(0.08)
        static let warning = Color.orange
    }

    /// Frosted glass over private windows.
    enum Shield {
        /// Dark tint over the hudWindow blur.
        static let tint = Color.black.opacity(0.28)
        /// Glyph and label on the glass.
        static let ink = Color.white.opacity(0.85)
    }

    /// The faint line on the open eye's left: drop icons there to tuck them away.
    enum DropLine {
        static let width: CGFloat = 1.5
        static let height: CGFloat = 14
        /// Template alpha, so the menu bar draws it as quiet secondary ink.
        static let opacity: CGFloat = 0.45
    }

    /// The eye's openness for each state: closed while folded, half open while
    /// the tucked icons are showing, fully open (and coral) in Clean Mode.
    enum EyeOpenness {
        static let folded: CGFloat = 0
        static let unfolded: CGFloat = 0.5
        static let live: CGFloat = 1
    }

    /// The eye's soft glow while live.
    enum Glow {
        static let opacity: Double = 0.45
        static let radius: CGFloat = 6
    }

    /// The calm desktop cover. It's tinted from the user's own wallpaper; these
    /// are the fallback when the wallpaper can't be read.
    enum Calm {
        static let fallbackTop = Color(red: 0.10, green: 0.11, blue: 0.14)
        static let fallbackBottom = Color(red: 0.17, green: 0.16, blue: 0.21)
        /// How much of the wallpaper's average color survives (the rest is black).
        static let topBrightness: CGFloat = 0.22
        static let bottomBrightness: CGFloat = 0.34
        /// The faint light in the upper left.
        static let highlight = Color.white.opacity(0.06)
        static let highlightCenter = UnitPoint(x: 0.3, y: 0.25)
        static let highlightRadius: CGFloat = 900
    }

    /// Motion is short and physical. Nothing loops except the live pulse.
    enum Motion {
        static let quick = Animation.easeOut(duration: 0.18)
        static let standard = Animation.spring(response: 0.35, dampingFraction: 0.82)
        static let eye = Animation.spring(response: 0.35, dampingFraction: 0.7)
        /// Duration for covers and shields fading in and out.
        static let fade: TimeInterval = 0.25
        /// Duration for the menu bar eye opening or closing.
        static let eyeBlink: TimeInterval = 0.28
        /// Unfolded icons fold away again after this long, unless the pointer
        /// is over the menu bar.
        static let autoFold: TimeInterval = 6
        /// How long to wait for the menu bar to lay out a resized item before measuring it.
        static let layoutSettle: TimeInterval = 0.3
        /// How often to check whether Accessibility permission has been granted.
        static let permissionPoll: TimeInterval = 2
        /// While folded, how often to check that the app's menus are untouched.
        static let menuWatch: TimeInterval = 0.5
        /// After an app launches, wait this long before reading its menus.
        static let launchMeasureDelay: TimeInterval = 2
        /// After the front app changes, how often to read its menus until they settle,
        /// and how many reads before giving up.
        static let menuSettlePoll: TimeInterval = 0.15
        static let menuSettleTries = 12
        /// If the front app's menus can't be read yet, try again after this long.
        static let menuReadRetry: TimeInterval = 2.5
        /// How many times to fit again for an app that keeps adding menus.
        static let settleRefits = 4
        /// How many times to take up more room if tucked icons still show after a fold.
        static let ensureHiddenTries = 3
    }
}

/// Rounded, quietly filled surface used for tiles and rows.
struct Surface: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .fill(highlighted ? DS.Ink.fillStrong : DS.Ink.fill)
            )
    }
}

extension View {
    func surface(highlighted: Bool = false) -> some View {
        modifier(Surface(highlighted: highlighted))
    }
}
