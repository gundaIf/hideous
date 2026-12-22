import AppKit

/// Tucks menu bar icons away inside the eye.
///
/// Open the eye and a faint drop line appears in the menu bar. Command-drag icons to the
/// left of the line and close the eye: they're tucked away inside it. Icons to the
/// line's right stay visible.
///
/// How: folded, the line's status item is made just too long for the free room, so macOS
/// moves it and the icons to its left behind its own «.
/// macOS won't lay out one item wider than half the screen, so the line stops short of that.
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
    private var testObserver: NSObjectProtocol?
    private var scanObserver: NSObjectProtocol?
    private var clickObserver: NSObjectProtocol?
    private var glyph: NSImage?
    /// Bumped on every fold or unfold, so a stale check never applies.
    private var generation = 0
    /// Each app's menus as they are with the menu bar uncrowded, by bundle ID.
    private var naturalMenus: [String: [MenuBarAX.Menu]] = [:]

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
                // Another app's menus take a different amount of room: fit again, once
                // its menus have settled. The icons stay folded throughout.
                guard let self, self.isEnabled else { return }
                self.settleRefits = 0
                if self.isUnfolded {
                    // The eye was opened to protect the last app's menus: try this one.
                    if self.openedForSafety { self.foldAfterSettling() }
                } else {
                    self.refit()
                }
            }
        }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Measure a new app's menus while it's still settling in the background.
                DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.launchMeasureDelay) {
                    guard let self else { return }
                    self.measureMenus()
                    // It may have added an icon of its own, which can bring tucked ones back.
                    if self.isEnabled, !self.isUnfolded { self.ensureHidden(current: self.generation) }
                }
            }
        }
        updateTracking()
        // Lets scripts fold and unfold: post "app.hideous.toggleTuck" as a distributed
        // notification (used for testing; harmless otherwise).
        #if DEBUG
        // Test only: post "app.hideous.testPlaceDivider" with the object "N" to drag the
        // line (Hideous's own item, nobody else's) to just after the Nth icon. "all" puts it
        // just left of the eye.
        scanObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.hideous.testScan"), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                for item in MenuBarAX.statusItems(from: 0) {
                    let owner = NSRunningApplication(processIdentifier: item.pid)?.localizedName ?? "pid \(item.pid)"
                    HideousLog.write("scan: \(owner) x=\(Int(item.frame.minX)) w=\(Int(item.frame.width))")
                }
            }
        }
        clickObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.hideous.testClick"), object: nil, queue: .main
        ) { note in
            let x = CGFloat(Double(note.object as? String ?? "") ?? 0)
            let point = CGPoint(x: x, y: NSStatusBar.system.thickness / 2)
            let original = CGEvent(source: nil)?.location ?? point
            let source = CGEventSource(stateID: .hidSystemState)
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
                usleep(60_000)
            }
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: original, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        testObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("app.hideous.testPlaceDivider"), object: nil, queue: .main
        ) { [weak self] note in
            let arg = note.object as? String ?? "0"
            MainActor.assumeIsolated { self?.testPlaceDivider(after: arg) }
        }
        #endif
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
        menuWatch?.invalidate()
        menuWatch = nil
        shield.hide()
        generation += 1
        openedForSafety = false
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
        fold(retrying: false)
    }

    private func fold(retrying: Bool) {
        guard isEnabled else { return }
        cancelFold()
        let wasFolded = !isUnfolded
        // While open, frames are reliable: note where everything sits right now, in case
        // icons were dragged since the last look.
        if isUnfolded { measureLayout() }
        generation += 1
        openedForSafety = false
        let current = generation
        setUnfolded(false)

        guard let app = NSWorkspace.shared.frontmostApplication,
              let layout, let baseline = MenuBarAX.frontmostMenus()
        else {
            let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the front app"
            if wasFolded {
                // Already folded: whatever is in front has no menus to squeeze, or they
                // can't be read yet. Leave the fold as it is.
                HideousLog.write("couldn't read \(name)'s menus; kept the icons folded")
                ensureHidden(current: current)
            } else {
                HideousLog.write("couldn't read \(name)'s menus; leaving icons unfolded for now")
                unfold(scheduling: true)
            }
            return
        }
        // The app's menus at their natural width: measured ahead of time, or, failing
        // that, the widest menus seen in any app, which is always safe. On a retry the
        // baseline was just read uncrowded, so take whichever of the two ends later.
        let key = app.bundleIdentifier ?? ""
        let natural = naturalMenus[key]?.map(\.frame.maxX).max()
        let widest = naturalMenus.values.compactMap { $0.map(\.frame.maxX).max() }.max()
        let base = baseline.map(\.frame.maxX).max()
        let menusEnd = retrying
            ? ([natural, base].compactMap { $0 }.max() ?? layout.dividerRight)
            : (natural ?? widest ?? base ?? layout.dividerRight)
        apply(layout: layout, menusEnd: menusEnd, baseline: baseline, current: current, retrying: retrying)
    }

    /// Fits the fold to a newly frontmost app without unfolding. Waits for the app's menus
    /// to settle (Electron apps fill theirs in after activating), sizes the line from its
    /// natural menus, then checks them. The menus aren't read as a baseline straight away:
    /// right after a switch they're still laid out against the previous app's fold, and
    /// may be squeezed by it.
    private func refit(retriesLeft: Int = 1) {
        guard isEnabled, !isUnfolded else { return }
        cancelFold()
        generation += 1
        let current = generation
        waitForSettledMenus(current: current, tries: 0, last: nil) { [weak self] menus in
            guard let self, self.generation == current, !self.isUnfolded else { return }
            guard let menus, let app = NSWorkspace.shared.frontmostApplication, let layout = self.layout else {
                let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the front app"
                HideousLog.write("couldn't read \(name)'s menus; kept the icons folded")
                // The line may be sized for an app with wider menus: make sure nothing
                // tucked is showing, then try reading the menus again once (a freshly
                // launched app can take a few seconds to publish them).
                self.ensureHidden(current: current)
                if retriesLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.menuReadRetry) { [weak self] in
                        guard let self, self.generation == current else { return }
                        self.refit(retriesLeft: retriesLeft - 1)
                    }
                }
                return
            }
            let key = app.bundleIdentifier ?? ""
            guard let natural = self.naturalMenus[key] else {
                // Never seen this app's menus uncrowded: read them cleanly first.
                self.cleanRefit(current: current)
                return
            }
            let menusEnd = natural.map(\.frame.maxX).max() ?? menus.map(\.frame.maxX).max() ?? layout.dividerRight
            self.shield.hide()
            self.apply(layout: layout, menusEnd: menusEnd, baseline: natural, current: current, retrying: false,
                       widthsOnly: true)
        }
    }

    /// Reads the front app's menus until two reads in a row agree, or gives up.
    private func waitForSettledMenus(current: Int, tries: Int, last: [MenuBarAX.Menu]?,
                                     then done: @escaping ([MenuBarAX.Menu]?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.menuSettlePoll) { [weak self] in
            guard let self, self.generation == current else { return }
            let now = MenuBarAX.frontmostMenus()
            if let now, let last, Self.sameMenus(now, last, widthsOnly: false) { return done(now) }
            guard tries < DS.Motion.menuSettleTries else { return done(now) }
            self.waitForSettledMenus(current: current, tries: tries + 1, last: now, then: done)
        }
    }

    /// Shortens the line for a moment so the front app's menus lay out uncrowded, reads
    /// them, then folds again with a fresh baseline. The tucked icons may flash briefly.
    private func cleanRefit(current: Int) {
        guard let divider else { return }
        shield.hide()
        menuWatch?.invalidate()
        menuWatch = nil
        divider.length = DS.Size.dividerOpen
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current, !self.isUnfolded else { return }
            if let app = NSWorkspace.shared.frontmostApplication, let key = app.bundleIdentifier,
               let menus = MenuBarAX.frontmostMenus() {
                self.naturalMenus[key] = menus
            }
            self.fold(retrying: true)
        }
    }

    // MARK: - Private

    /// Where the divider and the eye sit while open: their frames are only reliable then.
    private struct Layout {
        var dividerRight: CGFloat
        var eyeRight: CGFloat
        var eyeLength: CGFloat
        /// Any icons left of the line, to tuck away.
        var hasTucked: Bool
        /// Any icons between the line and the eye, which must stay packed against it.
        var hasBetween: Bool
        /// The left edge of the first item that stays visible right of the line. macOS
        /// draws its « just left of it.
        var firstVisibleX: CGFloat
    }

    private var layout: Layout?

    private func measureLayout() {
        guard let dividerFrame = divider?.button?.window?.frame, let eyeFrame = eye.button?.window?.frame,
              isOnMenuBar(dividerFrame), isOnMenuBar(eyeFrame)
        else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let others = MenuBarAX.statusItems(from: dividerFrame.minX - NSStatusBar.system.thickness * 30)
            .filter { $0.pid != ownPID }
        let tucked = others.contains { $0.frame.maxX <= dividerFrame.minX + 1 && $0.frame.minX > menusEndGuess }
        let between = others.contains { $0.frame.minX >= dividerFrame.maxX - 1 && $0.frame.maxX <= eyeFrame.minX + 1 }
        let firstVisible = others.first { $0.frame.minX >= dividerFrame.maxX - 1 }?.frame.minX ?? eyeFrame.minX
        layout = Layout(dividerRight: dividerFrame.maxX, eyeRight: eyeFrame.maxX,
                        eyeLength: eyeFrame.width - DS.Size.itemPadding,
                        hasTucked: tucked, hasBetween: between, firstVisibleX: min(firstVisible, eyeFrame.minX))
    }

    /// Where the frontmost app's menus end, as far as is known.
    private var menusEndGuess: CGFloat {
        let key = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return naturalMenus[key]?.map(\.frame.maxX).max() ?? MenuBarAX.frontmostMenus()?.map(\.frame.maxX).max() ?? 0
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

    /// Makes the line just too long to fit between the app's menus and the icons to its
    /// right. macOS then moves the line and every icon to its left into its overflow, and
    /// draws its « right beside the visible icons, so nothing is left on the app's side
    /// of the bar and the visible icons stay packed against the eye.
    private func apply(layout: Layout, menusEnd: CGFloat, baseline: [MenuBarAX.Menu], current: Int, retrying: Bool,
                       widthsOnly: Bool = false) {
        // Nothing left of the line: the eye just closes.
        guard layout.hasTucked else {
            renderDivider(open: false)
            return
        }
        renderDivider(open: false)
        setRoom(layout.dividerRight - menusEnd + DS.Size.overflowMargin)
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current else { return }
            self.check(baseline: baseline, current: current, retrying: retrying, widthsOnly: widthsOnly)
        }
    }

    /// Takes up this much of the bar, as far as one item can. macOS won't lay out an item
    /// wider than half the screen: it drops that item on its own and lets the tucked icons
    /// back out. The eye never stretches: that would push the visible icons away from it.
    private func setRoom(_ total: CGFloat) {
        foldRoom = min(total, maxRoom)
        divider?.length = foldRoom
    }

    /// The longest the line can be.
    private var maxRoom: CGFloat {
        let screenWidth = eye.button?.window?.screen?.frame.width ?? NSScreen.main?.frame.width ?? 0
        return screenWidth * DS.Size.maxItemFraction
    }

    /// Covers macOS's «, which sits just left of the first visible icon.
    private func showShield() {
        guard let layout else { return }
        shield.show(leftOf: layout.firstVisibleX)
    }

    /// Checks the fold left the app's menus as they were. If they were squeezed, reads them
    /// uncrowded and tries once more; only if that fails too does the eye open to put them
    /// back. An app that's still adding menus isn't being squeezed: the fold is fitted again.
    private func check(baseline: [MenuBarAX.Menu], current: Int, retrying: Bool, widthsOnly: Bool) {
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.localizedName ?? "?"
        guard let now = MenuBarAX.frontmostMenus(), !Self.squeezed(now, from: baseline) else {
            let now = MenuBarAX.frontmostMenus()
            HideousLog.write("menus of \(app) differ after folding: expected \(Self.describe(baseline)), got \(now.map(Self.describe) ?? "nothing")")
            if retrying {
                HideousLog.write("tucking moved the app's menus; unfolded to put them back")
                openForSafety(app: front?.processIdentifier)
            } else {
                cleanRefit(current: current)
            }
            return
        }
        if !Self.sameMenus(now, baseline, widthsOnly: widthsOnly) {
            if let key = front?.bundleIdentifier { naturalMenus[key] = now }
            if settleRefits < DS.Motion.settleRefits {
                settleRefits += 1
                HideousLog.write("\(app) is still adding menus; fitting again")
                refit()
                return
            }
        }
        foldedMenus = now
        foldedApp = front?.processIdentifier
        showShield()
        startMenuWatch()
        ensureHidden(current: current)
    }

    /// Opens the eye because folding squeezed the app's menus. It folds again by itself:
    /// once after the usual pause, and whenever another app comes to the front.
    private func openForSafety(app: pid_t?) {
        let firstTime = app != unsafeApp
        unsafeApp = app
        unfold(scheduling: firstTime)
        openedForSafety = true
        onUnsafeFold?()
    }

    /// Folds from the open state once a newly frontmost app has had a moment to lay out.
    private func foldAfterSettling() {
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle * 2) { [weak self] in
            guard let self, self.generation == current, self.isUnfolded, self.openedForSafety else { return }
            self.fold()
        }
    }

    /// Confirms the tucked icons really went into macOS's overflow. If any still show
    /// between the app's menus and the visible icons (the line was sized for other menus,
    /// or an app added an icon), takes up more room, by what's showing. Those icons sit in
    /// free room, so taking it can't squeeze the menus; they're checked anyway, and the
    /// widths go back if they were. One pass at a time: two would undo each other's widths.
    private func ensureHidden(current: Int) {
        guard ensuring != current else { return }
        ensuring = current
        ensureHidden(current: current, attempts: 0, lastShowing: .max, startRoom: foldRoom)
    }

    private func ensureHidden(current: Int, attempts: Int, lastShowing: Int, startRoom: CGFloat) {
        guard generation == current, isEnabled, !isUnfolded, let layout, layout.hasTucked else {
            if ensuring == current { ensuring = nil }
            return
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        let menus = MenuBarAX.frontmostMenus()
        let menusEnd = menus?.map(\.frame.maxX).max() ?? 0
        let limit = layout.firstVisibleX - DS.Size.overflowControlWidth - 2
        let showing = MenuBarAX.statusItems(from: menusEnd + 1).filter { item in
            guard item.pid != ownPID, item.pid != front?.processIdentifier, item.frame.maxX <= limit else { return false }
            // Not another app's menu title, still on screen while the switch settles.
            if !item.title.isEmpty, let menus = MenuBarAX.menus(of: item.pid),
               menus.contains(where: { $0.title == item.title && abs($0.frame.minX - item.frame.minX) <= 1 }) {
                return false
            }
            return true
        }
        guard let first = showing.first, let last = showing.last else {
            ensuring = nil
            return
        }
        let name = front?.localizedName ?? "the front app"
        // The line is as long as an item can be, and an app with almost no menus still leaves
        // room beside them. macOS draws no « then, so there's nothing to cover.
        guard foldRoom < maxRoom else {
            HideousLog.write("\(showing.count) tucked icons don't fit behind the line beside \(name)'s menus; left them")
            shield.hide()
            ensuring = nil
            return
        }
        guard attempts < DS.Motion.ensureHiddenTries, showing.count < lastShowing else {
            HideousLog.write("\(showing.count) tucked icons still show beside \(name)'s menus; left them")
            setRoom(startRoom)
            showShield()
            ensuring = nil
            return
        }
        let previous = foldRoom
        let extra = last.frame.maxX - first.frame.minX + DS.Size.overflowControlWidth
        HideousLog.write("\(showing.count) tucked icons showed beside \(name)'s menus; took up \(Int(extra)) more")
        shield.hide()
        setRoom(previous + extra)
        DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.layoutSettle) { [weak self] in
            guard let self, self.generation == current, !self.isUnfolded else { return }
            let now = MenuBarAX.frontmostMenus()
            if let menus, now.map({ Self.squeezed($0, from: menus) }) ?? true {
                HideousLog.write("taking up more room moved \(name)'s menus; put it back")
                self.setRoom(previous)
                self.showShield()
                self.ensuring = nil
                return
            }
            if let now { self.foldedMenus = now }
            self.showShield()
            self.ensureHidden(current: current, attempts: attempts + 1, lastShowing: showing.count, startRoom: startRoom)
        }
    }

    /// True if folding cut the menus short: one is missing or narrower. Position isn't
    /// compared, since menus added or renamed by the app itself move the others along.
    private static func squeezed(_ now: [MenuBarAX.Menu], from baseline: [MenuBarAX.Menu]) -> Bool {
        var rest = now[...]
        for menu in baseline {
            guard let i = rest.firstIndex(where: { $0.title == menu.title }) else { return true }
            let match = rest[i]
            if match.frame.width < menu.frame.width - 1 { return true }
            rest = rest[(i + 1)...]
        }
        return false
    }

    private func menusMatch(_ baseline: [MenuBarAX.Menu]) -> Bool {
        guard let now = MenuBarAX.frontmostMenus() else { return false }
        return Self.sameMenus(now, baseline, widthsOnly: false)
    }

    /// Same menus, in the same places (or, with `widthsOnly`, just the same titles and
    /// widths: menus read from an app in the background may sit at other x positions).
    private static func sameMenus(_ a: [MenuBarAX.Menu], _ b: [MenuBarAX.Menu], widthsOnly: Bool) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            widthsOnly ? $0.title == $1.title && abs($0.frame.width - $1.frame.width) <= 1 : $0.matches($1)
        }
    }

    private static func describe(_ menus: [MenuBarAX.Menu]) -> String {
        menus.map { "\($0.title)@\(Int($0.frame.minX))+\(Int($0.frame.width))" }.joined(separator: " ")
    }

    /// The front app's menus as they were when the icons folded.
    private var foldedMenus: [MenuBarAX.Menu]?
    private var foldedApp: pid_t?
    /// Sits over macOS's « while folded, so a click there opens the eye instead.
    private lazy var shield = OverflowShield { [weak self] in self?.unfold() }
    private var menuWatch: Timer?
    private var revealedOnce = false
    /// The room the line takes up while folded.
    private var foldRoom: CGFloat = 0
    /// The generation whose ensureHidden pass is still running, if any.
    private var ensuring: Int?
    /// Refits since the front app changed because it was still adding menus.
    private var settleRefits = 0
    /// True while the eye is open only because folding squeezed an app's menus.
    private var openedForSafety = false
    private var unsafeApp: pid_t?

    /// While folded, keeps an eye on the app's menus. If anything cuts them short, such as
    /// a click on macOS's «, the eye opens so the icons come back in place on the right.
    private func startMenuWatch() {
        revealedOnce = false
        menuWatch?.invalidate()
        menuWatch = Timer.scheduledTimer(withTimeInterval: DS.Motion.menuWatch, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isUnfolded, let folded = self.foldedMenus else { return }
                // The front app changed: fold() refits and sets a new baseline.
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == self.foldedApp else { return }
                // macOS's « shows the overflowed icons over the app's menus; Accessibility
                // still reports the menus as they were, so look for icons there instead.
                let menusEnd = folded.map(\.frame.maxX).max() ?? 0
                let probes = stride(from: menusEnd * 0.3, to: menusEnd, by: max(menusEnd * 0.2, 1)).map { $0 }
                let revealed = MenuBarAX.statusItemCoversMenus(at: probes)
                // Seen twice in a row: a menu bar mid-switch can fool one look.
                defer { self.revealedOnce = revealed }
                if revealed && self.revealedOnce {
                    HideousLog.write("macOS showed the tucked icons over the app's menus while folded; opened the eye")
                    self.unfold()
                } else if !self.menusMatch(folded) {
                    // The app changed its menus (Electron apps do, window to window), or
                    // they got cut short. Fit again rather than opening the eye.
                    HideousLog.write("the app's menus changed while folded; fitting again")
                    self.menuWatch?.invalidate()
                    self.menuWatch = nil
                    self.refit()
                }
            }
        }
    }

    #if DEBUG
    private func testPlaceDivider(after arg: String) {
        unfold(scheduling: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, let dividerFrame = self.divider?.button?.window?.frame,
                  let eyeFrame = self.eye.button?.window?.frame, let screen = NSScreen.screens.first
            else { return }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let icons = MenuBarAX.statusItems(from: self.menusEndGuess + 1)
                .filter { $0.pid != ownPID && $0.frame.maxX <= eyeFrame.minX + 1 }
            let targetX: CGFloat
            if arg == "all" {
                targetX = eyeFrame.minX - 3
            } else if let n = Int(arg), n > 0, n <= icons.count {
                targetX = icons[n - 1].frame.maxX - 3
            } else {
                targetX = (icons.first?.frame.minX ?? dividerFrame.minX) + 3
            }
            // AppKit y is bottom-up; events use top-left.
            let y = screen.frame.maxY - dividerFrame.midY
            let start = CGPoint(x: dividerFrame.midX, y: y)
            let end = CGPoint(x: targetX, y: y)
            let original = CGEvent(source: nil)?.location ?? start
            let source = CGEventSource(stateID: .hidSystemState)
            func post(_ type: CGEventType, _ point: CGPoint, flags: CGEventFlags = .maskCommand) {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            post(.mouseMoved, start, flags: [])
            usleep(80_000)
            post(.leftMouseDown, start)
            usleep(150_000)
            let steps = 30
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps)
                post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: y))
                usleep(15_000)
            }
            usleep(150_000)
            post(.leftMouseUp, end)
            usleep(80_000)
            post(.mouseMoved, original, flags: [])
            HideousLog.write("test: dragged the line from \(Int(start.x)) to \(Int(end.x)) (after \(arg))")
        }
    }
    #endif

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

/// An invisible window over macOS's « while the icons are folded. Clicking the « would
/// show the tucked icons over the app's menus; a click here opens the eye instead, so
/// they come back in place on the right.
@MainActor
private final class OverflowShield {
    private let onClick: () -> Void
    private var window: NSPanel?

    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
    }

    /// Covers the « that macOS draws just left of `x` (screen coordinates).
    func show(leftOf x: CGFloat) {
        guard let screen = NSScreen.screens.first else { return }
        let height = NSStatusBar.system.thickness
        let frame = NSRect(x: x - DS.Size.overflowControlWidth, y: screen.frame.maxY - height,
                           width: DS.Size.overflowControlWidth, height: height)
        let panel = window ?? makePanel()
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        window = panel
    }

    func hide() {
        window?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.hasShadow = false
        // Nearly transparent, but not fully, so it still receives clicks.
        panel.backgroundColor = NSColor.black.withAlphaComponent(DS.Size.shieldAlpha)
        panel.isReleasedWhenClosed = false
        let view = ClickView(frame: .zero)
        view.onClick = { [weak self] in self?.onClick() }
        panel.contentView = view
        return panel
    }
}

private final class ClickView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
