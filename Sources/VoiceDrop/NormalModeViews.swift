import AppKit
import QuartzCore
import UniformTypeIdentifiers
import VoiceDropCore

/// The quick-entry panel: borderless, rounded, translucent, floating. It can
/// become key without activating Voice Drop, so the app you came from stays
/// active and gets the focus back when the panel closes.
final class QuickEntryPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The window's content view: holds the background and the controls, and lets
/// a drag on bare areas move the panel.
final class PanelRoot: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// The rounded glass background: blur underneath, `VDStyle.glassTint` and a
/// hairline on top. The controller fades this view (and only this view) with
/// the transparency setting.
final class PanelBackground: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }

    private let tint = GlassTint()

    init() {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        maskImage = Self.roundedMask(radius: VDStyle.panelRadius)
        tint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: trailingAnchor),
            tint.topAnchor.constraint(equalTo: topAnchor),
            tint.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private final class GlassTint: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = VDStyle.panelRadius
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = VDStyle.glassTint.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = VDStyle.line.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Things the text view and the background hand to the controller.
@MainActor
protocol PanelInputDelegate: AnyObject {
    func panelSend()
    func panelEscape()
    /// Returns true when the pasteboard held attachments and they were taken.
    func panelTakeAttachments(from pasteboard: NSPasteboard) -> Bool
    func panelCanTakeAttachments(from pasteboard: NSPasteboard) -> Bool
}

/// The text field: Enter sends, Shift+Enter is a new line, Esc discards.
/// The app has no Edit menu, so the usual editing shortcuts are handled here.
final class PanelTextView: NSTextView {
    weak var inputDelegate: PanelInputDelegate?
    var placeholder = L10n.t("Sprechen oder tippen…")

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        let shift = flags.contains(.shift)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": paste(nil)
        case "c": copy(nil)
        case "x": cut(nil)
        case "a": selectAll(nil)
        case "z": shift ? undoManager?.redo() : undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func paste(_ sender: Any?) {
        if inputDelegate?.panelTakeAttachments(from: .general) == true { return }
        pasteAsPlainText(sender)
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                insertNewlineIgnoringFieldEditor(nil)
            } else {
                inputDelegate?.panelSend()
            }
        case #selector(cancelOperation(_:)):
            inputDelegate?.panelEscape()
        default:
            super.doCommand(by: selector)
        }
    }

    // Drops: attachments first, text as usual otherwise.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if inputDelegate?.panelCanTakeAttachments(from: sender.draggingPasteboard) == true { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if inputDelegate?.panelCanTakeAttachments(from: sender.draggingPasteboard) == true { return .copy }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if inputDelegate?.panelTakeAttachments(from: sender.draggingPasteboard) == true { return true }
        return super.performDragOperation(sender)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: 16), .foregroundColor: VDStyle.faint,
        ]
        let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5),
                             y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: attrs)
    }
}

/// A drop target for the rest of the panel (outside the text field).
final class DropView: NSView {
    weak var inputDelegate: PanelInputDelegate?
    override var mouseDownCanMoveWindow: Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        inputDelegate?.panelCanTakeAttachments(from: sender.draggingPasteboard) == true ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        inputDelegate?.panelTakeAttachments(from: sender.draggingPasteboard) == true
    }
}

/// The destination chip: a green dot and the label. A click opens the
/// destination list; a drag moves the panel.
final class ChipView: NSView {
    var onClick: ((NSView) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    private(set) var hover: HoverHighlight?

    var title: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            invalidateIntrinsicContentSize()
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = VDStyle.card.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = VDStyle.line.cgColor
        dot.wantsLayer = true
        dot.layer?.backgroundColor = VDStyle.ok.cgColor
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = VDStyle.secondary
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        addSubview(label)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        toolTip = L10n.t("Ziel wählen (ziehen verschiebt das Fenster)")
        hover = HoverHighlight(view: self) { [weak self] hovered in
            self?.layer?.backgroundColor = (hovered ? VDStyle.control : VDStyle.card).cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                onClick?(self)
                return
            }
            let p = next.locationInWindow
            if abs(p.x - start.x) > 3 || abs(p.y - start.y) > 3 {
                window.performDrag(with: event)
                return
            }
        }
    }
}

/// Hover for any view, in one place: a tracking area that reports entering and
/// leaving. The view keeps the helper alive; the helper only points back weakly.
@MainActor
final class HoverHighlight: NSResponder {
    private weak var view: NSView?
    private let onChange: (Bool) -> Void
    private(set) var isHovered = false

    init(view: NSView, onChange: @escaping (Bool) -> Void) {
        self.view = view
        self.onChange = onChange
        super.init()
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func mouseEntered(with event: NSEvent) { set(true) }
    override func mouseExited(with event: NSEvent) { set(false) }

    func set(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        onChange(hovered)
    }

    /// A stale highlight (the window was hidden or the pointer left while no
    /// event arrived) is cleared, in this view and below it.
    static func reset(in view: NSView) {
        if let button = view as? RoundButton { button.hover?.set(false) }
        if let chip = view as? ChipView { chip.hover?.set(false) }
        if let thumb = view as? ThumbnailView { thumb.hover?.set(false) }
        view.subviews.forEach { reset(in: $0) }
    }
}

/// A borderless button with its own round (or rounded) background: a flat
/// fill or a gradient, with the symbol drawn on top by the cell.
class RoundButton: NSButton {
    var diameter: CGFloat { didSet { invalidateIntrinsicContentSize() } }
    /// nil: no corner rounding of a circle, use `cornerRadius`.
    var cornerRadius: CGFloat?
    var fill: NSColor? { didSet { needsDisplay = true } }
    var gradient: [NSColor]? { didSet { needsDisplay = true } }
    /// The white veil drawn over the button while the pointer is on it: a soft
    /// highlight for plain buttons, a stronger one to brighten colored ones.
    var hoverAlpha: CGFloat = 0.08
    private(set) var hover: HoverHighlight?

    init(diameter: CGFloat) {
        self.diameter = diameter
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        hover = HoverHighlight(view: self) { [weak self] _ in self?.needsDisplay = true }
        bezelStyle = .regularSquare
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        setButtonType(.momentaryChange)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: diameter, height: diameter) }
    // No bezel padding: the frame is exactly the circle.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(
            roundedRect: bounds, xRadius: cornerRadius ?? bounds.height / 2, yRadius: cornerRadius ?? bounds.height / 2)
        if let gradient, let g = NSGradient(colors: gradient) {
            g.draw(in: path, angle: -45)
        } else if let fill {
            fill.setFill()
            path.fill()
        }
        if hover?.isHovered == true, isEnabled {
            NSColor.white.withAlphaComponent(hoverAlpha).setFill()
            path.fill()
        }
        super.draw(dirtyRect)
    }
}

/// A button that reports press and release, for push-to-talk. Coral gradient
/// and a soft pulsing ring while recording, neutral otherwise.
final class HoldButton: RoundButton {
    var onDown: (() -> Void)?
    var onUp: ((_ heldFor: TimeInterval) -> Void)?

    private let ring = CAShapeLayer()

    init() {
        super.init(diameter: 34)
        wantsLayer = true
        ring.fillColor = nil
        ring.strokeColor = VDStyle.recording.withAlphaComponent(0.55).cgColor
        ring.lineWidth = 2
        ring.opacity = 0
        layer?.addSublayer(ring)
        fill = VDStyle.control
        hoverAlpha = 0.14
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var recording = false {
        didSet {
            if recording { gradient = VDStyle.micGradient; fill = nil } else { gradient = nil; fill = VDStyle.control }
            setPulsing(recording)
        }
    }

    override func layout() {
        super.layout()
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setPulsing(recording && window != nil)
    }

    private func setPulsing(_ on: Bool) {
        ring.removeAllAnimations()
        guard on, window != nil else { ring.opacity = 0; return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 1.45
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 1.8
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(group, forKey: "pulse")
    }

    override func mouseDown(with event: NSEvent) {
        let start = ProcessInfo.processInfo.systemUptime
        highlight(true)
        onDown?()
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { break }
        }
        highlight(false)
        onUp?(ProcessInfo.processInfo.systemUptime - start)
    }
}

/// A one-pixel line.
final class HairlineView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = VDStyle.line.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// One attachment thumbnail with an ✕.
final class ThumbnailView: NSView {
    var onRemove: (() -> Void)?
    /// A click on the picture: show it larger.
    var onOpen: (() -> Void)?
    private(set) var hover: HoverHighlight?
    private weak var picture: NSImageView?

    // The panel is movable by its background; a click here is a click, not a drag.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onOpen?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    init(image: NSImage?, title: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 52, height: 52))
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 46, height: 46))
        imageView.image = image ?? NSImage(systemSymbolName: "doc", accessibilityDescription: title)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 10
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = 1
        imageView.layer?.borderColor = VDStyle.line.cgColor
        imageView.toolTip = title
        addSubview(imageView)
        picture = imageView

        let remove = RoundButton(diameter: 16)
        remove.frame = NSRect(x: 36, y: 36, width: 16, height: 16)
        remove.fill = NSColor(srgbRed: 0x3A / 255, green: 0x3A / 255, blue: 0x44 / 255, alpha: 1)
        remove.image = Symbols.image("xmark", L10n.t("Entfernen"), size: 8, weight: .bold)
        remove.contentTintColor = NSColor(white: 0.87, alpha: 1)
        remove.target = self
        remove.action = #selector(removeTapped)
        remove.toolTip = L10n.t("Entfernen")
        addSubview(remove)
        hover = HoverHighlight(view: self) { [weak self] hovered in
            self?.picture?.layer?.borderColor = (hovered ? NSColor.white.withAlphaComponent(0.4) : VDStyle.line).cgColor
        }

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52), heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func removeTapped() { onRemove?() }
}

enum Symbols {
    static func image(_ name: String, _ description: String, size: CGFloat = 15,
                      weight: NSFont.Weight = .medium) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}
