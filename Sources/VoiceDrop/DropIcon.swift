import AppKit

/// The menu bar icon ("Icon A"): a drop with three bars, drawn in code so it is sharp at every scale.
/// Geometry is the 18-unit box of the mockup, y down.
enum DropIcon {
    private static let size = NSSize(width: 18, height: 18)
    private static let barXs: [CGFloat] = [6.6, 8.35, 10.1]
    private static let idleHeights: [CGFloat] = [3.2, 6, 3.2]

    private static func dropPath() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 9, y: 1.6))
        p.curve(to: NSPoint(x: 3.4, y: 11.2), controlPoint1: NSPoint(x: 9, y: 1.6), controlPoint2: NSPoint(x: 3.4, y: 7.3))
        // Lower half circle, center (9, 11.2), r 5.6, through the bottom (y down: y = 16.8).
        p.appendArc(withCenter: NSPoint(x: 9, y: 11.2), radius: 5.6, startAngle: 180, endAngle: 0, clockwise: true)
        p.curve(to: NSPoint(x: 9, y: 1.6), controlPoint1: NSPoint(x: 14.6, y: 7.3), controlPoint2: NSPoint(x: 9, y: 1.6))
        p.close()
        p.lineJoinStyle = .round
        return p
    }

    private static func drawBars(heights: [CGFloat], color: NSColor) {
        color.setFill()
        for (x, h) in zip(barXs, heights) {
            let rect = NSRect(x: x, y: 11 - h / 2, width: 1.3, height: h)
            NSBezierPath(roundedRect: rect, xRadius: 0.65, yRadius: 0.65).fill()
        }
    }

    private static func drawOutlineDrop() {
        NSColor.black.setStroke()
        let p = dropPath()
        p.lineWidth = 1.5
        p.stroke()
        drawBars(heights: idleHeights, color: .black)
    }

    static func idle() -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            drawOutlineDrop()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func recording(phase: CGFloat) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            VDStyle.recording.setFill()
            dropPath().fill()
            let offsets: [CGFloat] = [0, 0.9, 1.8]
            let heights = offsets.map { 6 * (0.35 + 0.65 * abs(sin(phase + $0))) }
            drawBars(heights: heights, color: .white)
            return true
        }
        image.isTemplate = false
        return image
    }

    static func unreachable() -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            // A template-like drop in a fixed light color: this image is not a template (amber badge),
            // so it picks the color for the current menu bar appearance.
            let ink = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.949, green: 0.949, blue: 0.957, alpha: 1)
                : NSColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)
            ink.setStroke()
            let p = dropPath()
            p.lineWidth = 1.5
            p.stroke()
            drawBars(heights: idleHeights, color: ink)

            VDStyle.warning.setFill()
            NSBezierPath(ovalIn: NSRect(x: 14.2 - 3.6, y: 14.2 - 3.6, width: 7.2, height: 7.2)).fill()
            let dark = NSColor(srgbRed: 0x2B / 255, green: 0x1D / 255, blue: 0, alpha: 1)
            dark.setFill()
            NSBezierPath(roundedRect: NSRect(x: 13.6, y: 12, width: 1.2, height: 2.7), xRadius: 0.6, yRadius: 0.6).fill()
            NSBezierPath(ovalIn: NSRect(x: 14.2 - 0.75, y: 15.8 - 0.75, width: 1.5, height: 1.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
