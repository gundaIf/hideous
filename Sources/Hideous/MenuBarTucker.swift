import AppKit

/// Tucks other menu bar icons away inside the eye.
///
/// A second status item, the divider, sits just left of the eye. Anything the user
/// Command-drags to the left of the divider is tucked away: while folded, the divider
/// grows wider than any screen, which pushes everything to its left out of the menu
/// bar. Unfolded, it shrinks to a thin chevron and the icons come back. No private APIs.
@MainActor
final class MenuBarTucker {
    /// Called with `true` when the icons unfold and `false` when they fold.
    var onUnfoldChange: ((Bool) -> Void)?

    private let eye: NSStatusItem
    private var divider: NSStatusItem?
    private let prefs: Preferences
    private var foldTimer: Timer?
    private var hoverWatcher: HoverWatcher?
    private var trackingArea: NSTrackingArea?

    /// True while Clean Mode is on: the icons stay folded until it ends.
    private var locked = false
    private(set) var isUnfolded = false

    var isEnabled: Bool { divider != nil }

    static let eyeName = "HideousEye"
    static let dividerName = "HideousDivider"

    /// On first run, places the eye and the divider at the right end of the menu bar,
    /// next to the system icons, so every icon already there starts tucked away.
    /// macOS stores a status item's position as its distance from the right edge
    /// under this key; after the first run, wherever the user drags them wins.
    /// Call before the status items are created.
    static func placeAtRightEndOnFirstRun() {
        let defaults = UserDefaults.standard
        let eyeKey = "NSStatusItem Preferred Position \(eyeName)"
        let dividerKey = "NSStatusItem Preferred Position \(dividerName)"
        guard defaults.object(forKey: eyeKey) == nil, defaults.object(forKey: dividerKey) == nil else { return }
        defaults.set(1, forKey: eyeKey)
        defaults.set(2, forKey: dividerKey)
    }

    init(eye: NSStatusItem, prefs: Preferences) {
        self.eye = eye
        self.prefs = prefs
        watchHover()
    }

    /// Adds or removes the divider. Turning tucking off shows every icon again.
    func setEnabled(_ enabled: Bool) {
        if enabled, divider == nil {
            // Created after the eye, so macOS places it just to the eye's left.
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = Self.dividerName
            if let button = item.button {
                button.setAccessibilityLabel("Hideous divider")
                button.target = self
                button.action = #selector(dividerClicked)
            }
            divider = item
            fold()
        } else if !enabled, let item = divider {
            cancelFold()
            NSStatusBar.system.removeStatusItem(item)
            divider = nil
            setUnfolded(false)
        }
    }

    /// Clean Mode folds the icons and keeps them folded until it ends.
    func setLocked(_ locked: Bool) {
        self.locked = locked
        if locked { fold() }
    }

    func toggle() {
        isUnfolded ? fold() : unfold()
    }

    func unfold() {
        guard let divider, !locked else { return }
        divider.length = DS.Size.dividerWidth
        divider.button?.image = DividerIcon.image
        setUnfolded(true)
        scheduleFold()
    }

    func fold() {
        cancelFold()
        guard let divider else { return }
        divider.button?.image = nil
        divider.length = Self.foldedLength
        setUnfolded(false)
    }

    // MARK: - Private

    /// Wider than any attached screen, so nothing to the divider's left can fit.
    private static var foldedLength: CGFloat {
        let widest = NSScreen.screens.map(\.frame.width).max() ?? 0
        return max(DS.Size.foldedMinimum, widest + DS.Size.foldedOverflow)
    }

    private func setUnfolded(_ unfolded: Bool) {
        guard unfolded != isUnfolded else { return }
        isUnfolded = unfolded
        onUnfoldChange?(unfolded)
    }

    @objc private func dividerClicked() {
        toggle()
    }

    /// Folds after a pause, but waits while the pointer is over the menu bar.
    private func scheduleFold() {
        cancelFold()
        foldTimer = Timer.scheduledTimer(withTimeInterval: DS.Motion.autoFold, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Self.pointerIsOverMenuBar { self.scheduleFold() } else { self.fold() }
            }
        }
    }

    private func cancelFold() {
        foldTimer?.invalidate()
        foldTimer = nil
    }

    private static var pointerIsOverMenuBar: Bool {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else { return false }
        let menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
        return point.y >= screen.frame.maxY - max(menuBarHeight, NSStatusBar.system.thickness)
    }

    private func watchHover() {
        guard let button = eye.button else { return }
        let watcher = HoverWatcher { [weak self] inside in
            guard let self, self.isEnabled, self.prefs.unfoldOnHover else { return }
            if inside { self.unfold() } else if self.isUnfolded { self.scheduleFold() }
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: watcher,
            userInfo: nil
        )
        button.addTrackingArea(area)
        hoverWatcher = watcher
        trackingArea = area
    }
}

/// Receives the eye button's mouse-entered and mouse-exited events.
private final class HoverWatcher: NSResponder {
    private let handler: @MainActor (Bool) -> Void

    init(handler: @escaping @MainActor (Bool) -> Void) {
        self.handler = handler
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        MainActor.assumeIsolated { handler(true) }
    }

    override func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated { handler(false) }
    }
}

/// A small chevron in the eye's style: 1.5 pt round stroke, template, drawn in code.
enum DividerIcon {
    static let image: NSImage = {
        let size = DS.Size.dividerGlyph
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(DS.Divider.inkOpacity).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            // Points left: the tucked icons live to the left.
            ctx.move(to: CGPoint(x: rect.maxX - 1.5, y: rect.maxY - 2))
            ctx.addLine(to: CGPoint(x: rect.minX + 1.5, y: rect.midY))
            ctx.addLine(to: CGPoint(x: rect.maxX - 1.5, y: rect.minY + 2))
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tucked icons"
        return image
    }()
}
