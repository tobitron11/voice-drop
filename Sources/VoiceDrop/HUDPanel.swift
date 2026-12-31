import AppKit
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
    private let label = NSTextField(labelWithString: "")
    private let meter = LevelMeterView()
    private let background = NSVisualEffectView()
    private var fadeGeneration = 0

    private let height: CGFloat = 30
    private let meterWidth: CGFloat = 28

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

        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = height / 2
        background.layer?.masksToBounds = true
        panel.contentView = background

        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        background.addSubview(label)
        background.addSubview(meter)
    }

    func render(_ hud: DropMachine.HUD?) {
        guard let hud else { return fadeOut() }

        fadeGeneration += 1
        label.attributedStringValue = attributed(hud)
        label.sizeToFit()
        meter.isHidden = !hud.showsLevel
        if !hud.showsLevel { meter.level = 0 }

        let padding: CGFloat = 14
        let labelWidth = min(ceil(label.frame.width), 360)
        let width = padding + labelWidth + (hud.showsLevel ? 8 + meterWidth : 0) + padding
        label.frame = NSRect(x: padding, y: (height - label.frame.height) / 2, width: labelWidth, height: label.frame.height)
        meter.frame = NSRect(x: padding + labelWidth + 8, y: (height - 6) / 2, width: meterWidth, height: 6)

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: visible.midX - width / 2, y: visible.maxY - height - 8)
            panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func setLevel(_ level: Float) {
        // Fast attack, slow release, so the bar doesn't flicker.
        meter.level = max(CGFloat(level), meter.level * 0.85)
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
            }
        }
    }

    private func attributed(_ hud: DropMachine.HUD) -> NSAttributedString {
        let s = NSMutableAttributedString(string: hud.text, attributes: [
            .font: label.font!, .foregroundColor: NSColor.labelColor,
        ])
        let accent: NSColor?
        switch hud.style {
        case .listening: accent = .systemRed
        case .success: accent = .systemGreen
        case .error: accent = .systemOrange
        case .working, .neutral: accent = nil
        }
        // Colour only the leading symbol (●, ✓, ✗).
        if let accent, let first = hud.text.first, "●✓✗".contains(first) {
            s.addAttribute(.foregroundColor, value: accent, range: NSRange(location: 0, length: 1))
        }
        if hud.style == .working || hud.style == .neutral {
            s.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: s.length))
        }
        return s
    }
}

/// A thin capsule that fills with the input level.
final class LevelMeterView: NSView {
    var level: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.height / 2
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        let w = max(bounds.height, bounds.width * min(max(level, 0), 1))
        NSColor.systemRed.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: w, height: bounds.height), xRadius: r, yRadius: r).fill()
    }
}
