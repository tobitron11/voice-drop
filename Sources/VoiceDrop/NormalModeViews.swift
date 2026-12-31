import AppKit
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

/// The rounded translucent background. Follows light and dark mode.
final class PanelBackground: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }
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
    var placeholder = "Sprechen oder tippen…"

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
            .font: font ?? .systemFont(ofSize: 15), .foregroundColor: NSColor.placeholderTextColor,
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

/// "→ Chief of Staff". A click opens the destination list; a drag moves the panel.
final class ChipView: NSView {
    var onClick: ((NSView) -> Void)?
    private let label = NSTextField(labelWithString: "")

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
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        toolTip = "Ziel wählen (ziehen verschiebt das Fenster)"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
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

/// A button that reports press and release, for push-to-talk.
final class HoldButton: NSButton {
    var onDown: (() -> Void)?
    var onUp: ((_ heldFor: TimeInterval) -> Void)?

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

/// A small live waveform: the last few input levels as bars.
final class WaveformView: NSView {
    private var levels = [CGFloat](repeating: 0, count: 14)
    var active = false {
        didSet {
            if !active { levels = levels.map { _ in 0 } }
            needsDisplay = true
        }
    }

    func push(_ level: Float) {
        levels.removeFirst()
        levels.append(CGFloat(min(max(level, 0), 1)))
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 46, height: 18) }

    override func draw(_ dirtyRect: NSRect) {
        let barWidth: CGFloat = 2
        let gap = (bounds.width - barWidth * CGFloat(levels.count)) / CGFloat(levels.count - 1)
        let color = active ? NSColor.systemRed : NSColor.tertiaryLabelColor
        color.setFill()
        for (i, level) in levels.enumerated() {
            let h = max(2, bounds.height * (active ? max(level, 0.08) : 0.08))
            let x = CGFloat(i) * (barWidth + gap)
            let r = NSRect(x: x, y: (bounds.height - h) / 2, width: barWidth, height: h)
            NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
        }
    }
}

/// One attachment thumbnail with an ✕.
final class ThumbnailView: NSView {
    var onRemove: (() -> Void)?
    /// A click on the picture: show it larger.
    var onOpen: (() -> Void)?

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
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
        imageView.image = image ?? NSImage(systemSymbolName: "doc", accessibilityDescription: title)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.toolTip = title
        addSubview(imageView)

        let remove = NSButton(frame: NSRect(x: 34, y: 34, width: 18, height: 18))
        remove.bezelStyle = .circular
        remove.isBordered = false
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Entfernen")
        remove.contentTintColor = .secondaryLabelColor
        remove.target = self
        remove.action = #selector(removeTapped)
        addSubview(remove)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52), heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func removeTapped() { onRemove?() }
}

enum Symbols {
    static func image(_ name: String, _ description: String, size: CGFloat = 15) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }
}
