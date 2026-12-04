import AppKit
import ApplicationServices

/// Reads the menu bar through Accessibility: where the frontmost app's menus are, so
/// tucking can size the eye exactly and check afterwards that no menu was squeezed.
enum MenuBarAX {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Asks macOS to show its own "would like to control this computer" alert, which
    /// also adds Hideous to the Accessibility list. Shows nothing once it's allowed.
    static func promptIfNeeded() {
        guard !isTrusted else { return }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    /// Asks macOS to list Hideous under Accessibility, then opens that settings pane.
    static func requestTrust() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Any running app's menus. Apps in the background report them at natural width.
    static func menus(of pid: pid_t) -> [Menu]? {
        guard isTrusted else { return nil }
        let element = AXUIElementCreateApplication(pid)
        guard let menuBar: AXUIElement = attribute(element, kAXMenuBarAttribute),
              let children: [AXUIElement] = attribute(menuBar, kAXChildrenAttribute)
        else { return nil }
        return children.compactMap { child -> Menu? in
            guard let frame = frame(of: child) else { return nil }
            let title: String = attribute(child, kAXTitleAttribute) ?? ""
            return Menu(title: title, frame: frame)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// The frontmost app's menu titles and their frames, left to right, in AppKit screen
    /// coordinates (origin bottom left). Nil without permission or if it can't be read.
    static func frontmostMenus() -> [Menu]? {
        guard isTrusted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let menuBar: AXUIElement = attribute(element, kAXMenuBarAttribute),
              let children: [AXUIElement] = attribute(menuBar, kAXChildrenAttribute)
        else { return nil }
        let menus = children.compactMap { child -> Menu? in
            guard let frame = frame(of: child) else { return nil }
            let title: String = attribute(child, kAXTitleAttribute) ?? ""
            return Menu(title: title, frame: frame)
        }
        return menus.isEmpty ? nil : menus.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Every status item in the menu bar right of `start`, left to right, found by
    /// hit-testing along the bar. (On macOS 27 the menu bar draws every app's items, so
    /// apps don't list them; hit-testing finds them all.)
    static func statusItems(from start: CGFloat) -> [StatusItem] {
        guard isTrusted, let screen = NSScreen.screens.first else { return [] }
        let systemWide = AXUIElementCreateSystemWide()
        let y = Float(NSStatusBar.system.thickness / 2)
        var items: [StatusItem] = []
        var x = start
        while x < screen.frame.maxX {
            var element: AXUIElement?
            if AXUIElementCopyElementAtPosition(systemWide, Float(x), y, &element) == .success, let element,
               let item = statusItem(element) {
                if items.last.map({ abs($0.frame.minX - item.frame.minX) > 1 }) ?? true { items.append(item) }
                x = max(x + DS.Size.scanStep, item.frame.maxX + 1)
            } else {
                x += DS.Size.scanStep
            }
        }
        return items
    }

    /// True if some app's status item is drawn at `x` in the menu bar, where the front
    /// app's menus should be: macOS shows overflowed icons there when its « is opened.
    static func statusItemCoversMenus(at points: [CGFloat]) -> Bool {
        guard isTrusted, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        let y = Float(NSStatusBar.system.thickness / 2)
        for x in points {
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(systemWide, Float(x), y, &element) == .success, let element,
                  let item = statusItem(element)
            else { continue }
            if item.pid != front {
                // Another app's own menu, still drawn while the switch to the front app
                // settles, isn't a tucked icon.
                let hitTitle: String = attribute(element, kAXTitleAttribute) ?? ""
                if !hitTitle.isEmpty, let ownerMenus = menus(of: item.pid),
                   ownerMenus.contains(where: { $0.title == hitTitle && abs($0.frame.minX - item.frame.minX) <= 1 }) {
                    continue
                }
                let owner = NSRunningApplication(processIdentifier: item.pid)
                let subrole: String = attribute(element, kAXSubroleAttribute) ?? "-"
                let title: String = attribute(element, kAXTitleAttribute) ?? ""
                let frontName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                HideousLog.write("probe x=\(Int(x)) hit \(owner?.localizedName ?? "pid \(item.pid)") [\(owner?.bundleIdentifier ?? "-")] subrole=\(subrole) title=\(title) frame=\(Int(item.frame.minX))+\(Int(item.frame.width)); front=\(frontName)")
                return true
            }
        }
        return false
    }

    /// The menu bar item an element belongs to, if it's a status item.
    private static func statusItem(_ element: AXUIElement) -> StatusItem? {
        var current: AXUIElement? = element
        for _ in 0..<3 {
            guard let el = current else { return nil }
            let role: String = attribute(el, kAXRoleAttribute) ?? ""
            if role == kAXMenuBarItemRole as String, let frame = frame(of: el) {
                var pid: pid_t = 0
                AXUIElementGetPid(el, &pid)
                return StatusItem(pid: pid, frame: frame, title: attribute(el, kAXTitleAttribute) ?? "")
            }
            if role == kAXMenuBarRole as String { return nil }
            current = attribute(el, kAXParentAttribute)
        }
        return nil
    }

    struct StatusItem {
        let pid: pid_t
        let frame: CGRect
        var title = ""
    }

    struct Menu: Equatable {
        let title: String
        let frame: CGRect

        /// Same title, same place, same width, give or take a point.
        func matches(_ other: Menu) -> Bool {
            title == other.title
                && abs(frame.minX - other.frame.minX) <= 1
                && abs(frame.width - other.frame.width) <= 1
        }
    }

    // MARK: - Private

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let positionValue: AXValue = attribute(element, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(element, kAXSizeAttribute)
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size),
              size.width > 0
        else { return nil }
        // Accessibility uses a top-left origin on the main screen; x is the same.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: position.x, y: mainHeight - position.y - size.height, width: size.width, height: size.height)
    }
}

/// Whether Hideous has Accessibility permission, kept current for the popover.
/// macOS sends no notification when the permission changes, so it's checked every
/// couple of seconds until it's granted.
@MainActor
final class AccessibilityStatus: ObservableObject {
    static let shared = AccessibilityStatus()

    @Published private(set) var isTrusted = MenuBarAX.isTrusted
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: DS.Motion.permissionPoll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let trusted = MenuBarAX.isTrusted
                if trusted != self.isTrusted { self.isTrusted = trusted }
            }
        }
    }
}

/// Writes notable events, like a fold undone for safety, to ~/Library/Logs/Hideous.log.
enum HideousLog {
    static func write(_ message: String) {
        NSLog("Hideous: %@", message)
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Hideous.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
