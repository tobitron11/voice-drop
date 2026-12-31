import AppKit
import QuartzCore
import VoiceDropCore

/// Mirrored, rounded bars with the brand gradient. Redraws on the display's
/// refresh only while `active`; otherwise it shows faint flat bars and costs
/// nothing. All smoothing and bar mapping lives in `WaveformModel`.
final class CapsuleWaveformView: NSView {
    // TODO(VDStyle): switch to VDStyle.gradient when Task 6 lands
    private static let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0x59 / 255, green: 0xC7 / 255, blue: 0xFF / 255, alpha: 1),
        NSColor(srgbRed: 0x7A / 255, green: 0x6B / 255, blue: 0xFF / 255, alpha: 1),
        NSColor(srgbRed: 0xFF / 255, green: 0x6F / 255, blue: 0xA8 / 255, alpha: 1),
    ])!

    private let fixedBarCount: Int?
    private var model = WaveformModel()
    private var link: CADisplayLink?

    var active: Bool = false {
        didSet {
            guard active != oldValue else { return }
            if !active { model = WaveformModel() }
            updateLink()
            needsDisplay = true
        }
    }

    init(barCount: Int? = nil) {
        self.fixedBarCount = barCount
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func push(_ level: Float) {
        model.push(level)
    }

    /// One display frame: smooth, then redraw. Called by the display link.
    func advance() {
        model.tick()
        needsDisplay = true
    }

    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLink()
    }

    private func updateLink() {
        guard active, window != nil else {
            link?.invalidate()
            link = nil
            return
        }
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(displayLinkFired(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        advance()
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let count = fixedBarCount.map { max(1, $0) } ?? max(1, Int(w / 6))
        let values = active ? model.bars(count: count)
            : [Double](repeating: WaveformModel.floor, count: count)
        let slot = w / Double(count)
        let barWidth = slot * 0.56
        let path = NSBezierPath()
        for (i, v) in values.enumerated() {
            let barHeight = min(h, max(3, v * h))
            let rect = NSRect(x: Double(i) * slot + (slot - barWidth) / 2,
                              y: (h - barHeight) / 2, width: barWidth, height: barHeight)
            path.appendRoundedRect(rect, xRadius: barWidth / 2, yRadius: min(barWidth, barHeight) / 2)
        }
        if active {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            Self.gradient.draw(in: bounds, angle: 0)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            NSColor(white: 1, alpha: 0.22).setFill()
            path.fill()
        }
    }
}
