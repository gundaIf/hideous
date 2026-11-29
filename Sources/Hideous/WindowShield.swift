import AppKit
import SwiftUI

/// Keeps private apps off screen while Clean Mode is on, either by covering
/// their windows with frosted glass or by hiding the apps.
///
/// Covering works by placing one of our own borderless windows directly above
/// each private window and following it as it moves. Screen shares capture
/// what's on screen, so they capture the glass, not the window under it.
@MainActor
final class WindowShield {
    private var bundleIDs: Set<String> = []
    private var style: ShieldStyle = .blur
    private var overlays: [CGWindowID: NSWindow] = [:]
    private var timer: Timer?
    private(set) var hiddenByUs: Set<String> = []

    var isRunning: Bool { timer != nil }

    func start(bundleIDs: [String], style: ShieldStyle) {
        let newIDs = Set(bundleIDs)
        if style != self.style || newIDs != self.bundleIDs {
            removeOverlays()
            unhideApps(except: style == .hide ? newIDs : [])
        }
        self.bundleIDs = newIDs
        self.style = style

        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        removeOverlays()
        unhideApps(except: [])
    }

    private func tick() {
        let apps = NSWorkspace.shared.runningApplications.filter {
            guard let id = $0.bundleIdentifier else { return false }
            return bundleIDs.contains(id)
        }

        switch style {
        case .hide:
            for app in apps where !app.isHidden {
                if app.hide(), let id = app.bundleIdentifier { hiddenByUs.insert(id) }
            }
        case .blur:
            cover(apps)
        }
    }

    private func cover(_ apps: [NSRunningApplication]) {
        var names: [pid_t: String] = [:]
        for app in apps { names[app.processIdentifier] = app.localizedName ?? "App" }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0

        var seen = Set<CGWindowID>()
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let name = names[pid],
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 40, bounds.height >= 40
            else { continue }

            // Window server coordinates start top left of the main screen; AppKit's start bottom left.
            let frame = NSRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            let overlay = overlays[number] ?? makeOverlay(appName: name)
            if overlay.frame != frame { overlay.setFrame(frame, display: true) }
            overlay.order(.above, relativeTo: Int(number))
            if overlays[number] == nil {
                overlays[number] = overlay
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = DS.Motion.fade
                    overlay.animator().alphaValue = 1
                }
            }
            seen.insert(number)
        }

        for (number, overlay) in overlays where !seen.contains(number) {
            overlay.orderOut(nil)
            overlays[number] = nil
        }
    }

    private func makeOverlay(appName: String) -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.collectionBehavior = [.ignoresCycle, .fullScreenAuxiliary]
        window.alphaValue = 0

        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = DS.Radius.shield
        glass.layer?.masksToBounds = true

        let label = NSHostingView(rootView: ShieldLabel(appName: appName))
        label.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            label.topAnchor.constraint(equalTo: glass.topAnchor),
            label.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
        ])
        window.contentView = glass
        return window
    }

    private func removeOverlays() {
        for overlay in overlays.values { overlay.orderOut(nil) }
        overlays = [:]
    }

    private func unhideApps(except keep: Set<String>) {
        let toUnhide = hiddenByUs.subtracting(keep)
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, toUnhide.contains(id) { app.unhide() }
        }
        hiddenByUs = hiddenByUs.intersection(keep)
    }

    /// Used by the crash safety net to put apps back after an unexpected quit.
    static func unhide(bundleIDs: [String]) {
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, bundleIDs.contains(id) { app.unhide() }
        }
    }
}

private struct ShieldLabel: View {
    let appName: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
            VStack(spacing: DS.Space.s) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 24, weight: .medium))
                Text("\(appName) is hidden")
                    .font(DS.Font.label)
            }
            .foregroundStyle(.white.opacity(0.85))
        }
    }
}
