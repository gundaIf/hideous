import AppKit
import Carbon
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var mode: CleanMode!
    private var hotKey: HotKey?
    private var tucker: MenuBarTucker!
    private var cancellables = Set<AnyCancellable>()

    private var openness: CGFloat = 0
    private var blinkTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        HideousLog.write("Hideous \(version) started")
        mode = CleanMode(prefs: .shared)

        // 0.2.x had a divider and a spacer item; forget where they were.
        for name in ["HideousDivider", "HideousSpacer"] {
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
            UserDefaults.standard.removeObject(forKey: "NSStatusItem Visible \(name)")
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = MenuBarTucker.eyeName
        if let button = statusItem.button {
            button.image = EyeIcon.image(openness: 0, live: false)
            button.setAccessibilityLabel("Hideous")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let host = NSHostingController(
            rootView: PopoverView()
                .environmentObject(mode)
                .environmentObject(Preferences.shared)
                .environmentObject(AccessibilityStatus.shared)
        )
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true

        // Icons dragged to the eye's left are tucked away inside it. Needs Accessibility.
        tucker = MenuBarTucker(eye: statusItem, prefs: .shared)
        tucker.setGlyph(EyeIcon.image(openness: 0, live: false))
        tucker.onUnfoldChange = { [weak self] _ in self?.updateEye() }
        tucker.setEnabled(Preferences.shared.tuckIcons)
        // Tucking needs Accessibility: let macOS ask for it, once per launch.
        if Preferences.shared.tuckIcons { MenuBarAX.promptIfNeeded() }

        Preferences.shared.$tuckIcons
            .combineLatest(AccessibilityStatus.shared.$isTrusted)
            .dropFirst()
            .sink { [weak self] on, _ in
                MainActor.assumeIsolated { self?.tucker.setEnabled(on) }
            }
            .store(in: &cancellables)

        mode.$isActive
            .removeDuplicates()
            .sink { [weak self] isActive in
                MainActor.assumeIsolated {
                    self?.tucker.setLocked(isActive)
                    self?.updateEye()
                }
            }
            .store(in: &cancellables)

        // Control-Option-Command-H toggles Clean Mode from anywhere.
        hotKey = HotKey(
            keyCode: UInt32(kVK_ANSI_H),
            modifiers: UInt32(cmdKey | optionKey | controlKey)
        ) { [weak self] in
            self?.mode.toggle()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        mode.deactivate()
        HideousLog.write("Hideous quit")
    }

    /// Click folds or unfolds the tucked icons. Option-click or right-click opens the
    /// popover (a plain click does too when tucking is off).
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsPopover = event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true
        // While folded the eye's item is wide; only clicks on the glyph count.
        if let event, !tucker.isOnGlyph(sender.convert(event.locationInWindow, from: nil)) { return }
        if !wantsPopover, tucker.isEnabled, !mode.isActive {
            if popover.isShown { popover.performClose(sender) }
            tucker.toggle()
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            mode.refreshPermission()
            let glyphRect = NSRect(x: sender.bounds.maxX - DS.Size.eyeHitWidth, y: sender.bounds.minY,
                                   width: DS.Size.eyeHitWidth, height: sender.bounds.height)
            popover.show(relativeTo: glyphRect, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate()
        }
    }

    /// Closed while folded, half open while the tucked icons show, open and coral in Clean Mode.
    private func updateEye() {
        let live = mode.isActive
        let target = live ? DS.EyeOpenness.live
            : (tucker?.isEnabled == true && tucker?.isUnfolded == true ? DS.EyeOpenness.unfolded : DS.EyeOpenness.folded)
        blink(to: target, live: live)
    }

    /// Animates the menu bar eye to a new openness.
    private func blink(to target: CGFloat, live: Bool) {
        let start = openness
        let began = CACurrentMediaTime()
        let duration = DS.Motion.eyeBlink

        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let p = min(1, (CACurrentMediaTime() - began) / duration)
                let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
                self.openness = start + (target - start) * CGFloat(eased)
                self.tucker.setGlyph(EyeIcon.image(openness: self.openness, live: live))
                if p >= 1 { timer.invalidate() }
            }
        }
    }
}
