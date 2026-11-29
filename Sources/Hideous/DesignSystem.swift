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
    /// Live accent. Used only while Clean Mode is on, never as decoration.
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
    }

    /// Type is always SF Pro at system sizes. No custom fonts, no all caps.
    enum Font {
        static let title = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let label = SwiftUI.Font.system(size: 12, weight: .medium)
        static let body = SwiftUI.Font.system(size: 12)
        static let caption = SwiftUI.Font.system(size: 11)
        static let symbol = SwiftUI.Font.system(size: 13, weight: .medium)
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

    /// Motion is short and physical. Nothing loops except the live pulse.
    enum Motion {
        static let quick = Animation.easeOut(duration: 0.18)
        static let standard = Animation.spring(response: 0.35, dampingFraction: 0.82)
        static let eye = Animation.spring(response: 0.35, dampingFraction: 0.7)
        /// Duration for covers and shields fading in and out.
        static let fade: TimeInterval = 0.25
        /// Duration for the menu bar eye opening or closing.
        static let eyeBlink: TimeInterval = 0.28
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
