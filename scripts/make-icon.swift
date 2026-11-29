// Draws Hideous's app icon and packs it as Resources/AppIcon.icns.
// Run from the repo root: swift scripts/make-icon.swift
//
// The icon is the menu bar eye, closed, in warm white on a deep graphite squircle,
// drawn on Apple's macOS icon grid (an 824 pt rounded square in a 1024 pt canvas).
// The eye's shape matches EyeGeometry in Sources/Hideous/EyeIcon.swift.
import AppKit

let canvas: CGFloat = 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let corner: CGFloat = 185

let top = NSColor(srgbRed: 0.20, green: 0.20, blue: 0.23, alpha: 1)
let bottom = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)
let ink = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1)

/// The closed eye in its 20 x 18 box, y up, as in EyeGeometry (openness 0).
func closedEye() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 2.5, y: 9))
    path.addQuadCurve(to: CGPoint(x: 17.5, y: 9), control: CGPoint(x: 10, y: 5))
    let lashes: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 6.25, y: 7.5), CGPoint(x: -1.1, y: -2.0)),
        (CGPoint(x: 10, y: 7), CGPoint(x: 0, y: -2.3)),
        (CGPoint(x: 13.75, y: 7.5), CGPoint(x: 1.1, y: -2.0)),
    ]
    for (start, delta) in lashes {
        path.move(to: start)
        path.addLine(to: CGPoint(x: start.x + delta.x, y: start.y + delta.y))
    }
    return path
}

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)

    // Soft drop shadow under the tile, like system icons.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    let shape = CGPath(roundedRect: tile, cornerWidth: corner, cornerHeight: corner, transform: nil)
    ctx.addPath(shape)
    ctx.setFillColor(bottom.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Graphite gradient, lighter at the top.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    // A faint sheen along the top edge.
    let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.maxY - 220), options: [])
    ctx.restoreGState()

    // Hairline edge so the tile holds its shape on dark backgrounds.
    ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 1, dy: 1), cornerWidth: corner - 1, cornerHeight: corner - 1, transform: nil))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    ctx.setLineWidth(2)
    ctx.strokePath()

    // The closed eye: 60% of the tile wide, a little above centre, same stroke ratio
    // as the menu bar glyph (1.5 in 20), slightly heavier so it reads at small sizes.
    let eyeWidth = tile.width * 0.60
    let scale = eyeWidth / 20
    let eyeBox = CGSize(width: 20 * scale, height: 18 * scale)
    let origin = CGPoint(x: tile.midX - eyeBox.width / 2, y: tile.midY - eyeBox.height / 2 + tile.height * 0.04)
    var transform = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: scale, y: scale)
    let eye = closedEye().copy(using: &transform)!
    ctx.addPath(eye)
    ctx.setStrokeColor(ink.cgColor)
    ctx.setLineWidth(1.7 * scale)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: root.appendingPathComponent("docs/icon.png"))

let out = root.appendingPathComponent("Resources/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try! task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote \(out.path)" : "iconutil failed")
