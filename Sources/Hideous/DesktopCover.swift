import AppKit
import SwiftUI

/// Covers the desktop icons on every screen with a window that sits just above
/// them, showing either the current wallpaper or a calm gradient. App windows
/// stay above it, so only the icons (and desktop widgets) disappear.
@MainActor
final class DesktopCover {
    private var windows: [NSWindow] = []
    private var style: DesktopStyle?
    private var screenObserver: NSObjectProtocol?

    var isShown: Bool { style != nil }

    func show(style: DesktopStyle) {
        if self.style == style { return }
        removeWindows()
        self.style = style

        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.contentView = Self.content(for: screen, style: style)
            window.setFrame(screen.frame, display: true)
            window.alphaValue = 0
            window.orderFront(nil)
            windows.append(window)
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DS.Motion.fade
            for window in windows { window.animator().alphaValue = 1 }
        }

        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let style = self.style else { return }
                    self.style = nil
                    self.show(style: style)
                }
            }
        }
    }

    func hide() {
        guard isShown else { return }
        style = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil

        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = DS.Motion.fade
            for window in closing { window.animator().alphaValue = 0 }
        }, completionHandler: {
            MainActor.assumeIsolated {
                for window in closing { window.orderOut(nil) }
            }
        })
    }

    private func removeWindows() {
        for window in windows { window.orderOut(nil) }
        windows = []
    }

    private static func content(for screen: NSScreen, style: DesktopStyle) -> NSView {
        if style == .wallpaper,
           let url = NSWorkspace.shared.desktopImageURL(for: screen),
           let image = NSImage(contentsOf: url) {
            return FillImageView(image: image)
        }
        return NSHostingView(rootView: CalmBackdrop())
    }
}

/// Shows an image scaled to fill, like the desktop does.
private final class FillImageView: NSView {
    init(image: NSImage) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }
}

/// A quiet backdrop for screen shares: deep, low contrast, nothing to read.
struct CalmBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.11, blue: 0.14), Color(red: 0.17, green: 0.16, blue: 0.21)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.white.opacity(0.06), .clear],
                center: .init(x: 0.3, y: 0.25), startRadius: 0, endRadius: 900
            )
        }
        .ignoresSafeArea()
    }
}
