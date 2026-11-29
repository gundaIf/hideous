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
        return NSHostingView(rootView: CalmBackdrop(tint: wallpaperAverage(for: screen)))
    }

    /// The wallpaper's average color, found by drawing it into a single pixel.
    /// Nil if the wallpaper can't be read (dynamic or missing images, for example).
    private static func wallpaperAverage(for screen: NSScreen) -> NSColor? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let image = NSImage(contentsOf: url),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: 1, height: 1), from: .zero, operation: .copy, fraction: 1)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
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
/// Tinted from the wallpaper's average color so it still feels like your desktop.
struct CalmBackdrop: View {
    /// Average wallpaper color. Nil falls back to the fixed calm gradient.
    var tint: NSColor? = nil

    private var colors: [Color] {
        guard let tint else { return [DS.Calm.fallbackTop, DS.Calm.fallbackBottom] }
        return [Self.darken(tint, to: DS.Calm.topBrightness), Self.darken(tint, to: DS.Calm.bottomBrightness)]
    }

    private static func darken(_ color: NSColor, to brightness: CGFloat) -> Color {
        Color(nsColor: color.blended(withFraction: 1 - brightness, of: .black) ?? color)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [DS.Calm.highlight, .clear],
                center: DS.Calm.highlightCenter, startRadius: 0, endRadius: DS.Calm.highlightRadius
            )
        }
        .ignoresSafeArea()
    }
}
