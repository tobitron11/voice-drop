import AppKit

// A menu-bar agent: no Dock icon, no main window. LSUIElement in Info.plist
// does the same for the bundle; the activation policy covers `swift run`.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = AppController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) {
        app.run()
    }
}
