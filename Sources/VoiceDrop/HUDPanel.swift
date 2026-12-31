import AppKit
import QuartzCore
import VoiceDropCore

/// The small pill below the menu bar. A borderless, non-activating panel that
/// never becomes key or main, ignores the mouse and floats on every Space.
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class HUDPanel {
    private let panel: NonActivatingPanel
    private let background = NSVisualEffectView()
    private let tint = NSView()
    private let icon = PillIconView()
    private let label = NSTextField(labelWithString: "")
    private let waveform = CapsuleWaveformView(barCount: 18)
    private let keyCap = KeyCapView(text: "esc")
    private let escLabel = NSTextField(labelWithString: L10n.t("abbrechen"))
    private var fadeGeneration = 0
    private var current: PillPresentation?

    private let height: CGFloat = 38
    private let maxWidth: CGFloat = 420
    private let gap: CGFloat = 10
    private let waveformSize = NSSize(width: 86, height: 22)

    init() {
        panel = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        VDStyle.makeDark(panel)

        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = VDStyle.pillRadius(height: height)
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 1
        background.layer?.borderColor = VDStyle.line.cgColor
        panel.contentView = background

        tint.wantsLayer = true
        tint.layer?.backgroundColor = VDStyle.glassTint.cgColor
        tint.autoresizingMask = [.width, .height]
        background.addSubview(tint)

        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        label.wantsLayer = true
        escLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        escLabel.textColor = VDStyle.faint

        for v in [icon, label, waveform, keyCap, escLabel] as [NSView] { background.addSubview(v) }
    }

    func render(_ pill: PillPresentation?) {
        guard let pill else { return fadeOut() }

        fadeGeneration += 1
        if pill == current, panel.isVisible {
            panel.alphaValue = 1  // a fade-out may be under way
            return
        }
        current = pill

        icon.configure(pill.icon)
        icon.isHidden = pill.icon == .none
        label.stringValue = pill.text
        label.textColor = pill.icon == .none ? VDStyle.secondary : VDStyle.text
        setShimmer(pill.shimmer)
        waveform.isHidden = !pill.showsWaveform
        waveform.active = pill.showsWaveform
        keyCap.isHidden = !pill.escHint
        escLabel.isHidden = !pill.escHint
        escLabel.stringValue = L10n.t("abbrechen")
        label.sizeToFit()
        escLabel.sizeToFit()

        // Fixed parts first, so the text gets what is left of the maximum width.
        let left: CGFloat = pill.icon == .none ? 16 : 14
        let right: CGFloat = pill.escHint ? 12 : 16
        var fixed = left + right
        if pill.icon != .none { fixed += icon.frame.width + gap }
        if pill.showsWaveform { fixed += gap + waveformSize.width }
        let capWidth = keyCap.intrinsicContentSize.width
        if pill.escHint { fixed += gap + capWidth + 5 + ceil(escLabel.frame.width) }
        let textWidth = min(ceil(label.frame.width), maxWidth - fixed)
        let width = fixed + textWidth

        var x = left
        if pill.icon != .none {
            icon.frame.origin = NSPoint(x: x, y: (height - icon.frame.height) / 2)
            x += icon.frame.width + gap
        }
        label.frame = NSRect(x: x, y: (height - label.frame.height) / 2, width: textWidth, height: label.frame.height)
        x += textWidth
        if pill.showsWaveform {
            x += gap
            waveform.frame = NSRect(x: x, y: (height - waveformSize.height) / 2,
                                    width: waveformSize.width, height: waveformSize.height)
            x += waveformSize.width
        }
        if pill.escHint {
            x += gap
            let capHeight = keyCap.intrinsicContentSize.height
            keyCap.frame = NSRect(x: x, y: (height - capHeight) / 2, width: capWidth, height: capHeight)
            x += capWidth + 5
            escLabel.frame = NSRect(x: x, y: (height - escLabel.frame.height) / 2,
                                    width: ceil(escLabel.frame.width), height: escLabel.frame.height)
        }
        updateShimmerMask()

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: visible.midX - width / 2, y: visible.maxY - height - 8)
            panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        }
        tint.frame = background.bounds
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func setLevel(_ level: Float) {
        waveform.push(level)
    }

    private func fadeOut() {
        guard panel.isVisible else { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.fadeGeneration == generation else { return }
                self.panel.orderOut(nil)
                self.current = nil
                // Stop every animation while hidden.
                self.waveform.active = false
                self.icon.configure(.none)
                self.setShimmer(false)
            }
        }
    }

    // MARK: Shimmer

    private var shimmerOn = false

    private func setShimmer(_ on: Bool) {
        shimmerOn = on
        if !on {
            label.layer?.mask = nil
            label.layer?.removeAllAnimations()
        }
    }

    /// A moving gradient mask: muted at the edges, full white in the middle (as the mockup).
    private func updateShimmerMask() {
        guard shimmerOn, let layer = label.layer else { return }
        // A band three times as wide as the text, muted except for a white
        // stripe in the middle, slid across the text.
        let w = label.frame.width, h = label.frame.height
        let mask = CAGradientLayer()
        mask.frame = CGRect(x: -1.75 * w, y: 0, width: 3 * w, height: h)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        let muted = NSColor.white.withAlphaComponent(0.45).cgColor
        mask.colors = [muted, muted, NSColor.white.cgColor, muted, muted]
        mask.locations = [0, 0.25, 0.5, 0.75, 1]
        layer.mask = mask
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = -0.25 * w
        a.toValue = 1.25 * w
        a.duration = 1.6
        a.repeatCount = .infinity
        mask.add(a, forKey: "shimmer")
    }
}

// MARK: - Icon

/// The pill's leading icon: pulsing coral dot, spinner, green check or amber "!".
final class PillIconView: NSView {
    private(set) var icon: PillPresentation.Icon = .none

    override var isFlipped: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    static func size(for icon: PillPresentation.Icon) -> CGFloat {
        switch icon {
        case .recordingDot: return 8
        case .spinner: return 14
        case .check, .warning: return 18
        case .none: return 0
        }
    }

    func configure(_ icon: PillPresentation.Icon) {
        self.icon = icon
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        let s = Self.size(for: icon)
        frame.size = NSSize(width: s, height: s)
        let rect = CGRect(x: 0, y: 0, width: s, height: s)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        switch icon {
        case .none:
            break
        case .recordingDot:
            let dot = CALayer()
            dot.frame = rect
            dot.cornerRadius = s / 2
            dot.backgroundColor = VDStyle.recording.cgColor
            dot.shadowColor = VDStyle.recording.cgColor
            dot.shadowOpacity = 0.7
            dot.shadowRadius = 4
            dot.shadowOffset = .zero
            layer?.addSublayer(dot)
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.45
            pulse.duration = 0.7
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(pulse, forKey: "pulse")
        case .spinner:
            let holder = CALayer()
            holder.frame = rect
            let inset = rect.insetBy(dx: 1, dy: 1)
            let track = CAShapeLayer()
            track.frame = rect
            track.path = CGPath(ellipseIn: inset, transform: nil)
            track.fillColor = nil
            track.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
            track.lineWidth = 2
            let arc = CAShapeLayer()
            arc.frame = rect
            arc.path = CGPath(ellipseIn: inset, transform: nil)
            arc.fillColor = nil
            arc.strokeColor = VDStyle.accent.cgColor
            arc.lineWidth = 2
            arc.lineCap = .round
            arc.strokeStart = 0
            arc.strokeEnd = 0.25
            // Circle paths start at 3 o'clock; the arc is a quarter that spins.
            holder.addSublayer(track)
            holder.addSublayer(arc)
            layer?.addSublayer(holder)
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 0.8
            spin.repeatCount = .infinity
            holder.add(spin, forKey: "spin")
        case .check, .warning:
            let isCheck = icon == .check
            let disc = CALayer()
            disc.frame = rect
            disc.cornerRadius = s / 2
            disc.backgroundColor = (isCheck ? VDStyle.ok : VDStyle.warning).cgColor
            layer?.addSublayer(disc)
            let glyph = CATextLayer()
            glyph.string = NSAttributedString(string: isCheck ? "✓" : "!", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .heavy),
                .foregroundColor: NSColor(srgbRed: 5 / 255, green: 37 / 255, blue: 15 / 255, alpha: 1),
            ])
            glyph.alignmentMode = .center
            glyph.contentsScale = scale
            let font = NSFont.systemFont(ofSize: 11, weight: .heavy)
            let textHeight = ceil(font.ascender - font.descender)
            glyph.frame = CGRect(x: 0, y: (s - textHeight) / 2 - 0.5, width: s, height: textHeight)
            disc.addSublayer(glyph)
        }
    }
}

// MARK: - Key cap

/// A small "esc" key cap: raised dark key with a thicker bottom edge.
final class KeyCapView: NSView {
    private let text: NSAttributedString

    init(text: String) {
        self.text = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: VDStyle.text,
        ])
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(22, ceil(text.size().width) + 10), height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        // Bottom edge: 2 pt line colour under a 1 pt outline.
        let edge = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        VDStyle.line.setFill()
        edge.fill()
        let face = NSRect(x: 1, y: 2, width: r.width - 2, height: r.height - 3)
        let facePath = NSBezierPath(roundedRect: face, xRadius: 5, yRadius: 5)
        NSColor.white.withAlphaComponent(0.12).setFill()
        facePath.fill()
        let size = text.size()
        text.draw(at: NSPoint(x: (r.width - size.width) / 2, y: face.minY + (face.height - size.height) / 2))
    }
}
