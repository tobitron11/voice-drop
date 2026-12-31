import AppKit
import Carbon.HIToolbox
import Combine
import VoiceDropCore

/// Wires hotkey, recorder, HUD and inbox to the DropMachine and owns the
/// popover model.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private var machine = DropMachine()
    private let hotkeys = HotkeyCenter()
    /// Esc, only while a Quick Mode drop is running: once as it is, once with
    /// the modifiers of the hotkey (which are still held while you speak).
    private let escapeKeys = [HotkeyCenter(), HotkeyCenter()]
    private let recorder = Recorder()
    private let hud = HUDPanel()
    /// True while plain Esc is registered for the running drop (the pill shows its hint then).
    private var escapeRegistered = false
    private lazy var statusItemController = StatusItemController { [weak self] button in
        self?.popover.toggle(from: button)
    }
    private let defaults = UserDefaults.standard

    private var hotkey = Hotkey.default
    private var hotkeyRegistered = false
    private var hotkeySettingInvalid = false

    /// Last answer from Orca. nil until asked, or after it was unreachable.
    private var directory: OrcaDirectory?
    private var orcaReachable: Bool?
    private var loadingDirectory = false
    /// Last answer to `orca status`. nil until asked.
    private(set) var orcaStatus: OrcaStatus?
    private var orcaStatusGeneration = 0
    private var directoryGeneration = 0
    private var appliedDirectoryGeneration = 0
    var onOrcaStatusChanged: (() -> Void)?
    private var shownOrcaStatus: OrcaStatus?
    private var launchNoticePending = false
    private var settings: SettingsWindowController?

    // Speech engines
    private var localEngines: [String: LocalModelEngine] = [:]
    /// Models that failed to load, keyed by model and VAD path, so a moved or
    /// replaced file is tried again.
    private var failedModels: Set<String> = []
    /// Which engine instance may report a failure for a folder.
    private var engineTokens: [String: UUID] = [:]
    private var snapshotVersion = 0
    private var engineSnapshotAt: Date?
    private var snapshotModels: [InstalledModel] = []
    private var snapshotVAD: URL?
    private var snapshotOrca: OrcaVoiceSettings?
    private var snapshotRefreshing = false
    /// A pill to show as soon as the machine is idle (engine fallback).
    private var pendingEnginePill: String?
    private var settingsOpen = false
    private var queryObserver: AnyCancellable?

    enum Keys {
        static let hotkey = "hotkey"
        static let destination = "destination"
        static let destinationLabel = "destinationLabel"
        static let inputDeviceUID = AudioDeviceChoice.defaultsKey
        static let inputDeviceName = "inputDeviceName"
        static let language = SpeechLanguage.defaultsKey
        static let showMenuBarIcon = MenuBarIconSetting.defaultsKey
        static let speechEngine = EngineChoice.defaultsKey
        static let debugSpeech = "debugSpeech"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadHotkey()
        queryObserver = model.$destinationQuery.dropFirst().sink { [weak self] query in
            guard let self else { return }
            // `$destinationQuery` fires before the value is set: use the argument.
            self.model.destinations = DestinationList.make(directory: self.directory, query: query)
        }
        hotkeys.onPressed = { [weak self] in self?.dispatch(.pressed(at: ProcessInfo.processInfo.systemUptime)) }
        hotkeys.onReleased = { [weak self] in self?.dispatch(.released(at: ProcessInfo.processInfo.systemUptime)) }
        for center in escapeKeys {
            center.onPressed = { [weak self] in self?.dispatch(.cancelRequested) }
        }
        hotkeyRegistered = hotkeys.register(hotkey)

        recorder.onEvent = { [weak self] event in self?.dispatch(event) }
        recorder.onLevel = { [weak self] level in self?.hud.setLevel(level) }
        recorder.language = SpeechLanguage.from(stored: defaults.string(forKey: Keys.language))
        recorder.inputDeviceUID = defaults.string(forKey: Keys.inputDeviceUID)
        recorder.engine = { [weak self] in self?.currentEngine().engine ?? AppleEngine() }

        onOrcaStatusChanged = { [weak self] in
            guard let self else { return }
            self.updateStatusIcon()
            // Only redraw the window when what it shows has changed, so a
            // popup the user has open is not rebuilt for nothing.
            if self.orcaStatus != self.shownOrcaStatus {
                self.shownOrcaStatus = self.orcaStatus
                self.settings?.refresh()
            }
            self.refreshModel()
            self.showLaunchNoticeIfDue()
        }
        applyIconSetting()
        // The speech recognition prompt only when Apple's recognizer is the engine in use.
        if case .apple = currentEngine().resolution.engine {
            AppleEngine.requestMissingAccess()
        } else {
            AppleEngine.requestMissingAccess(includeSpeech: false)
        }
        launchNoticePending = true
        refreshOrcaStatus()
        preloadLocalEngine()
    }

    /// The one pill at launch when the icon is hidden and Orca is down. Waits
    /// for the first status answer, and never interrupts a drop in progress.
    private func showLaunchNoticeIfDue() {
        guard launchNoticePending, let status = orcaStatus else { return }
        guard let text = LaunchNotice.pill(status: status, iconShown: iconShown) else {
            launchNoticePending = false  // nothing to say
            return
        }
        guard case .idle = machine.state else { return }  // try again when idle
        launchNoticePending = false
        dispatch(.failed(text))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.cancel()
        normalMode?.shutdownSpeech()
        hotkeys.unregister()
        escapeKeys.forEach { $0.unregister() }
        // After the cancels above (they are queued first): the Metal backend
        // aborts if models are still alive at exit.
        localEngines.values.forEach { $0.shutdown() }
    }

    // MARK: State machine

    private func dispatch(_ event: DropMachine.Event) {
        let effects = machine.handle(event)
        updateEscapeKeys()
        hud.render(PillPresentation(kind: machine.hudKind, escAvailable: escapeRegistered))
        for effect in effects { run(effect) }
        updateEscapeKeys()
        if launchNoticePending { showLaunchNoticeIfDue() }
        refreshStatusState()
        if let text = pendingEnginePill, case .idle = machine.state {
            pendingEnginePill = nil
            // Only if Apple is still standing in for the failed model.
            if case .loadFailed? = currentEngine().problem { dispatch(.failed(text)) }
        }
    }

    /// Esc is ours only while a drop can still be cancelled (listening or
    /// transcribing), so other apps keep their Esc the rest of the time.
    private func updateEscapeKeys() {
        let wanted: Bool
        switch machine.state {
        case .listening, .transcribing: wanted = true
        default: wanted = false
        }
        guard wanted else {
            escapeKeys.forEach { $0.suspend() }
            escapeRegistered = false
            return
        }
        let escape = UInt32(kVK_Escape)
        escapeRegistered = escapeKeys[0].register(Hotkey(keyCode: escape, modifiers: 0, keyName: "escape"))
        // With the hotkey's modifiers, unless the hotkey itself is that combination
        // (Carbon allows one owner per combination).
        let withModifiers = Hotkey(keyCode: escape, modifiers: hotkey.modifiers, keyName: "escape")
        if hotkey.modifiers != 0, withModifiers != hotkey {
            escapeKeys[1].register(withModifiers)
        } else {
            escapeKeys[1].suspend()
        }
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
            send(text) { [weak self] result in
                switch result {
                case .success(let label): self?.dispatch(.sendSucceeded(label: label))
                case .failure(let failure):
                    self?.dispatch(.sendFailed(failure.message))
                    self?.refreshOrcaStatus()
                }
            }
        case .dismissAfter(let seconds, let token):
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                MainActor.assumeIsolated { self?.dispatch(.feedbackExpired(token: token)) }
            }
        case .openNormalMode:
            openNormalMode()
        case .panelHotkey(let down):
            normalMode?.hotkey(down: down)
        case .confirmHold(let seconds, let since):
            // Counted from the press, not from now.
            let remaining = max(0, since + seconds - ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                MainActor.assumeIsolated { self?.dispatch(.holdElapsed(since: since)) }
            }
        }
    }

    // MARK: Normal Mode

    private var normalMode: NormalModeController?
    /// The destination list popped up from the panel's chip, while it is open.
    private weak var chipMenu: NSMenu?

    private func openNormalMode() {
        guard normalMode == nil else { return }
        let controller = NormalModeController(hooks: .init(
            destinationLabel: { [weak self] in self?.currentResolution().destination.label ?? Destination.chiefOfStaff.label },
            showDestinations: { [weak self] view in self?.popUpDestinations(from: view) },
            language: { [weak self] in self?.recorder.language ?? .default },
            transparency: { [weak self] in self?.panelTransparency ?? 0 },
            engine: { [weak self] in self?.currentEngine().engine ?? AppleEngine() },
            deviceUID: { [weak self] in self?.recorder.inputDeviceUID },
            send: { [weak self] text, done in
                guard let self else { return }
                self.send(text) { result in
                    if case .failure = result { self.refreshOrcaStatus() }
                    done(result.mapError { NormalModeController.SendFailure(message: $0.message) })
                }
            },
            closed: { [weak self] label in
                guard let self else { return }
                self.normalMode = nil
                self.dispatch(.normalModeClosed(sentTo: label))
            },
            recordingChanged: { [weak self] recording in
                self?.panelRecording = recording
                self?.refreshStatusState()
            }))
        normalMode = controller
        controller.open()
        refreshDirectory()
    }

    private func popUpDestinations(from view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        fillSendToMenu(menu)
        chipMenu = menu
        refreshDirectory()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }

    // MARK: Sending

    private var storedDestination: Destination? {
        Destination.stored(
            address: defaults.string(forKey: Keys.destination),
            label: defaults.string(forKey: Keys.destinationLabel))
    }

    /// The Chief of Staff goes straight out. Any other destination is checked
    /// against Orca first: gone means Chief of Staff, Orca down means keep it.
    struct SendFailure: Error { let message: String }
    typealias SendDone = @MainActor (Result<String, SendFailure>) -> Void

    /// The Chief of Staff goes straight out. Any other destination is checked
    /// against Orca first: gone means Chief of Staff, Orca down means keep it.
    /// `done` gets the destination label, or a short German error.
    private func send(_ text: DropMachine.InboxText, done: @escaping SendDone) {
        guard let stored = storedDestination, !stored.isChiefOfStaff else {
            return deliver(text, to: .chiefOfStaff, done: done)
        }
        refreshDirectory { [weak self] in
            guard let self else { return }
            let resolution = DestinationChoice.resolve(stored: stored, directory: self.directory)
            if case .missing = resolution.notice { FileLog.error("stored destination gone, sent to Chief of Staff") }
            self.deliver(text, to: resolution.destination, done: done)
        }
    }

    private func deliver(_ text: DropMachine.InboxText, to destination: Destination, done: @escaping SendDone) {
        let path = InboxCommand.resolvePath(
            environment: ProcessInfo.processInfo.environment,
            defaultsValue: defaults.string(forKey: InboxCommand.defaultsKey),
            home: NSHomeDirectory())
        let command = InboxCommand(executablePath: path, text: text.value, destination: destination)
        let label = destination.label
        InboxRunner.run(command) { result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .success:
                        done(.success(label))
                    case .failure(let failure):
                        switch failure {
                        case .exit(let code, _): FileLog.error("inbox exited with an error", code: code)
                        case .notExecutable: FileLog.error("inbox not found or not executable")
                        case .launchFailed: FileLog.error("inbox could not be launched")
                        case .timedOut: FileLog.error("inbox timed out")
                        }
                        done(.failure(SendFailure(message: failure.hudMessage)))
                    }
                }
            }
        }
    }

    // MARK: Orca

    private var orcaPath: String {
        OrcaClient.resolvePath(
            environment: ProcessInfo.processInfo.environment,
            defaultsValue: defaults.string(forKey: OrcaClient.defaultsKey))
    }

    /// Asks Orca off the main thread (5 s timeout), then calls `done` on the main actor.
    private func refreshDirectory(_ done: (@MainActor () -> Void)? = nil) {
        loadingDirectory = true
        directoryGeneration += 1
        let generation = directoryGeneration
        OrcaClient.fetchDirectory(orcaPath: orcaPath) { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // An answer is applied unless a newer request has already
                    // been applied. A waiting send then resolves against the
                    // newest data we have, never against older data.
                    guard generation > self.appliedDirectoryGeneration else { done?(); return }
                    self.appliedDirectoryGeneration = generation
                    self.loadingDirectory = generation != self.directoryGeneration
                    let before = (self.directory, self.orcaReachable)
                    switch result {
                    case .success(let directory):
                        self.directory = directory
                        self.orcaReachable = true
                    case .failure:
                        self.directory = nil
                        self.orcaReachable = false
                    }
                    if let chipMenu = self.chipMenu { self.fillSendToMenu(chipMenu) }
                    self.normalMode?.destinationChanged()
                    // Redraw the window only on a real change, so an open popup survives.
                    if before.0 != self.directory || before.1 != self.orcaReachable { self.settings?.refresh() }
                    self.refreshModel()
                    done?()
                }
            }
        }
    }

    /// Asks `orca status` off the main thread. A slower, older answer never
    /// replaces a newer one.
    func refreshOrcaStatus(_ done: (@MainActor () -> Void)? = nil) {
        orcaStatusGeneration += 1
        let generation = orcaStatusGeneration
        OrcaClient.fetchStatus(orcaPath: orcaPath) { [weak self] status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, generation == self.orcaStatusGeneration else { return }
                    self.orcaStatus = status
                    self.onOrcaStatusChanged?()
                    done?()
                }
            }
        }
    }

    // MARK: Hotkey setting

    private func loadHotkey() {
        guard let spec = defaults.string(forKey: Keys.hotkey) else { return }
        do {
            hotkey = try Hotkey.parse(spec)
        } catch {
            FileLog.error("hotkey setting invalid, using ctrl+opt+space", error)
            hotkeySettingInvalid = true
        }
    }

    // MARK: Changing the hotkey

    private var hotkeyWindow: HotkeyRecorderWindow?

    /// Opens the recorder. The current hotkey is let go while it is open, so
    /// pressing it again can be recorded instead of starting a drop.
    private func changeHotkey() {
        if hotkeyWindow != nil { return }
        if case .listening = machine.state {
            dispatch(.released(at: ProcessInfo.processInfo.systemUptime))
        }
        hotkeys.suspend()

        let window = HotkeyRecorderWindow(current: hotkey)
        window.onApply = { [weak self] new in
            guard let self else { return nil }
            guard self.hotkeys.register(new) else {
                return "\(KeyboardLayout.display(new)) ist schon belegt. \(KeyboardLayout.display(self.hotkey)) bleibt."
            }
            self.hotkey = new
            self.updateEscapeKeys()  // its modifiers may have changed
            self.hotkeyRegistered = true
            self.hotkeySettingInvalid = false
            self.defaults.set(new.spec, forKey: Keys.hotkey)
            self.settings?.refresh()
            self.refreshModel()
            return nil
        }
        window.onClose = { [weak self] in
            guard let self else { return }
            // Cancelled, or the new one was taken: the old one comes back.
            if self.hotkeys.active == nil {
                self.hotkeyRegistered = self.hotkeys.register(self.hotkey)
            }
            self.hotkeyWindow = nil
            self.refreshModel()
            self.handFocusBack()
        }
        hotkeyWindow = window
        window.show()
    }

    // MARK: Status item and popover

    private var iconShown: Bool {
        MenuBarIconSetting.isShown(stored: defaults.object(forKey: Keys.showMenuBarIcon))
    }

    /// Creates or removes the status item to match the stored setting.
    private func applyIconSetting() {
        if iconShown {
            if statusItemController.button == nil { setUpStatusItem() }
        } else {
            popover.close()
            statusItemController.hide()
        }
    }

    private func setUpStatusItem() {
        statusItemController.show()
        updateStatusIcon()
    }

    /// The drop icon, with an amber badge while Orca can't be reached.
    private func updateStatusIcon() {
        refreshStatusState()
    }

    /// Audio is being captured by the panel (mic on, not paused, not push-to-talk idle).
    private var panelRecording = false

    /// Audio is being captured: a Quick Mode drop is listening, or the panel records.
    private var isRecording: Bool {
        if case .listening = machine.state { return true }
        return panelRecording
    }

    /// Recording while a drop is listening or the panel captures audio;
    /// otherwise the Orca-based state.
    private func refreshStatusState() {
        let notice = orcaStatus?.notice
        if isRecording {
            statusItemController.state = .recording
        } else {
            statusItemController.state = notice == nil ? .idle : .unreachable
        }
        statusItemController.toolTip = notice.map { "Voice Drop – \($0)" } ?? "Voice Drop"
        refreshModel()
    }

    private lazy var model = AppModel(actions: makeActions())
    private lazy var popover: PopoverController = {
        let controller = PopoverController(model: model)
        controller.onWillShow = { [weak self] in
            guard let self else { return }
            // Opening refreshes Orca, the destination list and the engines, as the old menu did.
            self.model.destinationQuery = ""
            _ = self.engineInputs(refresh: true)
            self.refreshModel()
            self.refreshDirectory()
            self.refreshOrcaStatus()
        }
        controller.mayRestoreFocus = { [weak self] in
            guard let self else { return true }
            return self.normalMode == nil && !self.settingsOpen && self.hotkeyWindow == nil
        }
        return controller
    }()

    private func makeActions() -> AppActions {
        AppActions(
            chooseDestination: { [weak self] in self?.store($0) },
            chooseEngine: { [weak self] in self?.applyEngine($0) },
            chooseLanguage: { [weak self] in self?.applyLanguage($0) },
            chooseMicrophone: { [weak self] uid in self?.applyMicrophone(uid: uid) },
            setPushToTalk: { [weak self] on in
                self?.defaults.set(on, forKey: PanelMic.defaultsKey)
                self?.refreshModel()
            },
            setTransparency: { [weak self] value in
                guard let self else { return }
                self.defaults.set(min(max(value, 0), PanelAppearance.maxTransparency), forKey: PanelAppearance.defaultsKey)
                self.refreshModel()
            },
            setIconShown: { [weak self] shown in
                guard let self else { return }
                self.defaults.set(shown, forKey: Keys.showMenuBarIcon)
                self.applyIconSetting()
                self.updateStatusIcon()
            },
            setDebugSpeech: { [weak self] on in
                self?.defaults.set(on, forKey: Keys.debugSpeech)
                self?.refreshModel()
            },
            changeHotkey: { [weak self] in self?.changeHotkey() },
            recheckOrca: { [weak self] in self?.refreshOrcaStatus() },
            openSettings: { [weak self] page in
                self?.popover.close(openingSettings: true)
                self?.showSettings(page: page)
            },
            permission: { [weak self] kind in self?.permissionClicked(kind) },
            revealLicenses: {
                guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Licenses"),
                      FileManager.default.fileExists(atPath: folder.path) else { return }
                NSWorkspace.shared.open(folder)
            },
            revealErrorLog: {
                if FileManager.default.fileExists(atPath: FileLog.url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([FileLog.url])
                } else {
                    NSWorkspace.shared.open(FileLog.url.deletingLastPathComponent())
                }
            },
            quit: { NSApp.terminate(nil) })
    }

    private var onDeviceCache: (at: Date, languages: Set<SpeechLanguage>)?

    /// Recomputes every value the popover and the settings window show from the
    /// current state. Cheap; call it wherever something they show has changed.
    func refreshModel() {
        func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
            if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
        }

        set(\.status, StatusSummary.make(orca: orcaStatus, recording: isRecording))
        set(\.orcaNotice, orcaStatus?.notice)
        set(\.hotkeyCaps, hotkey.keyCaps(keyLabel: KeyboardLayout.label(for: hotkey)))
        var notes: [String] = []
        if !hotkeyRegistered { notes.append("belegt, nicht aktiv") }
        if hotkeySettingInvalid { notes.append("Einstellung ungültig, Standard wird benutzt") }
        set(\.hotkeyNote, notes.isEmpty ? nil : notes.joined(separator: " · "))

        let resolution = currentResolution()
        set(\.destinations, DestinationList.make(directory: directory, query: model.destinationQuery))
        set(\.currentDestination, resolution.destination)
        if case .missing(let label)? = resolution.notice {
            set(\.destinationNotice, "„\(label)“ gibt es nicht mehr – sende an Chief of Staff")
        } else {
            set(\.destinationNotice, nil)
        }

        let inputs = engineInputs()
        let loaded = Set(localEngines.filter { $0.value.isLoaded }.keys)
        var failed = Set<String>()
        if let vad = inputs.vad {
            failed = Set(inputs.models.filter { failedModels.contains($0.fileURL.path + "|" + vad.path) }.map(\.folderName))
        }
        set(\.engineRows, EngineRow.rows(choice: engineChoice, installed: inputs.models, orca: inputs.orca, loaded: loaded, failed: failed))
        set(\.engineNote, engineNote())

        set(\.language, recorder.language)
        if onDeviceCache == nil || Date().timeIntervalSince(onDeviceCache!.at) > 10 {
            onDeviceCache = (Date(), Set(SpeechLanguage.allCases.filter { Recorder.onDeviceAvailable($0) }))
        }
        set(\.onDeviceLanguages, onDeviceCache?.languages ?? [])

        let devices = AudioDevices.inputs()
        let storedUID = defaults.string(forKey: Keys.inputDeviceUID)
        let choice = AudioDeviceChoice.resolve(storedUID: storedUID, available: devices)
        set(\.microphones, devices)
        set(\.microphoneUID, choice.device?.uid)
        if choice.storedDeviceMissing {
            let name = defaults.string(forKey: Keys.inputDeviceName) ?? "Gewähltes Mikrofon"
            set(\.microphoneNote, "\(name) nicht verbunden – Systemstandard")
        } else {
            set(\.microphoneNote, nil)
        }

        set(\.pushToTalk, !PanelMic.initialLocked(pushToTalk: defaults.object(forKey: PanelMic.defaultsKey)))
        set(\.transparency, panelTransparency)
        set(\.iconShown, iconShown)
        set(\.permissions, permissionRows.map { row in
            PermissionRow(
                kind: row.kind, title: row.name,
                detail: row.kind == .speech ? "Nur für Apples Erkennung nötig" : nil,
                allowed: row.access == .allowed,
                actionTitle: { switch row.access { case .allowed: nil; case .notAsked: "Erlauben"; case .denied: "Öffnen…" } }())
        })
        set(\.debugSpeech, defaults.bool(forKey: Keys.debugSpeech))
    }

    // MARK: Settings window

    private var panelTransparency: Double {
        PanelAppearance.transparency(stored: defaults.object(forKey: PanelAppearance.defaultsKey))
    }

    private func showSettings(page: SettingsPage? = nil) {
        settingsOpen = true
        if let page { model.page = page }
        if settings == nil {
            settings = SettingsWindowController(hooks: settingsHooks())
        }
        refreshDirectory()
        refreshOrcaStatus()
        settings?.show()
    }

    private func settingsHooks() -> SettingsWindowController.Hooks {
        .init(
            orcaNotice: { [weak self] in self?.orcaStatus?.notice },
            recheckOrca: { [weak self] in self?.refreshOrcaStatus() },
            changeHotkey: { [weak self] in self?.changeHotkey() },
            hotkeyText: { [weak self] in
                guard let self else { return "" }
                let shown = KeyboardLayout.display(self.hotkey)
                return self.hotkeyRegistered ? shown : "\(shown) (belegt, nicht aktiv)"
            },
            destinationMenu: { [weak self] in
                let menu = NSMenu()
                menu.autoenablesItems = false
                self?.fillSendToMenu(menu)
                return menu
            },
            microphoneMenu: { [weak self] in self?.microphoneMenu() ?? NSMenu() },
            languageMenu: { [weak self] in self?.languageMenu() ?? NSMenu() },
            engineMenu: { [weak self] in self?.engineMenu() ?? NSMenu() },
            engineNote: { [weak self] in self?.engineNote() },
            permissions: { [weak self] in
                (self?.permissionRows ?? []).map { row in
                    let state: String
                    switch row.access {
                    case .allowed: state = "erlaubt"
                    case .denied: state = "abgelehnt"
                    case .notAsked: state = "noch nicht gefragt"
                    }
                    return (name: row.name, state: state, actionable: row.access != .allowed)
                }
            },
            permissionClicked: { [weak self] index in
                guard let self, self.permissionRows.indices.contains(index) else { return }
                self.permissionClicked(self.permissionRows[index].kind)
            },
            panelTransparency: { [weak self] in self?.panelTransparency ?? 0 },
            setPanelTransparency: { [weak self] value in
                self?.defaults.set(min(max(value, 0), PanelAppearance.maxTransparency), forKey: PanelAppearance.defaultsKey)
            },
            iconShown: { [weak self] in self?.iconShown ?? true },
            setIconShown: { [weak self] shown in
                guard let self else { return }
                self.defaults.set(shown, forKey: Keys.showMenuBarIcon)
                self.applyIconSetting()
                self.updateStatusIcon()
            },
            quit: { NSApp.terminate(nil) },
            closed: { [weak self] in
                guard let self else { return }
                self.settingsOpen = false
                self.handFocusBack()
            })
    }

    private var permissionRows: [(kind: PermissionRow.Kind, name: String, access: Recorder.Access, pane: String)] {
        [(.microphone, "Mikrofon", Recorder.microphoneAccess, "Privacy_Microphone"),
         (.speech, "Spracherkennung", Recorder.speechAccess, "Privacy_SpeechRecognition")]
    }

    /// The button of a permission row: ask, or open the privacy pane when it was denied.
    private func permissionClicked(_ kind: PermissionRow.Kind) {
        guard let row = permissionRows.first(where: { $0.kind == kind }) else { return }
        switch row.access {
        case .allowed: break
        case .notAsked:
            if kind == .microphone { AppleEngine.requestMicrophoneAccess() } else { AppleEngine.requestSpeechAccess() }
        case .denied: openPrivacyPane(row.pane)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.refreshModel() }
        }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Send to

    /// The destination drops go to now, by the last thing Orca said.
    private func currentResolution() -> DestinationChoice.Resolution {
        let stored = storedDestination ?? .chiefOfStaff
        if let directory {
            return DestinationChoice.resolve(stored: stored, directory: directory)
        }
        return .init(destination: stored, notice: orcaReachable == false ? .orcaUnreachable : nil)
    }

    /// The destination list for the panel's chip (and the old settings window).
    private func fillSendToMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let resolution = currentResolution()
        let current = resolution.destination

        switch resolution.notice {
        case .orcaUnreachable?:
            menu.addItem(info("Orca läuft nicht"))
        case .missing(let label)?:
            menu.addItem(info("„\(label)“ gibt es nicht mehr – sende an Chief of Staff"))
        case nil where directory == nil:
            menu.addItem(info(loadingDirectory ? "Lade…" : "Noch nicht geladen"))
        case nil:
            break
        }

        var bots = directory?.bots ?? []
        if !bots.contains(where: \.isChiefOfStaff) { bots.insert(.chiefOfStaff, at: 0) }
        for bot in bots {
            let title = "bot:\(bot.label)" + (bot.detail.map { " (\($0))" } ?? "")
            menu.addItem(destinationItem(bot, title: title, checked: bot.address == current.address))
        }

        let leads = directory?.projectLeads ?? []
        let known = Set(bots.map(\.address) + leads.map(\.address))
        if !leads.isEmpty || !known.contains(current.address) { menu.addItem(.separator()) }
        for lead in leads {
            menu.addItem(destinationItem(lead, title: lead.label, checked: lead.address == current.address))
        }
        // A chosen chat that isn't a Project Lead (or isn't loaded) still shows as the current choice.
        if !known.contains(current.address) {
            menu.addItem(destinationItem(current, title: current.label, checked: true))
        }

        menu.addItem(.separator())
        let other = NSMenuItem(title: "Weitere…", action: #selector(showMoreChats(_:)), keyEquivalent: "")
        other.target = self
        menu.addItem(other)
    }

    private func destinationItem(_ destination: Destination, title: String, checked: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chooseDestination(_:)), keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        item.representedObject = DestinationBox(destination)
        return item
    }

    @objc private func chooseDestination(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? DestinationBox else { return }
        store(box.destination)
    }

    private func store(_ destination: Destination) {
        defaults.set(destination.address, forKey: Keys.destination)
        defaults.set(destination.label, forKey: Keys.destinationLabel)
        normalMode?.destinationChanged()
        settings?.refresh()
        refreshModel()
    }

    /// After a window of ours had to take focus: give it back, unless the
    /// panel is open (it keeps the focus and returns it when it closes).
    private func handFocusBack() {
        if normalMode == nil, !settingsOpen, hotkeyWindow == nil { NSApp.hide(nil) }
    }

    /// "Weitere…" in the destination menu: the Settings page "Senden an" lists every chat.
    @objc private func showMoreChats(_ sender: NSMenuItem) { showSettings(page: .destinations) }

    // MARK: Speech engine

    private var engineChoice: EngineChoice {
        EngineChoice(stored: defaults.string(forKey: Keys.speechEngine))
    }

    private typealias EngineInputs = (models: [InstalledModel], vad: URL?, orca: OrcaVoiceSettings?)

    /// Reads the files. Off the main thread when it can be; a few ms of disk work.
    private nonisolated static func readEngineInputs() -> EngineInputs {
        let orca = OrcaVoiceSettings.read()
        let folder = orca?.modelsDir.map { URL(fileURLWithPath: $0) }
            ?? OrcaVoiceSettings.defaultModelsFolder(home: FileManager.default.homeDirectoryForCurrentUser)
        return (ModelDiscovery.installed(in: folder), ModelDiscovery.vadModel(in: folder), orca)
    }

    private func store(_ inputs: EngineInputs) {
        snapshotVersion += 1
        snapshotModels = inputs.models
        snapshotVAD = inputs.vad
        snapshotOrca = inputs.orca
        engineSnapshotAt = Date()
    }

    /// Models, the VAD model and Orca's setting. The first call and `refresh`
    /// read synchronously (opening the settings window, the first recording);
    /// otherwise the last answer is returned at once and a stale one is
    /// refreshed in the background, so a recording never waits for the disk.
    private func engineInputs(refresh: Bool = false) -> EngineInputs {
        if refresh || engineSnapshotAt == nil {
            store(Self.readEngineInputs())
        } else if let at = engineSnapshotAt, Date().timeIntervalSince(at) > 10, !snapshotRefreshing {
            snapshotRefreshing = true
            let startedAt = snapshotVersion
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let inputs = Self.readEngineInputs()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        // A newer synchronous read wins over this older one.
                        if self.snapshotVersion == startedAt { self.store(inputs) }
                        self.snapshotRefreshing = false
                    }
                }
            }
        }
        return (snapshotModels, snapshotVAD, snapshotOrca)
    }

    /// Why the stored choice is not in use. Shown in the settings window.
    private enum EngineProblem {
        case notice(EngineNotice)
        case noVAD
        case loadFailed(String)
    }

    /// The engine for the next recording, and the resolution behind it.
    private func currentEngine() -> (engine: SpeechEngine, resolution: EngineResolution, problem: EngineProblem?) {
        // Apple needs nothing from the disk.
        if engineChoice == .apple { return (AppleEngine(), EngineResolution(engine: .apple, notice: nil), nil) }
        let inputs = engineInputs()
        let resolution = EngineChoice.resolve(engineChoice, installed: inputs.models, orca: inputs.orca)
        guard case .local(let model) = resolution.engine else {
            return (AppleEngine(), resolution, resolution.notice.map(EngineProblem.notice))
        }
        guard let vad = inputs.vad else {
            return (AppleEngine(), EngineResolution(engine: .apple, notice: resolution.notice), .noVAD)
        }
        let failureKey = model.fileURL.path + "|" + vad.path
        if failedModels.contains(failureKey) {
            return (AppleEngine(), EngineResolution(engine: .apple, notice: resolution.notice), .loadFailed(model.displayName))
        }
        let engine: LocalModelEngine
        if let existing = localEngines[model.folderName], existing.modelURL == model.fileURL, existing.vadURL == vad {
            engine = existing
        } else {
            engine = LocalModelEngine(model: model, vadModel: vad)
            let token = UUID()
            engineTokens[model.folderName] = token
            engine.onProblem = { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // A replaced engine's late failure says nothing about its successor.
                        guard let self, self.engineTokens[model.folderName] == token else { return }
                        self.localEngineFailed(failureKey)
                    }
                }
            }
            // The replaced engine is only dropped: requests still running on it
            // finish, and it frees its models when the last one is gone.
            localEngines[model.folderName] = engine
        }
        return (engine, resolution, nil)
    }

    /// The model would not load: Apple takes over until the model is chosen again.
    private func localEngineFailed(_ key: String) {
        failedModels.insert(key)
        settings?.refresh()
        refreshModel()
        // Shown now if idle, else right after the current drop or panel ends.
        pendingEnginePill = "Modell nicht geladen – Apple"
        if case .idle = machine.state {
            pendingEnginePill = nil
            dispatch(.failed("Modell nicht geladen – Apple"))
        }
    }

    /// Loads the chosen local model in the background, if one is chosen.
    private func preloadLocalEngine() {
        guard engineChoice != .apple, let engine = currentEngine().engine as? LocalModelEngine else { return }
        engine.preload()
    }

    private func engineNote() -> String? {
        switch currentEngine().problem {
        case nil: return nil
        case .notice(.modelMissing(let name))?: return "Gewähltes Modell „\(name)“ nicht gefunden – Apple wird benutzt."
        case .notice(.orcaSettingsUnreadable)?: return "Orcas Einstellung ist nicht lesbar – Apple wird benutzt."
        case .notice(.orcaModelNotInstalled(let name))?: return "Orcas Modell „\(name)“ ist nicht installiert – Apple wird benutzt."
        case .noVAD?: return "Das Silero-VAD-Modell fehlt in Orcas Modellordner – Apple wird benutzt."
        case .loadFailed(let name)?: return "„\(name)“ ließ sich nicht laden – Apple wird benutzt."
        }
    }

    private func engineMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let inputs = engineInputs(refresh: true)
        let choice = engineChoice

        func add(_ title: String, _ value: EngineChoice, checked: Bool) {
            let item = NSMenuItem(title: title, action: #selector(chooseEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value.stored
            item.state = checked ? .on : .off
            menu.addItem(item)
        }

        add("Apple (auf dem Gerät)", .apple, checked: choice == .apple)
        if let orca = inputs.orca, let model = inputs.models.first(where: { $0.folderName == orca.sttModel }) {
            add("Wie Orca: \(model.displayName)", .orca, checked: choice == .orca)
        }
        if !inputs.models.isEmpty { menu.addItem(.separator()) }
        for model in inputs.models {
            add(model.displayName, .model(folder: model.folderName), checked: choice == .model(folder: model.folderName))
        }
        return menu
    }

    @objc private func chooseEngine(_ sender: NSMenuItem) {
        applyEngine(EngineChoice(stored: sender.representedObject as? String))
    }

    private func applyEngine(_ choice: EngineChoice) {
        defaults.set(choice.stored, forKey: Keys.speechEngine)
        // Choosing a model again gives a model that failed to load another try,
        // with a fresh engine (a fresh once-only failure report).
        failedModels.removeAll()
        pendingEnginePill = nil
        _ = engineInputs(refresh: true)
        localEngines.removeAll()  // dropped, not shut down: a running request keeps its engine
        // The speech prompt, if Apple is now the engine and nothing was asked yet.
        if case .apple = currentEngine().resolution.engine { AppleEngine.requestSpeechAccess() }
        preloadLocalEngine()
        settings?.refresh()
        refreshModel()
    }

    // MARK: Microphone

    private func microphoneMenu() -> NSMenu {
        let devices = AudioDevices.inputs()
        let storedUID = defaults.string(forKey: Keys.inputDeviceUID)
        let choice = AudioDeviceChoice.resolve(storedUID: storedUID, available: devices)

        let submenu = NSMenu()
        submenu.autoenablesItems = false
        if choice.storedDeviceMissing {
            let name = defaults.string(forKey: Keys.inputDeviceName) ?? "Chosen microphone"
            submenu.addItem(info("\(name) not connected – using system default"))
            submenu.addItem(.separator())
        }
        let systemDefault = NSMenuItem(title: "System default", action: #selector(chooseDevice(_:)), keyEquivalent: "")
        systemDefault.target = self
        systemDefault.state = choice.device == nil ? .on : .off
        submenu.addItem(systemDefault)
        submenu.addItem(.separator())
        for device in devices {
            let item = NSMenuItem(title: device.name, action: #selector(chooseDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [device.uid, device.name]
            item.state = choice.device?.uid == device.uid ? .on : .off
            submenu.addItem(item)
        }

        return submenu
    }

    @objc private func chooseDevice(_ sender: NSMenuItem) {
        if let pair = sender.representedObject as? [String], pair.count == 2 {
            applyMicrophone(uid: pair[0], name: pair[1])
        } else {
            applyMicrophone(uid: nil)
        }
    }

    /// nil = system default. The name is looked up when only the UID is given.
    private func applyMicrophone(uid: String?, name: String? = nil) {
        if let uid {
            let deviceName = name ?? AudioDevices.inputs().first(where: { $0.uid == uid })?.name ?? uid
            defaults.set(uid, forKey: Keys.inputDeviceUID)
            defaults.set(deviceName, forKey: Keys.inputDeviceName)
            recorder.inputDeviceUID = uid
        } else {
            defaults.removeObject(forKey: Keys.inputDeviceUID)
            defaults.removeObject(forKey: Keys.inputDeviceName)
            recorder.inputDeviceUID = nil
        }
        refreshModel()
    }

    // MARK: Language

    private func languageMenu() -> NSMenu {
        let current = recorder.language
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for language in SpeechLanguage.allCases {
            let onDevice = Recorder.onDeviceAvailable(language)
            let title = language.menuTitle + (onDevice ? "" : " – no on-device model")
            let item = NSMenuItem(title: title, action: #selector(chooseLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = language == current ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        applyLanguage(SpeechLanguage.from(stored: sender.representedObject as? String))
    }

    private func applyLanguage(_ language: SpeechLanguage) {
        defaults.set(language.rawValue, forKey: Keys.language)
        recorder.language = language
        refreshModel()
    }

    // MARK: Helpers

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}

/// Lets a Destination ride in NSMenuItem.representedObject.
final class DestinationBox: NSObject {
    let destination: Destination
    init(_ destination: Destination) { self.destination = destination }
}
