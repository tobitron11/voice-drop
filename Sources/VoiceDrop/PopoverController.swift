import AppKit
import Carbon.HIToolbox
import SwiftUI
import VoiceDropCore

/// Shows the popover under the status item. Opening it activates the app (an
/// inactive agent app gets no key events, and a transient popover in it does
/// not reliably close on an outside click); closing it gives the focus back to
/// the app that was in front, unless Settings was opened from it.
@MainActor
final class PopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let model: AppModel
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var settingsOpened = false
    private var closedAt: Date = .distantPast
    private var closedProgrammatically = false
    /// Invisible stand-in for the status item on the clicked screen; see `anchorView(for:)`.
    private lazy var anchorWindow: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return window
    }()

    /// Called just before the popover shows: refresh Orca, the directory, the model.
    var onWillShow: (() -> Void)?
    /// False while another window of ours (panel, settings, hotkey recorder) owns the focus.
    var mayRestoreFocus: () -> Bool = { true }

    var isShown: Bool { popover.isShown }

    init(model: AppModel) {
        self.model = model
        super.init()
        let hosting = NSHostingController(rootView: PopoverView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown {
            close()
            return
        }
        // A click on the icon that closed the transient popover arrives right
        // after it closed: that click is the "close", not a new "open".
        if Date().timeIntervalSince(closedAt) < 0.25 { return }
        // Read the screen now, in the click's own event: refreshing and
        // activating below take time in which the pointer may move on.
        show(from: button, clickScreen: Self.clickedScreen())
    }

    private func show(from button: NSStatusBarButton, clickScreen: PopoverPlacement.Screen?) {
        settingsOpened = false
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        onWillShow?()
        NSApp.activate(ignoringOtherApps: true)
        let anchor = anchorView(for: button, clickScreen: clickScreen)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window { VDStyle.makeDark(window) }
        installKeyMonitor()
    }

    /// The status item's window can sit on another display than the menu bar
    /// that was clicked, and the popover would open there. For a mouse click
    /// on another screen, an invisible window at the same spot of that screen's
    /// menu bar stands in for the button.
    private func anchorView(for button: NSStatusBarButton, clickScreen: PopoverPlacement.Screen?) -> NSView {
        anchorWindow.orderOut(nil)
        guard let window = button.window else { return button }
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let anchor = PopoverPlacement.anchor(button: buttonFrame, buttonScreen: window.screen?.frame,
                                             clickScreen: clickScreen)
        guard anchor != buttonFrame, let view = anchorWindow.contentView else { return button }
        anchorWindow.setFrame(anchor, display: false)
        anchorWindow.orderFrontRegardless()
        return view
    }

    /// The screen under the pointer, but only when a mouse click opened the popover.
    private static func clickedScreen() -> PopoverPlacement.Screen? {
        let mouseEvents: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp]
        guard let type = NSApp.currentEvent?.type, mouseEvents.contains(type) else { return nil }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else { return nil }
        return PopoverPlacement.Screen(frame: screen.frame,
                                       menuBarHeight: max(0, screen.frame.maxY - screen.visibleFrame.maxY))
    }

    /// Closes the popover without handing the focus back and returns the app
    /// that was in front before it opened, so the panel can return to it.
    func closeHandingOverFocus() -> NSRunningApplication? {
        let app = previousApp
        settingsOpened = true  // nothing to restore here; the panel does it
        closedProgrammatically = true
        if popover.isShown { popover.performClose(nil) }
        return app
    }

    /// `openingSettings`: the settings window takes the focus, so it is not handed back.
    func close(openingSettings: Bool = false) {
        if openingSettings { settingsOpened = true }
        closedProgrammatically = true
        // `popoverDidClose` does the rest, also when a click outside closed it.
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        finishClose()
    }

    private func finishClose() {
        removeKeyMonitor()
        anchorWindow.orderOut(nil)
        // Only a click outside (the transient close) can be followed by the same
        // click reaching the icon; Esc, ⌘, or a choice close it ourselves.
        closedAt = closedProgrammatically ? .distantPast : Date()
        closedProgrammatically = false
        let app = previousApp
        previousApp = nil
        // Hand the focus back only while we still have it: a click into another
        // app already chose where the focus goes.
        guard !settingsOpened, NSApp.isActive, mayRestoreFocus(), let app, !app.isTerminated else { return }
        app.activate(options: [])
    }

    // MARK: Keys

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
            if flags == .command, let key = event.charactersIgnoringModifiers {
                if key == "," {
                    self.model.actions.openSettings(nil)
                    return nil
                }
                if key == "q" {
                    self.model.actions.quit()
                    return nil
                }
            }
            if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) {
                self.close()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
