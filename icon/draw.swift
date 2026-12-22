// Draws the app icon: a ghost in front of two loose windows. Run icon/make.sh after changing it.
import AppKit

let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let g = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func shadow(_ blur: CGFloat) { g.setShadow(offset: CGSize(width: 0, height: -10), blur: blur, color: NSColor.black.withAlphaComponent(0.45).cgColor) }

/// A plain window: a colored sheet with a darker title bar.
func window(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: UInt32, _ bar: UInt32) {
    let p = box(x, y, w, h, 44)
    g.saveGState(); shadow(30); color(fill).setFill(); p.fill(); g.restoreGState()
    g.saveGState(); p.addClip(); color(bar).setFill(); NSRect(x: x, y: y + h - 84, width: w, height: 84).fill(); g.restoreGState()
}

let tile = box(100, 100, 824, 824, 186)
NSGradient(starting: color(0x2f3a4a), ending: color(0x161b23))!.draw(in: tile, angle: -90)
window(188, 430, 400, 370, 0x5fb0ff, 0x2f7fd0)
window(452, 330, 390, 370, 0xffb45c, 0xd9822b)

// The ghost: round on top, three bumps at the hem.
let l: CGFloat = 300, r: CGFloat = 724, hem: CGFloat = 250, mid = (l + r) / 2, rad = (r - l) / 2, wave = (r - l) / 5
let ghost = NSBezierPath()
ghost.move(to: NSPoint(x: l, y: hem))
ghost.line(to: NSPoint(x: l, y: 510))
ghost.appendArc(withCenter: NSPoint(x: mid, y: 510), radius: rad, startAngle: 180, endAngle: 0, clockwise: true)
ghost.line(to: NSPoint(x: r, y: hem))
for i in 0..<5 {
    ghost.appendArc(withCenter: NSPoint(x: r - wave * (CGFloat(i) + 0.5), y: hem), radius: wave / 2, startAngle: 0, endAngle: 180, clockwise: i % 2 == 0)
}
ghost.close()
g.saveGState(); shadow(44); color(0xf6f8fb).setFill(); ghost.fill(); g.restoreGState()
color(0x1b212b).setFill()
for x in [mid - 86, mid + 86] { NSBezierPath(ovalIn: NSRect(x: x - 40, y: 462, width: 80, height: 124)).fill() }

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
