import AppKit
import SwiftUI

/// The Hideous eye, drawn in a 20 x 18 box with y pointing up.
/// `t` is openness: 0 is a closed eye with lashes, 1 is wide open with a pupil.
enum EyeGeometry {
    static let size = CGSize(width: 20, height: 18)

    private static let left = CGPoint(x: 2.5, y: 9)
    private static let right = CGPoint(x: 17.5, y: 9)

    static func lids(_ t: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: left)
        path.addQuadCurve(to: right, control: CGPoint(x: 10, y: 5 + 11 * t))
        path.move(to: left)
        path.addQuadCurve(to: right, control: CGPoint(x: 10, y: 5 - 3 * t))
        return path
    }

    static func lashes(_ t: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let k = max(0, 1 - 2 * t)
        guard k > 0 else { return path }
        let lashes: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 6.25, y: 7.5), CGPoint(x: -1.1, y: -2.0)),
            (CGPoint(x: 10, y: 7), CGPoint(x: 0, y: -2.3)),
            (CGPoint(x: 13.75, y: 7.5), CGPoint(x: 1.1, y: -2.0)),
        ]
        for (start, delta) in lashes {
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x + delta.x * k, y: start.y + delta.y * k))
        }
        return path
    }

    static func pupil(_ t: CGFloat) -> CGPath {
        let r = 2.6 * t
        return CGPath(ellipseIn: CGRect(x: 10 - r, y: 9 - r, width: 2 * r, height: 2 * r), transform: nil)
    }
}

/// Menu bar rendering of the eye.
enum EyeIcon {
    static func image(openness t: CGFloat, live: Bool) -> NSImage {
        let image = NSImage(size: EyeGeometry.size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let color = live ? Palette.live : NSColor.black
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.addPath(EyeGeometry.lids(t))
            ctx.addPath(EyeGeometry.lashes(t))
            ctx.strokePath()

            ctx.addPath(EyeGeometry.pupil(t))
            ctx.fillPath()
            return true
        }
        image.isTemplate = !live
        return image
    }
}

/// SwiftUI version of the eye, animatable through `openness`.
struct EyeShape: Shape {
    var openness: CGFloat

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let transform = Self.transform(for: rect)
        path.addPath(Path(EyeGeometry.lids(openness)), transform: transform)
        path.addPath(Path(EyeGeometry.lashes(openness)), transform: transform)
        return path
    }

    static func transform(for rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: rect.minX, y: rect.maxY)
            .scaledBy(x: rect.width / EyeGeometry.size.width, y: -rect.height / EyeGeometry.size.height)
    }
}

struct PupilShape: Shape {
    var openness: CGFloat

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addPath(Path(EyeGeometry.pupil(openness)), transform: EyeShape.transform(for: rect))
        return path
    }
}

struct EyeView: View {
    var isOpen: Bool
    var size: CGFloat = 40

    var body: some View {
        let color: Color = isOpen ? Palette.liveColor : .primary
        let scale = size / EyeGeometry.size.width
        ZStack {
            EyeShape(openness: isOpen ? 1 : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round, lineJoin: .round))
            PupilShape(openness: isOpen ? 1 : 0)
                .fill(color)
        }
        .frame(width: size, height: size * EyeGeometry.size.height / EyeGeometry.size.width)
        .shadow(color: isOpen ? Palette.liveColor.opacity(DS.Glow.opacity) : .clear, radius: isOpen ? DS.Glow.radius : 0)
        .animation(DS.Motion.eye, value: isOpen)
    }
}
