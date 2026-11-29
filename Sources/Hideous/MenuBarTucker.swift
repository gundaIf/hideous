import AppKit

/// Tucks menu bar icons away inside the eye.
///
/// Open the eye and a faint drop line shows on its left. Command-drag icons there, to
/// the eye's left, and close the eye: they're hidden inside it. Icons to the eye's right
/// always stay visible.
///
/// How: folded, the eye's status item grows leftward with its glyph pinned to the right
/// end, until there's no room left for the icons to its left. macOS then moves them
/// behind its own « overflow. No private APIs.
///
/// Safety: macOS may squeeze the frontmost app's menus instead of hiding icons, so the
/// width is never guessed. Accessibility gives the exact end of the app's menus (read
/// once per app while the menu bar isn't crowded), and the eye stops a clear margin
/// short of it. After every fold the menus are read again; if any moved or shrank, the
/// fold is undone at once and logged. Without Accessibility permission, tucking stays off.
@MainActor
final class MenuBarTucker {
    /// Called with `true` when the icons unfold and `false` when they fold.
    var onUnfoldChange: ((Bool) -> Void)?
    /// Called when a fold had to be undone because the app's menus moved.
    var onUnsafeFold: (() -> Void)?

    static let eyeName = "HideousEye"

    private let eye: NSStatusItem
    private let prefs: Preferences
    private var foldTimer: Timer?
    private var hoverWatcher: HoverWatcher?
    private var trackingArea: NSTrackingArea?
    private var appObserver: NSObjectProtocol?
    private var toggleObserver: NSObjectProtocol?
    private var glyph: NSImage?
    /// Bumped on every fold or unfold, so a stale check never applies.
    private var generation = 0
    /// Each app's menus as they are with the menu bar uncrowded, by bundle ID.
    private var naturalMenus: [String: [MenuBarAX.Menu]] = [:]
    /// The widest length macOS has refused, so it's never asked for again.
    private var refusedLength: CGFloat = .greatestFiniteMagnitude

    /// True while Clean Mode is on: the icons stay folded until it ends.
    private var locked = false
    private(set) var isEnabled = false
    private(set) var isUnfolded = true

    init(eye: NSStatusItem, prefs: Preferences) {
        self.eye = eye
        self.prefs = prefs
        hoverWatcher = HoverWatcher { [weak self] inside in self?.hoverChanged(inside) }
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Another app's menus take a different amount of room: fit again.
                guard let self, self.isEnabled, !self.isUnfolded else { return }
                self.fold()
            }
        }
        updateTracking()
        // Lets scripts fold and unfold: post "app.hideous.toggleTuck" as a distributed
        // notification (used for testing; harmless otherwise).
        toggleObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.hideous.toggleTuck"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.toggle() }
        }
    }

    /// Tucking needs both the setting and Accessibility permission.
    func setEnabled(_ enabled: Bool) {
        HideousLog.write("tucking \(enabled ? "on" : "off"), Accessibility \(MenuBarAX.isTrusted ? "allowed" : "not allowed")")
        let enabled = enabled && MenuBarAX.isTrusted
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled { fold() } else { unfold(scheduling: false) }
    }

    /// Clean Mode folds the icons and keeps them folded until it ends.
    func setLocked(_ locked: Bool) {
        self.locked = locked
        if locked, isEnabled { fold() }
    }

    func toggle() {
        isUnfolded ? fold() : unfold()
    }

    /// Sets the eye glyph. It's always drawn at the right end of the item.
    func setGlyph(_ image: NSImage) {
        glyph = image
        render()
    }

    /// True if a click at this point (in the eye button's coordinates) landed on the
    /// glyph, not on the empty stretch or drop line to its left.
    func isOnGlyph(_ point: NSPoint) -> Bool {
        guard let button = eye.button else { return true }
        return point.x >= button.bounds.maxX - DS.Size.eyeHitWidth
    }

    func unfold(scheduling: Bool = true) {
        guard !(locked && isEnabled) else { return }
        generation += 1
        cancelFold()
        setUnfolded(true)
        setLength(isEnabled ? DS.Size.eyeOpenWidth : NSStatusItem.squareLength)
        if scheduling, isEnabled { scheduleFold() }
    }

    func fold() {
        guard isEnabled else { return }
        cancelFold()
        generation += 1
        let current = generation
        setUnfolded(false)

        let key = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if let natural = naturalMenus[key] {
            apply(natural: natural, current: current)
            return
        }
        // First fold with this app in front: read its menus with the eye at its normal
        // width, so nothing is crowded, then fold.
        setLength(NSStatusItem.squareLength)
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current else { return }
            guard let menus = MenuBarAX.frontmostMenus() else {
                HideousLog.write("couldn't read the menus of \(key); leaving icons unfolded")
                self.unfold(scheduling: false)
                return
            }
            self.naturalMenus[key] = menus
            self.apply(natural: menus, current: current)
        }
    }

    // MARK: - Private

    /// Sizes the eye to stop a clear margin short of the app's menus, then checks.
    private func apply(natural: [MenuBarAX.Menu], current: Int) {
        guard let frame = eye.button?.window?.frame, let menusEnd = natural.map(\.frame.maxX).max() else {
            unfold(scheduling: false)
            return
        }
        let right = frame.maxX
        // macOS won't lay out one item wider than about half the screen.
        let screenWidth = eye.button?.window?.screen?.frame.width ?? NSScreen.main?.frame.width ?? 0
        let length = min(right - menusEnd - DS.Size.menuClearance,
                         screenWidth * DS.Size.maxScreenShare,
                         refusedLength - DS.Size.foldStep)
        guard length > DS.Size.eyeOpenWidth else { return }
        setLength(length)
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current else { return }
            self.check(natural: natural, length: length, right: right)
        }
    }

    /// Undoes the fold if macOS refused the width or the app's menus moved or shrank.
    private func check(natural: [MenuBarAX.Menu], length: CGFloat, right: CGFloat) {
        if let frame = eye.button?.window?.frame, abs(frame.maxX - right) > 2 || frame.width < length {
            // Refused: remember the limit and fold again below it.
            HideousLog.write("macOS refused a \(Int(length)) pt eye; trying smaller")
            refusedLength = length
            if refusedLength - DS.Size.foldStep > DS.Size.eyeOpenWidth { fold() } else { unfold(scheduling: false) }
            return
        }
        guard let now = MenuBarAX.frontmostMenus(),
              now.count == natural.count,
              zip(now, natural).allSatisfy({ $0.matches($1) })
        else {
            HideousLog.write("tucking moved the app's menus; unfolded to put them back")
            unfold(scheduling: false)
            onUnsafeFold?()
            return
        }
    }

    private func setLength(_ length: CGFloat) {
        eye.length = length
        render()
        updateTracking()
    }

    /// Draws the glyph pinned to the right end, with the drop line while open.
    private func render() {
        guard let button = eye.button, let glyph else { return }
        let length = eye.length
        let showsDropLine = isEnabled && isUnfolded
        guard length > 0 else {
            button.image = glyph
            return
        }
        let size = NSSize(width: max(glyph.size.width, length - DS.Size.eyeEdgeInset), height: glyph.size.height)
        let image = NSImage(size: size, flipped: false) { rect in
            glyph.draw(in: NSRect(x: rect.maxX - glyph.size.width, y: 0, width: glyph.size.width, height: glyph.size.height))
            if showsDropLine {
                NSColor.black.withAlphaComponent(DS.DropLine.opacity).setFill()
                NSBezierPath(
                    roundedRect: NSRect(x: rect.minX, y: rect.midY - DS.DropLine.height / 2,
                                        width: DS.DropLine.width, height: DS.DropLine.height),
                    xRadius: DS.DropLine.width / 2, yRadius: DS.DropLine.width / 2
                ).fill()
            }
            return true
        }
        image.isTemplate = glyph.isTemplate
        button.image = image
        button.imagePosition = .imageOnly
    }

    private func setUnfolded(_ unfolded: Bool) {
        guard unfolded != isUnfolded else { return }
        isUnfolded = unfolded
        onUnfoldChange?(unfolded)
    }

    private func hoverChanged(_ inside: Bool) {
        guard isEnabled, prefs.unfoldOnHover, !locked else { return }
        if inside { unfold() } else if isUnfolded { scheduleFold() }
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

    /// Hover only counts over the glyph, not the empty stretch to its left.
    private func updateTracking() {
        guard let button = eye.button, let hoverWatcher else { return }
        if let trackingArea { button.removeTrackingArea(trackingArea) }
        let width = eye.length > 0 ? eye.length : NSStatusBar.system.thickness
        let rect = NSRect(x: width - DS.Size.eyeHitWidth, y: 0, width: DS.Size.eyeHitWidth, height: NSStatusBar.system.thickness)
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: hoverWatcher, userInfo: nil)
        button.addTrackingArea(area)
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
