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
    private var cancellables = Set<AnyCancellable>()

    private var openness: CGFloat = 0
    private var blinkTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        mode = CleanMode(prefs: .shared)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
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
        )
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true

        mode.$isActive
            .removeDuplicates()
            .sink { [weak self] isActive in
                MainActor.assumeIsolated { self?.blink(open: isActive) }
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
    }

    /// Click opens the popover. Option-click or right-click toggles Clean Mode directly.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true {
            mode.toggle()
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            mode.refreshPermission()
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate()
        }
    }

    /// Animates the menu bar eye open (live) or closed (private).
    private func blink(open: Bool) {
        let start = openness
        let target: CGFloat = open ? 1 : 0
        let began = CACurrentMediaTime()
        let duration = DS.Motion.eyeBlink

        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let p = min(1, (CACurrentMediaTime() - began) / duration)
                let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
                self.openness = start + (target - start) * CGFloat(eased)
                self.statusItem.button?.image = EyeIcon.image(openness: self.openness, live: open)
                if p >= 1 { timer.invalidate() }
            }
        }
    }
}
