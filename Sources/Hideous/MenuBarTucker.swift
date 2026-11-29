import AppKit

/// Tucks other menu bar icons away inside the eye.
///
/// The eye itself does the hiding. Folded, the eye's status item grows leftward until it
/// fills the status area, up to where the frontmost app's menus end, so every icon to its
/// left has no room and leaves the menu bar. The eye glyph stays pinned to the item's
/// right edge. Unfolded, the item shrinks back to a square and the icons return.
///
/// The width is fitted, not huge: on recent macOS an item wider than the space available
/// is dropped from the menu bar instead of pushing its neighbours away. The status area's
/// left edge moves with the frontmost app's menus, so it's measured each time the icons
/// fold and again whenever another app comes to the front. No private APIs.
@MainActor
final class MenuBarTucker {
    /// Called with `true` when the icons unfold and `false` when they fold.
    var onUnfoldChange: ((Bool) -> Void)?

    private let eye: NSStatusItem
    /// Invisible second pusher, just left of the eye. Present only while tucking is on.
    private var spacer: NSStatusItem?
    private let prefs: Preferences
    private var foldTimer: Timer?
    private var hoverWatcher: HoverWatcher?
    private var trackingArea: NSTrackingArea?
    private var appObserver: NSObjectProtocol?
    private var glyph: NSImage?
    /// Bumped on every fold or unfold, so a stale measurement never applies.
    private var generation = 0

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
                // Another app's menus may be wider or narrower: fit again.
                guard let self, self.isEnabled, !self.isUnfolded else { return }
                self.fold()
            }
        }
        updateTracking()
    }

    /// Turning tucking off shows every icon again.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if enabled {
            fold()
        } else {
            unfold(scheduling: false)
            if let spacer { NSStatusBar.system.removeStatusItem(spacer) }
            spacer = nil
        }
    }

    /// Clean Mode folds the icons and keeps them folded until it ends.
    func setLocked(_ locked: Bool) {
        self.locked = locked
        if locked, isEnabled { fold() }
    }

    func toggle() {
        isUnfolded ? fold() : unfold()
    }

    /// Sets the eye glyph. While folded it's drawn at the right end of the wide item.
    func setGlyph(_ image: NSImage) {
        glyph = image
        render()
    }

    /// True if a click at this point (in the eye button's coordinates) landed on the glyph,
    /// not on the empty stretch to its left.
    func isOnGlyph(_ point: NSPoint) -> Bool {
        guard let button = eye.button else { return true }
        return point.x >= button.bounds.maxX - DS.Size.eyeHitWidth
    }

    func unfold(scheduling: Bool = true) {
        guard !locked || !isEnabled else { return }
        generation += 1
        cancelFold()
        eye.length = NSStatusItem.squareLength
        spacer?.length = DS.Size.spacerRest
        render()
        updateTracking()
        setUnfolded(true)
        if scheduling, isEnabled { scheduleFold() }
    }

    func fold(attempt: Int = 0) {
        guard isEnabled else { return }
        cancelFold()
        generation += 1
        let current = generation
        setUnfolded(false)

        // Find the widest item macOS will still lay out. Wider than the status area
        // and it's refused, so search for the edge, starting from what fit last time
        // for this frontmost app.
        guard let start = eyeFrame(), isOnMenuBar(start), let screen = eyeScreen() else {
            // Not laid out yet (just launched): try again shortly.
            if attempt < 10 {
                DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
                    guard let self, self.generation == current else { return }
                    self.fold(attempt: attempt + 1)
                }
            }
            return
        }
        if spacer == nil {
            // The spacer is made once the eye has a real place, so it can ask for the
            // spot just left of it. Give macOS a moment to place it, then fold.
            makeSpacer(eyeDistanceFromRight: screen.frame.maxX - start.maxX)
            DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
                guard let self, self.generation == current else { return }
                self.fold()
            }
            return
        }
        let key = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        fit(eye, key: "eye|" + key, current: current) { [weak self] in
            guard let self, let spacer = self.spacer else { return }
            // macOS caps one item at about half the screen, so a second, invisible
            // item takes whatever room the eye couldn't.
            self.fit(spacer, key: "spacer|" + key, current: current) {}
        }
    }

    static let eyeName = "HideousEye"
    private static let spacerName = "HideousSpacer"

    private static func positionKey(_ name: String) -> String {
        "NSStatusItem Preferred Position \(name)"
    }

    /// On first run, asks for the eye to sit at the right end of the menu bar, next to
    /// the system icons, so everything already there starts tucked away. After that,
    /// wherever the user drags it wins. Call before the eye is created.
    static func placeEyeOnFirstRun() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: positionKey(eyeName)) == nil {
            defaults.set(1, forKey: positionKey(eyeName))
        }
    }

    /// macOS caps one status item at about half the screen, so the eye alone can't
    /// always fill the status area. A second, invisible item just left of it takes the
    /// rest. Positions are stored as a distance from the screen's right edge, so a
    /// point further than the eye asks for the spot just to its left.
    private func makeSpacer(eyeDistanceFromRight distance: CGFloat) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.positionKey(Self.spacerName)) == nil {
            defaults.set(Double(distance + 1), forKey: Self.positionKey(Self.spacerName))
        }
        let item = NSStatusBar.system.statusItem(withLength: DS.Size.spacerRest)
        item.autosaveName = Self.spacerName
        item.button?.setAccessibilityElement(false)
        spacer = item
    }

    /// Remembered folded widths, by item and frontmost app (their menus set the edge).
    private var fitted: [String: CGFloat] = [:]

    /// Grows an item to the widest length macOS still lays out, starting from what
    /// fit last time.
    private func fit(_ item: NSStatusItem, key: String, current: Int, done: @escaping () -> Void) {
        guard let frame = item.button?.window?.frame, isOnMenuBar(frame), let screen = eyeScreen() else { done(); return }
        let right = frame.maxX
        let ceiling = right - screen.frame.minX
        let floor = NSStatusBar.system.thickness
        if let known = fitted[key], known < ceiling {
            probe(item, known, right: right, current: current) { [weak self] fits in
                guard let self else { return }
                if fits {
                    self.search(item, lo: known, hi: min(ceiling, known + DS.Size.foldStep * 2), right: right, key: key, current: current, done: done)
                } else {
                    self.search(item, lo: floor, hi: known, right: right, key: key, current: current, done: done)
                }
            }
        } else {
            search(item, lo: floor, hi: ceiling, right: right, key: key, current: current, done: done)
        }
    }

    /// Binary search for the widest length macOS still lays out. `lo` fits, `hi` doesn't.
    private func search(_ item: NSStatusItem, lo: CGFloat, hi: CGFloat, right: CGFloat, key: String, current: Int, done: @escaping () -> Void) {
        guard hi - lo > DS.Size.foldStep else {
            fitted[key] = lo
            setLength(item, lo - DS.Size.foldedInset)
            DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
                guard let self, self.generation == current else { return }
                done()
            }
            return
        }
        let mid = ((lo + hi) / 2).rounded()
        probe(item, mid, right: right, current: current) { [weak self] fits in
            guard let self else { return }
            self.search(item, lo: fits ? mid : lo, hi: fits ? hi : mid, right: right, key: key, current: current, done: done)
        }
    }

    /// Sets a length and reports whether macOS laid it out: still anchored at the same
    /// right edge, and actually that wide. A refused item keeps its old left edge and
    /// reports a frame that runs off to the right.
    private func probe(_ item: NSStatusItem, _ length: CGFloat, right: CGFloat, current: Int, then: @escaping (Bool) -> Void) {
        setLength(item, length)
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current else { return }
            guard let frame = item.button?.window?.frame else { then(false); return }
            let fits = self.isOnMenuBar(frame) && abs(frame.maxX - right) <= 2 && frame.width >= length
            then(fits)
        }
    }

    // MARK: - Private

    private func setLength(_ item: NSStatusItem, _ length: CGFloat) {
        item.length = max(NSStatusBar.system.thickness, length)
        if item === eye {
            render()
            updateTracking()
        }
    }

    /// Draws the glyph pinned to the right end, whatever the item's width.
    private func render() {
        guard let button = eye.button, let glyph else { return }
        let length = eye.length
        guard length > 0 else {
            button.image = glyph
            return
        }
        let size = NSSize(width: max(glyph.size.width, length - DS.Size.eyeEdgeInset), height: glyph.size.height)
        let image = NSImage(size: size, flipped: false) { rect in
            glyph.draw(in: NSRect(x: rect.maxX - glyph.size.width, y: 0, width: glyph.size.width, height: glyph.size.height))
            return true
        }
        image.isTemplate = glyph.isTemplate
        button.image = image
        button.imagePosition = .imageOnly
    }

    private func eyeFrame() -> NSRect? {
        eye.button?.window?.frame
    }

    private func eyeScreen() -> NSScreen? {
        eye.button?.window?.screen ?? NSScreen.main
    }

    private func isOnMenuBar(_ frame: NSRect) -> Bool {
        guard let screen = eyeScreen() else { return false }
        return frame.maxY > screen.frame.maxY - NSStatusBar.system.thickness - 1 && frame.width > 0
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
        let width = eye.length > 0 ? max(NSStatusBar.system.thickness, eye.length) : NSStatusBar.system.thickness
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

