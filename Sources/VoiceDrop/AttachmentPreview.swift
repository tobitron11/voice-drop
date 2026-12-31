import AppKit
import PDFKit

/// A larger look at an attachment from the quick-entry panel. A small floating
/// window above the panel: closes with its ✕, Esc, or a click on an image. It
/// takes the keyboard (so Esc reaches it, not the panel) without activating
/// the app, and gives the panel back its focus when it closes.
@MainActor
final class AttachmentPreview: NSObject, NSWindowDelegate {
    private final class PreviewPanel: NSPanel {
        var onEscape: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onEscape?() }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 || event.charactersIgnoringModifiers == " " { onEscape?() } else { super.keyDown(with: event) }
        }
    }

    private let window: PreviewPanel
    private let onClose: () -> Void
    private var closedAlready = false

    /// Nil when the data is neither an image nor a PDF that can be shown.
    init?(data: Data, ext: String, title: String, near parent: NSWindow, onClose: @escaping () -> Void) {
        let screen = parent.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let limit = NSSize(width: visible.width * 0.75, height: visible.height * 0.8)

        let content: NSView
        var size: NSSize
        if ext.lowercased() == "pdf" {
            guard let document = PDFDocument(data: data), document.pageCount > 0 else { return nil }
            let view = PDFView()
            view.document = document
            view.autoScales = true
            view.displayMode = .singlePageContinuous
            content = view
            size = NSSize(width: min(limit.width, 720), height: limit.height)
        } else {
            guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
            let view = NSImageView()
            view.image = image
            view.imageScaling = .scaleProportionallyUpOrDown
            view.animates = true
            content = view
            // As large as the picture, up to the limit, never magnified past 1:1.
            let scale = min(1, limit.width / image.size.width, limit.height / image.size.height)
            size = NSSize(width: max(240, image.size.width * scale), height: max(160, image.size.height * scale))
        }

        window = PreviewPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered, defer: false)
        self.onClose = onClose
        super.init()
        window.title = title
        window.contentView = content
        window.isFloatingPanel = true
        window.level = .modalPanel
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        // Same Spaces behavior as the panel it belongs to, so it shows over full-screen apps too.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.delegate = self
        window.onEscape = { [weak self] in self?.close() }
        if ext.lowercased() != "pdf" {
            content.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
        }
        window.center()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard !closedAlready else { return }
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard !closedAlready else { return }
        closedAlready = true
        onClose()
    }

    @objc private func clicked() { close() }
}
