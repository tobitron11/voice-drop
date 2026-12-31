import AppKit
import VoiceDropCore

/// Wires hotkey, recorder, HUD and inbox to the DropMachine and owns the
/// status item menu.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var machine = DropMachine()
    private let hotkeys = HotkeyCenter()
    private let recorder = Recorder()
    private let hud = HUDPanel()
    private var statusItem: NSStatusItem?

    private var hotkey = Hotkey.default
    private var hotkeyRegistered = false
    private var hotkeySettingInvalid = false

    static let hotkeyDefaultsKey = "hotkey"

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadHotkey()
        hotkeys.onPressed = { [weak self] in self?.dispatch(.pressed(at: ProcessInfo.processInfo.systemUptime)) }
        hotkeys.onReleased = { [weak self] in self?.dispatch(.released(at: ProcessInfo.processInfo.systemUptime)) }
        hotkeyRegistered = hotkeys.register(hotkey)

        recorder.onEvent = { [weak self] event in self?.dispatch(event) }
        recorder.onLevel = { [weak self] level in self?.hud.setLevel(level) }

        setUpStatusItem()
        Recorder.requestMissingAccess()
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.cancel()
        hotkeys.unregister()
    }

    // MARK: State machine

    private func dispatch(_ event: DropMachine.Event) {
        let effects = machine.handle(event)
        hud.render(machine.hud)
        for effect in effects { run(effect) }
    }

    private func run(_ effect: DropMachine.Effect) {
        switch effect {
        case .startRecording:
            recorder.start()
        case .cancelRecording:
            recorder.cancel()
        case .finishRecording:
            recorder.finish()
        case .send(let text):
            send(text)
        case .dismissAfter(let seconds, let token):
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                MainActor.assumeIsolated { self?.dispatch(.feedbackExpired(token: token)) }
            }
        }
    }

    private func send(_ text: DropMachine.InboxText) {
        let path = InboxCommand.resolvePath(
            environment: ProcessInfo.processInfo.environment,
            defaultsValue: UserDefaults.standard.string(forKey: InboxCommand.defaultsKey),
            home: NSHomeDirectory())
        InboxRunner.run(InboxCommand(executablePath: path, text: text.value)) { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .success:
                        self?.dispatch(.sendSucceeded)
                    case .failure(let failure):
                        switch failure {
                        case .exit(let code): FileLog.error("inbox exited with an error", code: code)
                        case .notExecutable: FileLog.error("inbox not found or not executable")
                        case .launchFailed: FileLog.error("inbox could not be launched")
                        case .timedOut: FileLog.error("inbox timed out")
                        }
                        self?.dispatch(.sendFailed(failure.hudMessage))
                    }
                }
            }
        }
    }

    // MARK: Hotkey setting

    private func loadHotkey() {
        guard let spec = UserDefaults.standard.string(forKey: Self.hotkeyDefaultsKey) else { return }
        do {
            hotkey = try Hotkey.parse(spec)
        } catch {
            FileLog.error("hotkey setting invalid, using ctrl+opt+space", error)
            hotkeySettingInvalid = true
        }
    }

    // MARK: Menu

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Voice Drop")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Voice Drop"
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        rebuildMenu(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        var hotkeyTitle = "Hotkey: \(hotkey.display) (hold to talk)"
        if !hotkeyRegistered { hotkeyTitle = "Hotkey: \(hotkey.display) (taken, not active)" }
        menu.addItem(info(hotkeyTitle))
        if hotkeySettingInvalid { menu.addItem(info("Hotkey setting invalid, using default")) }
        menu.addItem(.separator())

        menu.addItem(permission("Microphone", Recorder.microphoneAccess, pane: "Privacy_Microphone"))
        menu.addItem(permission("Speech Recognition", Recorder.speechAccess, pane: "Privacy_SpeechRecognition"))
        menu.addItem(info("On-device de-DE: " + (Recorder.onDeviceAvailable ? "available" : "not available")))
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// A permission line. When access is missing, clicking it opens the
    /// matching pane in System Settings.
    private func permission(_ name: String, _ access: Recorder.Access, pane: String) -> NSMenuItem {
        let state: String
        switch access {
        case .allowed: state = "allowed"
        case .denied: state = "denied – click to open Settings"
        case .notAsked: state = "not asked yet – click to ask"
        }
        let item = NSMenuItem(title: "\(name): \(state)", action: nil, keyEquivalent: "")
        if access == .allowed {
            item.isEnabled = false
        } else {
            item.action = #selector(openPrivacyPane(_:))
            item.target = self
            item.representedObject = access == .notAsked ? nil : pane
        }
        return item
    }

    @objc private func openPrivacyPane(_ sender: NSMenuItem) {
        guard let pane = sender.representedObject as? String else {
            Recorder.requestMissingAccess()
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
