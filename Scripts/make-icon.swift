// Renders the Voice Drop app icon ("Icon A" on dark glass) as a 1024 px PNG.
// Usage: swift Scripts/make-icon.swift <out.png>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let S: CGFloat = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext
// Work in a y-down box so the geometry matches DropIcon.swift.
cg.translateBy(x: 0, y: S)
cg.scaleBy(x: 1, y: -1)

// macOS icon grid: 824 pt rounded square centered in 1024, continuous corners.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

// Drop shadow under the tile.
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowOffset = NSSize(width: 0, height: -10) // y-down flip: negative = downwards on screen
shadow.shadowBlurRadius = 28
shadow.set()
rgb(0x17171C).setFill()
tilePath.fill()
NSGraphicsContext.restoreGraphicsState()

// Dark glass body.
NSGraphicsContext.saveGraphicsState()
tilePath.addClip()
NSGradient(colors: [rgb(0x2C2C38), rgb(0x16161C)])!.draw(in: tile, angle: 90) // y-down: top lighter
// Soft accent glow behind the drop.
NSGradient(colors: [rgb(0x7B82FF, 0.38), rgb(0x7B82FF, 0)])!
    .draw(fromCenter: NSPoint(x: 512, y: 560), radius: 0, toCenter: NSPoint(x: 512, y: 560), radius: 430, options: [])
// Glass sheen on the upper half.
// In this y-down context angle 90 runs from the top of the tile to the bottom.
NSGradient(colorsAndLocations: (NSColor.white.withAlphaComponent(0.11), 0), (NSColor.white.withAlphaComponent(0.03), 0.42),
           (NSColor.white.withAlphaComponent(0), 0.6))!.draw(in: tile, angle: 90)
NSGraphicsContext.restoreGraphicsState()

// Hairline rim.
NSColor.white.withAlphaComponent(0.14).setStroke()
let rim = NSBezierPath(roundedRect: tile.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183)
rim.lineWidth = 4
rim.stroke()

// The drop from DropIcon (18-unit box), scaled to the tile.
let k: CGFloat = 36          // 18 units -> 648 px
let ox: CGFloat = 512 - 9 * k
let oy: CGFloat = 512 - 9.2 * k
func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: ox + x * k, y: oy + y * k) }
let drop = NSBezierPath()
drop.move(to: P(9, 1.6))
drop.curve(to: P(3.4, 11.2), controlPoint1: P(9, 1.6), controlPoint2: P(3.4, 7.3))
drop.appendArc(withCenter: P(9, 11.2), radius: 5.6 * k, startAngle: 180, endAngle: 0, clockwise: true)
drop.curve(to: P(9, 1.6), controlPoint1: P(14.6, 7.3), controlPoint2: P(9, 1.6))
drop.close()

NSGraphicsContext.saveGraphicsState()
let dropShadow = NSShadow()
dropShadow.shadowColor = rgb(0x3A3FB0, 0.55)
dropShadow.shadowOffset = NSSize(width: 0, height: -14)
dropShadow.shadowBlurRadius = 40
dropShadow.set()
rgb(0x7B82FF).setFill()
drop.fill()
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.saveGraphicsState()
drop.addClip()
NSGradient(colors: [rgb(0xA9AEFF), rgb(0x7B82FF), rgb(0x5A60E6)])!.draw(in: drop.bounds, angle: 90)
NSGraphicsContext.restoreGraphicsState()
NSColor.white.withAlphaComponent(0.28).setStroke()
drop.lineWidth = 3
drop.stroke()

// Three capsule bars, a little livelier than the idle menu bar icon.
let bars: [(x: CGFloat, h: CGFloat)] = [(6.35, 3.4), (8.35, 6.2), (10.35, 4.4)]
NSColor.white.setFill()
for b in bars {
    let w: CGFloat = 1.3
    let r = NSRect(x: ox + b.x * k, y: oy + (11 - b.h / 2) * k, width: w * k, height: b.h * k)
    NSBezierPath(roundedRect: r, xRadius: w * k / 2, yRadius: w * k / 2).fill()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
