import AppKit

/// Tucks menu bar icons away inside the eye.
///
/// Open the eye and a faint drop line appears in the menu bar. Command-drag icons to the
/// left of the line and close the eye: they're tucked away inside it. Icons to the
/// line's right stay visible.
///
/// How: folded, the line's status item stretches leftward across the free room, until
/// the icons to its left have nowhere to go and macOS moves them behind its own «.
/// macOS won't lay out one item wider than about half the screen; if more room is
/// free, the eye's item stretches by the difference, its glyph pinned to the right end.
/// No private APIs.
///
/// Safety: macOS may squeeze the frontmost app's menus instead of hiding icons, so the
/// width is never guessed. Accessibility gives the exact end of every app's menus (read
/// ahead of time, from apps in the background, so folding never has to pause to
/// measure), and the line stops a clear margin short of it. After every fold the menus
/// are read again; if any moved or shrank, the fold is undone at once and logged.
/// Without Accessibility permission, tucking stays off.
@MainActor
final class MenuBarTucker {
    /// Called with `true` when the icons unfold and `false` when they fold.
    var onUnfoldChange: ((Bool) -> Void)?
    /// Called when a fold had to be undone because the app's menus moved.
    var onUnsafeFold: (() -> Void)?

    static let eyeName = "HideousEye"
    private static let dividerName = "HideousDropLine"

    private let eye: NSStatusItem
    /// The divider: a faint drop line while open. Icons to its left are tucked away.
    private var divider: NSStatusItem?
    private var launchObserver: NSObjectProtocol?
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
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Measure a new app's menus while it's still settling in the background.
                DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.launchMeasureDelay) { self?.measureMenus() }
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
        if enabled {
            measureMenus()
            makeDivider()
            unfold(scheduling: false)
            // Let the divider settle, note where everything sits, then fold.
            DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle * 2) { [weak self] in
                guard let self, self.isEnabled else { return }
                self.measureLayout()
                self.fold()
            }
        } else {
            unfold(scheduling: false)
            if let divider { NSStatusBar.system.removeStatusItem(divider) }
            divider = nil
            layout = nil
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
        setLength(NSStatusItem.squareLength)
        renderDivider(open: true)
        if scheduling, isEnabled { scheduleFold() }
        // While open, the bar isn't crowded: a good moment to measure.
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current, self.isEnabled else { return }
            self.measureMenus()
            self.measureLayout()
        }
    }

    func fold() {
        guard isEnabled else { return }
        cancelFold()
        generation += 1
        let current = generation
        setUnfolded(false)

        guard let app = NSWorkspace.shared.frontmostApplication,
              let layout, let baseline = MenuBarAX.frontmostMenus()
        else {
            HideousLog.write("couldn't read the menu bar; leaving icons unfolded")
            unfold(scheduling: false)
            return
        }
        // The app's menus at their natural width: measured ahead of time, or, failing
        // that, the widest menus seen in any app, which is always safe.
        let key = app.bundleIdentifier ?? ""
        let menusEnd = naturalMenus[key]?.map(\.frame.maxX).max()
            ?? naturalMenus.values.compactMap { $0.map(\.frame.maxX).max() }.max()
            ?? baseline.map(\.frame.maxX).max()
            ?? layout.dividerRight
        apply(layout: layout, menusEnd: menusEnd, baseline: baseline, current: current)
    }

    // MARK: - Private

    /// Where the divider and the eye sit while open: their frames are only reliable then.
    private struct Layout {
        var dividerRight: CGFloat
        var eyeRight: CGFloat
        var eyeLength: CGFloat
    }

    private var layout: Layout?

    private func measureLayout() {
        guard let dividerFrame = divider?.button?.window?.frame, let eyeFrame = eye.button?.window?.frame,
              isOnMenuBar(dividerFrame), isOnMenuBar(eyeFrame)
        else { return }
        layout = Layout(dividerRight: dividerFrame.maxX, eyeRight: eyeFrame.maxX,
                        eyeLength: eyeFrame.width - DS.Size.itemPadding)
    }

    /// Measures every running app's menus. Apps in the background report their menus at
    /// natural width; the front app does too while the icons are unfolded.
    private func measureMenus() {
        guard MenuBarAX.isTrusted else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let key = app.bundleIdentifier, !app.isActive || isUnfolded,
                  let menus = MenuBarAX.menus(of: app.processIdentifier), !menus.isEmpty
            else { continue }
            naturalMenus[key] = menus
        }
    }

    /// Creates the divider. macOS chooses where a new item first appears (usually near
    /// the eye); after that, it goes wherever the user drags it.
    private func makeDivider() {
        guard divider == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: DS.Size.dividerOpen)
        item.autosaveName = Self.dividerName
        item.button?.setAccessibilityLabel("Hideous divider")
        divider = item
    }

    private func isOnMenuBar(_ frame: NSRect) -> Bool {
        guard let screen = eye.button?.window?.screen ?? NSScreen.main else { return false }
        return frame.maxY > screen.frame.maxY - NSStatusBar.system.thickness - 1 && frame.width > 0
    }

    /// Stretches the divider across the free room up to a clear margin short of the app's
    /// menus. macOS caps one item at about half the screen; if more room is free, the eye
    /// stretches by the difference. Everything is set at once, then checked.
    private func apply(layout: Layout, menusEnd: CGFloat, baseline: [MenuBarAX.Menu], current: Int) {
        let screenWidth = eye.button?.window?.screen?.frame.width ?? NSScreen.main?.frame.width ?? 0
        let cap = min(screenWidth * DS.Size.maxScreenShare, refusedLength - DS.Size.foldStep)
        let needed = layout.dividerRight - menusEnd - DS.Size.menuClearance - DS.Size.itemPadding
        guard needed > DS.Size.dividerOpen else { return }
        let dividerLength = min(needed, cap)
        let extra = needed - dividerLength
        let eyeLength = min(layout.eyeLength + extra, cap)
        renderDivider(open: false)
        divider?.length = dividerLength
        if extra > 0 { setLength(eyeLength) }
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current else { return }
            self.check(baseline: baseline, layout: layout,
                       dividerLength: dividerLength, eyeLength: extra > 0 ? eyeLength : nil)
        }
    }

    /// Undoes the fold if macOS refused a width or the app's menus moved or shrank.
    private func check(baseline: [MenuBarAX.Menu], layout: Layout, dividerLength: CGFloat, eyeLength: CGFloat?) {
        let eyeGrowth = (eyeLength ?? layout.eyeLength) - layout.eyeLength
        var eyeOK = true
        if let eyeLength {
            if let frame = eye.button?.window?.frame {
                eyeOK = abs(frame.maxX - layout.eyeRight) <= 2 && frame.width >= eyeLength
            } else {
                eyeOK = false
            }
        }
        var dividerOK = false
        if let frame = divider?.button?.window?.frame {
            dividerOK = abs(frame.maxX - (layout.dividerRight - eyeGrowth)) <= 2 && frame.width >= dividerLength
        }
        if !eyeOK || !dividerOK {
            // Refused: remember the limit, put everything back, and fold once more below it.
            let refused = max(dividerLength, eyeLength ?? 0)
            HideousLog.write("macOS refused a \(Int(refused)) pt item; trying smaller")
            let retry = refused < refusedLength
            refusedLength = refused
            unfold(scheduling: false)
            if retry { DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in self?.fold() } }
            return
        }
        guard let now = MenuBarAX.frontmostMenus(),
              now.count == baseline.count,
              zip(now, baseline).allSatisfy({ $0.matches($1) })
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

    /// Open, the divider is a faint drop line; folded, it's empty.
    private func renderDivider(open: Bool) {
        guard let divider else { return }
        if open {
            divider.length = DS.Size.dividerOpen
            divider.button?.image = DividerLine.image
        } else {
            divider.button?.image = nil
        }
    }

    /// Draws the glyph pinned to the right end of the eye's item.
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

/// The divider's drop line: a short, rounded, quiet vertical stroke.
private enum DividerLine {
    static let image: NSImage = {
        let size = NSSize(width: DS.DropLine.width + 2, height: DS.DropLine.height)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.withAlphaComponent(DS.DropLine.opacity).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 1, y: 0, width: DS.DropLine.width, height: rect.height),
                xRadius: DS.DropLine.width / 2, yRadius: DS.DropLine.width / 2
            ).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Drop icons here to tuck them away"
        return image
    }()
}
