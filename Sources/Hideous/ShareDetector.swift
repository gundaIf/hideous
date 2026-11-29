import AppKit
import CoreGraphics

/// Notices when your screen is probably visible to others.
///
/// macOS has no single public "screen is being shared" signal, so this checks a
/// few reliable hints every two seconds:
/// - a display is mirrored
/// - a call app shows its sharing toolbar (Zoom, Teams)
/// - a browser shows its "is sharing your screen" bar (Chrome, Edge, Brave, Arc)
/// - the macOS screenshot and recording controls are open
///
/// Window titles are only visible with Screen Recording permission.
@MainActor
final class ShareDetector {
    var onChange: (@MainActor (String?) -> Void)?
    private(set) var current: String?
    private var timer: Timer?

    var isRunning: Bool { timer != nil }

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static func requestPermission() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if current != nil {
            current = nil
            onChange?(nil)
        }
    }

    private func poll() {
        let source = Self.detect()
        if source != current {
            current = source
            onChange?(source)
        }
    }

    static func detect() -> String? {
        if isMirroring() { return "Display mirroring" }

        let options: CGWindowListOption = [.optionOnScreenOnly]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }

        for info in list {
            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            let title = (info[kCGWindowName as String] as? String ?? "").lowercased()

            if owner == "zoom.us", title.contains("share") { return "Zoom" }
            if owner.hasPrefix("Microsoft Teams"), title.contains("sharing") { return "Teams" }
            if title.contains("is sharing your screen") || title.contains("is sharing a window") {
                return owner.isEmpty ? "Your browser" : owner
            }
            if owner == "screencaptureui" { return "Screen recording" }
        }
        return nil
    }

    private static func isMirroring() -> Bool {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 1 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return false }
        return displays.contains { CGDisplayIsInMirrorSet($0) != 0 }
    }
}
