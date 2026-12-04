// Unwindow's icon: Esc, the key that clears the screen, drawn as macOS's own Escape sign ⎋ (U+238B): a ring open in its
// upper left quarter, and an arrow leaving through the gap. Every window leaves the screen the same way.
// Proportions measured from the ⎋ of San Francisco (.SFNS-Regular, CoreText outline at 1000 units, 2026-12-03): ring
// centre radius 356, gap from 90° to 180° (round ends), arrow shaft from the centre along 135°, its corner 480 from the
// centre (1.348 r), arms 178 long (0.5 r) along the axes. Drawn on the family's grid: the old 824 px plate (100..924)
// scaled to the canvas, line 64 with round caps, ring radius 256 as HoldQ's ring; the arms come out at 128, two lines.
// The mark's ink box is centred on the plate. Ink #1C1C1E on light (STT's), white on dark.
// An Icon Composer icon (macOS 26+ switches it with the theme): this draws only the picture, light.png and dark.png,
// 1024 px, transparent; the plate is the system's own fill (./build writes icon.json and runs actool).
// Usage: icon <dir> writes <dir>/light.png and <dir>/dark.png.

import AppKit

func draw(_ light: Bool) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: 1024 / 824, y: 1024 / 824); c.translateBy(x: -100, y: -100)
    let ink = light ? CGColor(srgbRed: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255, alpha: 1) : CGColor(gray: 1, alpha: 1)
    let w: CGFloat = 64, r: CGFloat = 256
    let k = r / 356                       // SF units to ours
    let tipD = 480 * k, arm = 178 * k     // the arrow's corner from the centre, its arms
    let d = tipD / 2.squareRoot()         // the corner's offset on each axis
    // Ink box: right and bottom = the ring's outer edge; left and top = the corner plus half a line.
    let width = (r + w / 2) + (d + w / 2)
    let center = CGPoint(x: 512 - width / 2 + d + w / 2, y: 512 + width / 2 - d - w / 2)
    c.setStrokeColor(ink); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round)
    // The ring from twelve o'clock clockwise round to nine o'clock: the upper left quarter stays open.
    c.addArc(center: center, radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true); c.strokePath()
    let tip = CGPoint(x: center.x - d, y: center.y + d)
    c.move(to: center); c.addLine(to: tip); c.strokePath()
    c.move(to: CGPoint(x: tip.x + arm, y: tip.y)); c.addLine(to: tip); c.addLine(to: CGPoint(x: tip.x, y: tip.y - arm)); c.strokePath()
    return rep
}

let out = CommandLine.arguments[1]
for (name, light) in [("light", true), ("dark", false)] {
    try! draw(light).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
