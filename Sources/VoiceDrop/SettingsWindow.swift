import AppKit
import VoiceDropCore

/// The settings window. A pure view over closures: every value comes from a
/// hook and every change goes back through one, so the window writes the same
/// `defaults` keys as the status menu. Pop-ups reuse the menus the status menu
/// is built from; their items keep their own target and action.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    struct Hooks {
        var orcaNotice: () -> String?
        var recheckOrca: () -> Void
        var changeHotkey: () -> Void
        var hotkeyText: () -> String
        var destinationMenu: () -> NSMenu
        var microphoneMenu: () -> NSMenu
        var languageMenu: () -> NSMenu
        var engineMenu: () -> NSMenu
        /// Why the chosen engine is not the one in use, or nil.
        var engineNote: () -> String?
        var permissions: () -> [(name: String, state: String, actionable: Bool)]
        var permissionClicked: (Int) -> Void
        /// 0 ... `PanelAppearance.maxTransparency`: how see-through the quick-entry panel is.
        var panelTransparency: () -> Double
        var setPanelTransparency: (Double) -> Void
        var iconShown: () -> Bool
        var setIconShown: (Bool) -> Void
        var quit: () -> Void
        var closed: () -> Void
    }

    private static let width: CGFloat = 460
    private static let inset: CGFloat = 20
    private static let labelWidth: CGFloat = 110

    private let hooks: Hooks
    private let window: NSWindow
    private var popupMenus: Set<ObjectIdentifier> = []
    private var choiceObserver: NSObjectProtocol? // lives as long as the app

    init(hooks: Hooks) {
        self.hooks = hooks
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Voice Drop – Einstellungen"
        window.isReleasedWhenClosed = false
        window.delegate = self
        refresh()
        window.center()

        // A pop-up choice runs the item's own action; refresh once it has finished.
        choiceObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didSendActionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let menuID = (note.object as? NSMenu).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let menuID, self.popupMenus.contains(menuID) else { return }
                DispatchQueue.main.async { self.refresh() }
            }
        }
    }

    func show() {
        refresh()
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        hooks.closed()
    }

    /// Rebuilds every row from the hooks.
    func refresh() {
        popupMenus = []
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(
            top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        let innerWidth = Self.width - 2 * Self.inset

        func add(_ view: NSView, fullWidth: Bool = true) {
            stack.addArrangedSubview(view)
            if fullWidth { view.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true }
        }

        if let notice = hooks.orcaNotice() {
            add(orcaBanner(notice))
        }

        add(row("Tastenkürzel", control: hotkeyRow()))
        add(row("Senden an", control: popup(hooks.destinationMenu())))
        add(row("Mikrofon", control: popup(hooks.microphoneMenu())))
        add(row("Sprache", control: popup(hooks.languageMenu())))
        add(row("Spracherkennung", control: popup(hooks.engineMenu())))
        add(row("Transparenz", control: transparencyRow()))
        if let note = hooks.engineNote() {
            add(row("", control: noteLabel(note)))
        }

        add(separator())

        for (index, permission) in hooks.permissions().enumerated() {
            add(permissionRow(index: index, permission))
        }

        add(separator())

        let iconBox = NSButton(
            checkboxWithTitle: "Menüleisten-Symbol anzeigen", target: self,
            action: #selector(iconToggled(_:)))
        iconBox.state = hooks.iconShown() ? .on : .off
        add(iconBox, fullWidth: false)

        let quit = NSButton(title: "Beenden", target: self, action: #selector(quitClicked))
        let quitRow = NSStackView(views: [NSView(), quit])
        quitRow.orientation = .horizontal
        add(quitRow)

        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        window.setContentSize(NSSize(width: Self.width, height: height))
        // Keep the top-left corner where it was when the height changes.
        if window.isVisible {
            window.setFrameTopLeftPoint(topLeft)
        }
    }

    // MARK: Rows

    private func row(_ title: String, control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 10
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    private var transparencyValue = NSTextField(labelWithString: "")

    /// A slider for the panel's background; applies the next time the panel opens.
    private func transparencyRow() -> NSView {
        let slider = NSSlider(
            value: hooks.panelTransparency(), minValue: 0, maxValue: PanelAppearance.maxTransparency,
            target: self, action: #selector(transparencyChanged(_:)))
        slider.isContinuous = true
        transparencyValue = NSTextField(labelWithString: "")  // a fresh label per rebuild, no stacked constraints
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        transparencyValue.stringValue = Self.percent(slider.doubleValue)
        transparencyValue.alignment = .right
        transparencyValue.textColor = .secondaryLabelColor
        transparencyValue.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let row = NSStackView(views: [slider, transparencyValue])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }

    @objc private func transparencyChanged(_ sender: NSSlider) {
        transparencyValue.stringValue = Self.percent(sender.doubleValue)
        hooks.setPanelTransparency(sender.doubleValue)
    }

    private func noteLabel(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = Self.width - 2 * Self.inset - Self.labelWidth - 10
        return label
    }

    private func hotkeyRow() -> NSView {
        let text = NSTextField(labelWithString: hooks.hotkeyText())
        text.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let button = NSButton(title: "Ändern…", target: self, action: #selector(changeHotkeyClicked))
        let row = NSStackView(views: [text, button])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 10
        return row
    }

    private func popup(_ menu: NSMenu) -> NSView {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.menu = menu
        // The menus mark the current choice with a check mark; show it as the title.
        if let current = menu.items.first(where: { $0.state == .on && !$0.isSeparatorItem }) {
            button.select(current)
        } else if let first = menu.items.first(where: { $0.isEnabled && !$0.isSeparatorItem }) {
            button.select(first)
        }
        button.autoenablesItems = false
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        popupMenus.insert(ObjectIdentifier(menu))
        return button
    }

    private func permissionRow(index: Int, _ permission: (name: String, state: String, actionable: Bool)) -> NSView {
        let name = NSTextField(labelWithString: permission.name)
        name.alignment = .right
        name.textColor = .secondaryLabelColor
        name.widthAnchor.constraint(equalToConstant: Self.labelWidth).isActive = true
        let state = NSTextField(labelWithString: permission.state)
        var views: [NSView] = [name, state]
        if permission.actionable {
            let button = NSButton(title: "Öffnen…", target: self, action: #selector(permissionButtonClicked(_:)))
            button.tag = index
            views.append(button)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 10
        return row
    }

    private func orcaBanner(_ notice: String) -> NSView {
        let label = NSTextField(labelWithString: notice)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let button = NSButton(title: "Neu prüfen", target: self, action: #selector(recheckClicked))
        let inner = NSStackView(views: [label, button])
        inner.orientation = .horizontal
        inner.alignment = .centerY
        inner.spacing = 10
        inner.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        inner.translatesAutoresizingMaskIntoConstraints = false

        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 6
        box.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.25).cgColor
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            inner.topAnchor.constraint(equalTo: box.topAnchor),
            inner.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        return box
    }

    private func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        return line
    }

    // MARK: Actions

    @objc private func recheckClicked() { hooks.recheckOrca() }

    @objc private func changeHotkeyClicked() { hooks.changeHotkey() }

    @objc private func permissionButtonClicked(_ sender: NSButton) {
        hooks.permissionClicked(sender.tag)
    }

    @objc private func iconToggled(_ sender: NSButton) {
        hooks.setIconShown(sender.state == .on)
    }

    @objc private func quitClicked() { hooks.quit() }
}
