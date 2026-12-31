import AppKit
import VoiceDropCore

/// "Neues Tastenkürzel drücken…": records the next key combination with a
/// local key-down monitor that only looks at this window. No global monitor,
/// so no Input Monitoring or Accessibility permission.
@MainActor
final class HotkeyRecorderWindow: NSObject, NSWindowDelegate {
    /// Called with the chosen hotkey. Return nil when it was applied, or a
    /// German message to show (for example "schon belegt"); the window then stays open.
    var onApply: ((Hotkey) -> String?)?
    /// Called once when the window closes, applied or not.
    var onClose: (() -> Void)?

    private let window: NSWindow
    private let prompt = NSTextField(labelWithString: "Neues Tastenkürzel drücken…")
    private let result = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let applyButton = NSButton(title: "Übernehmen", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Abbrechen", target: nil, action: nil)
    private var monitor: Any?
    private var candidate: Hotkey?

    init(current: Hotkey) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 170),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Voice Drop – Tastenkürzel"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self

        prompt.font = .systemFont(ofSize: 13, weight: .medium)
        result.font = .systemFont(ofSize: 26, weight: .semibold)
        result.alignment = .center
        result.stringValue = KeyboardLayout.display(current)
        result.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.stringValue = "Jetzt: \(KeyboardLayout.display(current)). Mit ⌘, ⌃ oder ⌥."

        applyButton.target = self
        applyButton.action = #selector(apply)
        applyButton.keyEquivalent = "\r"
        applyButton.isEnabled = false
        cancelButton.target = self
        cancelButton.action = #selector(cancel)

        let buttons = NSStackView(views: [cancelButton, applyButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [prompt, result, hint, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        hint.preferredMaxLayoutWidth = 300
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
    }

    func show() {
        // Local monitors run on the main thread, inside the app's own event dispatch.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handle(event) ? nil : event
        }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// True when the event was used up.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let plain = flags.intersection([.command, .control, .option, .shift]).isEmpty
        // Plain Return and Escape keep their usual meaning in this window.
        if plain && event.keyCode == 0x24 { return false }
        if plain && event.keyCode == 0x35 {
            cancel()
            return true
        }
        switch HotkeyCapture.hotkey(keyCode: event.keyCode, cocoaModifiers: UInt(flags.rawValue)) {
        case .success(let hotkey):
            candidate = hotkey
            result.stringValue = KeyboardLayout.display(hotkey)
            result.textColor = .labelColor
            hint.stringValue = "„Übernehmen“ speichert es und gilt sofort."
            applyButton.isEnabled = true
        case .failure(let refusal):
            candidate = nil
            result.textColor = .secondaryLabelColor
            hint.stringValue = refusal.hint
            applyButton.isEnabled = false
        }
        return true
    }

    @objc private func apply() {
        guard let candidate else { return }
        if let problem = onApply?(candidate) {
            hint.stringValue = problem
            applyButton.isEnabled = false
            return
        }
        window.close()
    }

    @objc private func cancel() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onClose?()
        onClose = nil
    }
}
