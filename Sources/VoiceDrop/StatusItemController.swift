import AppKit

/// Owns the menu bar item: shows the drop icon for the current state and animates it while recording.
@MainActor
final class StatusItemController {
    enum IconState { case idle, recording, unreachable }

    private let onClick: (NSStatusBarButton) -> Void
    private var item: NSStatusItem?
    private var timer: Timer?
    private var phase: CGFloat = 0

    var state: IconState = .idle {
        didSet {
            guard state != oldValue else { return }
            updateTimer()
            render()
        }
    }

    var toolTip: String = "Voice Drop" {
        didSet { item?.button?.toolTip = toolTip }
    }

    /// Passthrough for the classic menu until the popover replaces it.
    var menu: NSMenu? {
        didSet { item?.menu = menu }
    }

    var button: NSStatusBarButton? { item?.button }

    init(onClick: @escaping (NSStatusBarButton) -> Void) {
        self.onClick = onClick
    }

    func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        self.item = item
        render()
        updateTimer()
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        if let item {
            NSStatusBar.system.removeStatusItem(item)
        }
        item = nil
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        onClick(sender)
    }

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard state == .recording, item != nil else { return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.phase += 0.9
                self.render()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func render() {
        guard let button = item?.button else { return }
        let image: NSImage
        switch state {
        case .idle: image = DropIcon.idle()
        case .recording: image = DropIcon.recording(phase: phase)
        case .unreachable: image = DropIcon.unreachable()
        }
        image.accessibilityDescription = "Voice Drop"
        button.image = image
        button.toolTip = toolTip
    }
}
