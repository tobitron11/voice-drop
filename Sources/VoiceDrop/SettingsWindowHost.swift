import AppKit
import VoiceDropCore
import SwiftUI

/// The one settings window: dark glass, a SwiftUI sidebar and pages inside.
/// Owned by `AppController`, which keeps `AppModel` up to date.
@MainActor
final class SettingsWindowHost: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let window: NSWindow
    private var shownBefore = false

    /// Called when the window closes; `AppController` hands the focus back.
    var onClose: (() -> Void)?
    /// Called when the window stops being the key window.
    var onResignKey: (() -> Void)?

    var isVisible: Bool { window.isVisible }
    var isKey: Bool { window.isKeyWindow }

    init(model: AppModel) {
        self.model = model
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: SettingsView.size.width, height: SettingsView.size.height)),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.title = L10n.t("Voice Drop – Einstellungen")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.backgroundColor = VDStyle.windowBackground
        window.delegate = self
        VDStyle.makeDark(window)
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(SettingsView.size)
    }

    /// Opens on `page`, or on the last page shown ("Allgemein" the first time).
    func show(page: SettingsPage?) {
        if let page { model.page = page }
        if !shownBefore {
            shownBefore = true
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Called when the window becomes the key window again (e.g. back from System Settings).
    var onBecomeKey: (() -> Void)?

    func windowDidBecomeKey(_ notification: Notification) {
        onBecomeKey?()
    }

    func windowDidResignKey(_ notification: Notification) {
        onResignKey?()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
