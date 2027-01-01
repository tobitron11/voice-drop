import AppKit
import ServiceManagement
import Carbon.HIToolbox
import Combine
import VoiceDropCore

/// Wires hotkey, recorder, HUD and sending to Orca to the DropMachine and owns the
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
    private var launchNoticePending = false
    /// True until the first Orca status answer after launch.
    private var launchRequirementsPending = false
    private lazy var settings: SettingsWindowHost = {
        let host = SettingsWindowHost(model: model)
        host.onClose = { [weak self] in
            guard let self else { return }
            self.stopHotkeyRecording()
            self.settingsOpen = false
            self.handFocusBack()
        }
        // Recording a hotkey only while the window has the keyboard.
        // Back from System Settings: login item approval or permissions may have changed.
        host.onBecomeKey = { [weak self] in self?.refreshModel() }
        host.onResignKey = { [weak self] in
            guard let self, self.hotkeyMonitor != nil else { return }
            self.stopHotkeyRecording()
        }
        return host
    }()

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
    /// A "model not loaded" pill to show once the machine is idle. Worded when shown,
    /// so a language switch in between is respected.
    private var pendingEnginePill = false
    private var settingsOpen = false
    private var pageObserver: AnyCancellable?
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
        static let appLanguage = AppLanguage.defaultsKey
        static let debugSpeech = "debugSpeech"
        /// Set once the settings window was opened because Orca was missing at launch.
        static let requirementsShown = "requirementsShown"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ScreenshotCapture.removeLeftovers()
        Localization.apply(AppLanguage.from(stored: defaults.string(forKey: Keys.appLanguage)))
        loadHotkey()
        queryObserver = model.$destinationQuery.dropFirst().sink { [weak self] query in
            guard let self else { return }
            // `$destinationQuery` fires before the value is set: use the argument.
            self.model.destinations = DestinationList.make(directory: self.directory, query: query, favorites: self.favorites)
        }
        // Leaving the Allgemein page ends a hotkey recording there.
        pageObserver = model.$page.dropFirst().sink { [weak self] page in
            guard let self, page != .general, self.hotkeyMonitor != nil else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.stopHotkeyRecording() } }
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
            self.refreshModel()
            self.showLaunchNoticeIfDue()
            self.showRequirementsIfOrcaMissing()
        }
        applyIconSetting()
        // The speech recognition prompt only when Apple's recognizer is the engine in use.
        if case .apple = currentEngine().resolution.engine {
            AppleEngine.requestMissingAccess()
        } else {
            AppleEngine.requestMissingAccess(includeSpeech: false)
        }
        launchNoticePending = true
        launchRequirementsPending = true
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
        if pendingEnginePill, case .idle = machine.state {
            pendingEnginePill = false
            // Only if Apple is still standing in for the failed model.
            if case .loadFailed? = currentEngine().problem { dispatch(.failed(L10n.t("Modell nicht geladen – Apple"))) }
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
            let clipboardAtStart = NSPasteboard.general.changeCount
            send(text) { [weak self] result in
                switch result {
                case .success(let label): self?.dispatch(.sendSucceeded(label: label))
                case .failure(let failure):
                    // Quick Mode has nowhere to keep the text: the clipboard does, so
                    // nothing is lost. Not if you copied something since: that stays.
                    let pasteboard = NSPasteboard.general
                    var copied = false
                    if pasteboard.changeCount == clipboardAtStart {
                        pasteboard.clearContents()
                        copied = pasteboard.setString(text.value, forType: .string)
                    }
                    self?.dispatch(.sendFailed(copied ? L10n.t("%@ – Text in der Zwischenablage", failure.message) : failure.message))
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
        case .chime(let chime):
            playChime(chime)
        case .confirmHold(let seconds, let since):
            // Counted from the press, not from now.
            let remaining = max(0, since + seconds - ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                MainActor.assumeIsolated { self?.dispatch(.holdElapsed(since: since)) }
            }
        }
    }

    // MARK: Tones

    private let chimes = ChimePlayer()
    /// The start tone of the current drop really played, so the end tone may answer it
    /// (not when tones were turned on mid-drop, or the start sound failed).
    private var startChimePlayed = false

    private func playChime(_ chime: DropMachine.Chime) {
        let enabled = ChimeSettings.isEnabled(stored: defaults.object(forKey: ChimeSettings.enabledKey))
        switch chime {
        case .start:
            startChimePlayed = enabled && playChimeSound(.start)
        case .end:
            if startChimePlayed, enabled { playChimeSound(.end) }
            startChimePlayed = false
        }
    }

    /// Plays a tone regardless of the on/off setting (the settings' preview). False if it could not play.
    @discardableResult
    private func playChimeSound(_ chime: DropMachine.Chime) -> Bool {
        let name = chime == .start
            ? ChimeSettings.startSound(stored: defaults.object(forKey: ChimeSettings.startSoundKey))
            : ChimeSettings.endSound(stored: defaults.object(forKey: ChimeSettings.endSoundKey))
        return chimes.play(name, volume: ChimeSettings.volume(stored: defaults.object(forKey: ChimeSettings.volumeKey)))
    }

    // MARK: Normal Mode

    private var normalMode: NormalModeController?
    /// The destination list popped up from the panel's chip, while it is open.
    private weak var chipMenu: NSMenu?

    private func openNormalMode() {
        guard normalMode == nil else { return }
        let controller = NormalModeController(hooks: .init(
            destinationLabel: { [weak self] in self?.currentResolution().destination?.label ?? L10n.t("Empfänger wählen") },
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
            },
            preferencesChanged: { [weak self] in self?.refreshModel() }))
        normalMode = controller
        // Opened while the popover is up: the popover had the focus on loan.
        let returnTo = popover.isShown ? popover.closeHandingOverFocus() : nil
        controller.open(returningTo: returnTo)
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

    struct SendFailure: Error { let message: String }
    typealias SendDone = @MainActor (Result<String, SendFailure>) -> Void

    /// The destination is checked against Orca first. Nothing chosen, or the
    /// choice gone, means nothing is sent: there is no default to fall back on.
    /// Orca down means keep the choice and try. `done` gets the destination
    /// label, or a short German error.
    private func send(_ text: DropMachine.InboxText, done: @escaping SendDone) {
        guard let stored = storedDestination else {
            FileLog.error("not sent: no destination chosen")
            return done(.failure(SendFailure(message: L10n.t("Kein Empfänger gewählt"))))
        }
        refreshDirectory { [weak self] in
            guard let self else { return }
            let resolution = DestinationChoice.resolve(stored: stored, directory: self.directory)
            guard let destination = resolution.destination else {
                FileLog.error("not sent: stored destination gone")
                return done(.failure(SendFailure(message: L10n.t("Empfänger gibt es nicht mehr"))))
            }
            self.deliver(text, to: destination, done: done)
        }
    }

    /// Straight into the chat with `orca agent send`, the text as it is. One
    /// log line per send says where it went and how; never the text.
    private func deliver(_ text: DropMachine.InboxText, to destination: Destination, done: @escaping SendDone) {
        let label = destination.label
        let started = ProcessInfo.processInfo.systemUptime
        OrcaSender.send(text.value, to: destination, orcaPath: orcaPath) { result in
            let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    FileLog.record(OrcaSender.logLine(destination: destination, result: result, milliseconds: ms))
                    switch result {
                    case .success: done(.success(label))
                    case .failure(let failure): done(.failure(SendFailure(message: failure.message)))
                    }
                }
            }
        }
    }

    // MARK: Orca

    /// When the first check after launch finds no Orca at the default path, the
    /// settings window opens on "Allgemein", where "Voraussetzungen" says what
    /// to install. Only once ever, and never for a path set by hand (that is a
    /// wrong path, not a new user) or in the middle of a drop.
    private func showRequirementsIfOrcaMissing() {
        guard launchRequirementsPending, let status = orcaStatus else { return }
        launchRequirementsPending = false
        guard status == .notFound, customOrcaPath == nil,
              !defaults.bool(forKey: Keys.requirementsShown),
              case .idle = machine.state else { return }
        defaults.set(true, forKey: Keys.requirementsShown)
        showSettings(page: .general)
    }

    /// The Orca CLI path when it was set by hand, nil for the default.
    private var customOrcaPath: String? {
        let path = orcaPath
        return path == OrcaClient.defaultPath ? nil : path
    }

    /// Download, start or bring forward Orca. After a start, Orca is asked again
    /// a few times, since its runtime takes a moment to answer.
    private func performRequirement(_ action: Requirement.Action) {
        if action == .downloadOrca {
            NSWorkspace.shared.open(ExternalLink.orcaDownload.url)
            return
        }
        guard let app = OrcaApp.bundleURL(cliPath: orcaPath)
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: OrcaApp.bundleIdentifier) else {
            NSWorkspace.shared.open(ExternalLink.orcaDownload.url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
            if let error { FileLog.error("Could not open Orca", error) }
        }
        // "Orca öffnen" may start it too: check again unless it already runs.
        guard orcaStatus != .running else { return }
        for delay in [3.0, 8.0, 15.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.orcaStatus != .running else { return }
                    self.refreshOrcaStatus()
                }
            }
        }
    }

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
                    let cameUp = self.orcaStatus != nil && self.orcaStatus != .running && status == .running
                    self.orcaStatus = status
                    // Orca just started: its bots and chats are there now.
                    if cameUp { self.refreshDirectory() }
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

    /// Watches the keyboard of the settings window while a new hotkey is recorded.
    private var hotkeyMonitor: Any?

    /// Records the next key combination right in the settings window. The
    /// current hotkey is let go meanwhile, so pressing it again is recorded
    /// instead of starting a drop. A valid, free combination applies at once.
    private func startHotkeyRecording() {
        guard hotkeyMonitor == nil else { return }
        // Not during a drop or with the panel open: the hotkey is in use there
        // (push-to-talk, Esc to cancel), and letting it go would end or send it.
        var busy = normalMode != nil
        switch machine.state {
        case .idle, .done: break
        default: busy = true
        }
        guard !busy else {
            model.hotkeyNote = L10n.t("Erst die laufende Aufnahme beenden, dann ändern")
            return
        }
        hotkeys.suspend()
        model.hotkeyRecording = true
        model.hotkeyPreviewCaps = []
        model.hotkeyRecordingHint = L10n.t("Neue Kombination drücken · Esc bricht ab")
        model.hotkeyRecordingIsError = false
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handleHotkeyRecording(event) } ? nil : event
        }
        // The window may have lost the keyboard in the meantime: then don't record.
        if !settings.isKey { stopHotkeyRecording() }
    }

    /// True when the event was used up.
    private func handleHotkeyRecording(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .flagsChanged {
            // Show the modifiers as they are held.
            let carbon = HotkeyCapture.carbonModifiers(fromCocoa: UInt(flags.rawValue))
            model.hotkeyPreviewCaps = Hotkey(keyCode: 0, modifiers: carbon, keyName: "").keyCaps(keyLabel: nil).filter { !$0.isEmpty }
            return false
        }
        // A held key repeating is not a new choice.
        if event.isARepeat { return true }
        let plain = flags.intersection([.command, .control, .option, .shift]).isEmpty
        if plain && event.keyCode == UInt16(kVK_Escape) {
            stopHotkeyRecording()
            return true
        }
        // ⌘Q and ⌘W keep their meaning (quit, close): stop recording, let them through.
        if flags.intersection([.command, .control, .option, .shift]) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(), key == "q" || key == "w" {
            stopHotkeyRecording()
            return false
        }
        switch HotkeyCapture.hotkey(keyCode: event.keyCode, cocoaModifiers: UInt(flags.rawValue)) {
        case .success(let new):
            if new == hotkey {
                stopHotkeyRecording()
                return true
            }
            guard hotkeys.register(new) else {
                model.hotkeyPreviewCaps = new.keyCaps(keyLabel: KeyboardLayout.label(for: new))
                model.hotkeyRecordingHint = L10n.t("%@ ist schon belegt. Andere Kombination drücken.", KeyboardLayout.display(new))
                model.hotkeyRecordingIsError = true
                return true
            }
            hotkey = new
            updateEscapeKeys()  // its modifiers may have changed
            hotkeyRegistered = true
            hotkeySettingInvalid = false
            defaults.set(new.spec, forKey: Keys.hotkey)
            stopHotkeyRecording()
        case .failure(let refusal):
            model.hotkeyRecordingHint = refusal.hint
            model.hotkeyRecordingIsError = true
        }
        return true
    }

    /// Ends recording. Without a new hotkey the old one comes back.
    private func stopHotkeyRecording() {
        if let hotkeyMonitor { NSEvent.removeMonitor(hotkeyMonitor) }
        hotkeyMonitor = nil
        if hotkeys.active == nil {
            hotkeyRegistered = hotkeys.register(hotkey)
        }
        model.hotkeyRecording = false
        model.hotkeyPreviewCaps = []
        model.hotkeyRecordingHint = nil
        model.hotkeyRecordingIsError = false
        refreshModel()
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
            return self.normalMode == nil
        }
        return controller
    }()

    private func makeActions() -> AppActions {
        AppActions(
            chooseDestination: { [weak self] in self?.store($0) },
            toggleFavorite: { [weak self] in self?.toggleFavorite($0) },
            chooseEngine: { [weak self] in self?.applyEngine($0) },
            chooseLanguage: { [weak self] in self?.applyLanguage($0) },
            chooseMicrophone: { [weak self] uid in self?.applyMicrophone(uid: uid) },
            setPushToTalk: { [weak self] on in
                self?.defaults.set(on, forKey: PanelMic.defaultsKey)
                self?.refreshModel()
            },
            setTransparency: { [weak self] value in
                guard let self else { return }
                let clamped = min(max(value, 0), PanelAppearance.maxTransparency)
                self.defaults.set(clamped, forKey: PanelAppearance.defaultsKey)
                // Only this value changed; a full refresh on every drag step is wasted work.
                if self.model.transparency != clamped { self.model.transparency = clamped }
            },
            setChimeEnabled: { [weak self] on in
                self?.defaults.set(on, forKey: ChimeSettings.enabledKey)
                self?.refreshModel()
            },
            setChimeSound: { [weak self] chime, name in
                guard let self, ChimeSettings.sounds.contains(name) else { return }
                self.defaults.set(name, forKey: chime == .start ? ChimeSettings.startSoundKey : ChimeSettings.endSoundKey)
                self.refreshModel()
                self.playChimeSound(chime)
            },
            setChimeVolume: { [weak self] value in
                guard let self else { return }
                let clamped = ChimeSettings.volume(stored: value)
                self.defaults.set(clamped, forKey: ChimeSettings.volumeKey)
                if self.model.chimeVolume != clamped { self.model.chimeVolume = clamped }
            },
            previewChime: { [weak self] chime in self?.playChimeSound(chime) },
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
            setAppLanguage: { [weak self] choice in self?.applyAppLanguage(choice) },
            startHotkeyRecording: { [weak self] in self?.startHotkeyRecording() },
            cancelHotkeyRecording: { [weak self] in self?.stopHotkeyRecording() },
            recheckOrca: { [weak self] in
                // Orca may have just started: ask for the bots and chats again too.
                self?.refreshOrcaStatus()
                self?.refreshDirectory()
            },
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
            setOpenAtLogin: { [weak self] on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    FileLog.error(on ? "Open at login: register failed" : "Open at login: unregister failed")
                }
                self?.refreshModel()
            },
            openLoginItemsSettings: { SMAppService.openSystemSettingsLoginItems() },
            requirement: { [weak self] action in self?.performRequirement(action) },
            openLink: { link in NSWorkspace.shared.open(link.url) },
            quit: { NSApp.terminate(nil) })
    }

    /// True when the two lists would look different (titles, details, badges, order).
    private static func shownDifferently(_ a: DestinationList, _ b: DestinationList) -> Bool {
        func key(_ list: [Destination]) -> [[String?]] { list.map(shownKey) }
        func groups(_ list: DestinationList) -> [[[String?]]] { list.agents.map { [[$0.agent?.label]] + key($0.chats) } }
        return key(a.favorites) != key(b.favorites) || key(a.bots) != key(b.bots) || groups(a) != groups(b)
    }

    /// Everything about a destination the UI shows.
    private static func shownKey(_ d: Destination) -> [String?] {
        [d.address, d.label, d.detail, d.agent, d.repo]
    }

    /// Voice Drop's own language: saved, applied at once, and handed to macOS
    /// for its own dialogs (permission prompts, file picker) from the next launch.
    private func applyAppLanguage(_ choice: AppLanguage) {
        defaults.set(choice.rawValue, forKey: Keys.appLanguage)
        if choice == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([choice.rawValue], forKey: "AppleLanguages")
        }
        Localization.apply(choice)
        updateStatusIcon()
        refreshModel()
    }

    private var onDeviceCache: (at: Date, languages: Set<SpeechLanguage>)?

    /// Recomputes every value the popover and the settings window show from the
    /// current state. Cheap; call it wherever something they show has changed.
    func refreshModel() {
        func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
            if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
        }

        set(\.appLanguage, AppLanguage.from(stored: defaults.string(forKey: Keys.appLanguage)))
        set(\.uiLanguage, Localization.active)

        set(\.status, StatusSummary.make(orca: orcaStatus, recording: isRecording))
        set(\.orcaNotice, orcaStatus?.notice)
        set(\.orcaStatus, orcaStatus)
        set(\.orcaPathIsCustom, customOrcaPath != nil)
        set(\.hotkeyCaps, hotkey.keyCaps(keyLabel: KeyboardLayout.label(for: hotkey)))
        var notes: [String] = []
        if !hotkeyRegistered { notes.append(L10n.t("belegt, nicht aktiv")) }
        if hotkeySettingInvalid { notes.append(L10n.t("Einstellung ungültig, Standard wird benutzt")) }
        set(\.hotkeyNote, notes.isEmpty ? nil : notes.joined(separator: " · "))

        let resolution = currentResolution()
        // Destination equality ignores detail, agent and repo; what is shown does not.
        let list = DestinationList.make(directory: directory, query: model.destinationQuery, favorites: favorites)
        if Self.shownDifferently(model.destinations, list) { model.destinations = list }
        if model.currentDestination.map(Self.shownKey) != resolution.destination.map(Self.shownKey) {
            model.currentDestination = resolution.destination
        }
        set(\.destinationNotice, Self.destinationNotice(resolution))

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
            let name = defaults.string(forKey: Keys.inputDeviceName) ?? L10n.t("Gewähltes Mikrofon")
            set(\.microphoneNote, L10n.t("%@ nicht verbunden – Systemstandard", name))
        } else {
            set(\.microphoneNote, nil)
        }

        set(\.pushToTalk, !PanelMic.initialLocked(pushToTalk: defaults.object(forKey: PanelMic.defaultsKey)))
        set(\.transparency, panelTransparency)
        set(\.chimeEnabled, ChimeSettings.isEnabled(stored: defaults.object(forKey: ChimeSettings.enabledKey)))
        set(\.chimeStartSound, ChimeSettings.startSound(stored: defaults.object(forKey: ChimeSettings.startSoundKey)))
        set(\.chimeEndSound, ChimeSettings.endSound(stored: defaults.object(forKey: ChimeSettings.endSoundKey)))
        set(\.chimeVolume, ChimeSettings.volume(stored: defaults.object(forKey: ChimeSettings.volumeKey)))
        set(\.iconShown, iconShown)
        let loginStatus = SMAppService.mainApp.status
        set(\.openAtLogin, loginStatus == .enabled || loginStatus == .requiresApproval)
        set(\.loginItemNeedsApproval, loginStatus == .requiresApproval)
        // Speech recognition permission only matters while Apple's recognizer is in use.
        let shownPermissions = model.appleInUse ? permissionRows : permissionRows.filter { $0.kind != .speech }
        set(\.permissions, shownPermissions.map { row in
            PermissionRow(
                kind: row.kind, title: row.name,
                detail: row.kind == .speech ? L10n.t("Nur für Apples Erkennung nötig") : nil,
                allowed: row.access == .allowed,
                actionTitle: { switch row.access { case .allowed: nil; case .notAsked: L10n.t("Erlauben"); case .denied: L10n.t("Öffnen…") } }())
        })
        set(\.debugSpeech, defaults.bool(forKey: Keys.debugSpeech))
        set(\.requirements, Requirement.rows(orca: orcaStatus, models: inputs.models.count, hasVAD: inputs.vad != nil, customPath: customOrcaPath))
    }

    // MARK: Settings window

    private var panelTransparency: Double {
        PanelAppearance.transparency(stored: defaults.object(forKey: PanelAppearance.defaultsKey))
    }

    private func showSettings(page: SettingsPage? = nil) {
        settingsOpen = true
        _ = engineInputs(refresh: true)  // installed models may have changed
        refreshDirectory()
        refreshOrcaStatus()
        refreshModel()
        settings.show(page: page)
    }

    private var permissionRows: [(kind: PermissionRow.Kind, name: String, access: Recorder.Access, pane: String)] {
        [(.microphone, L10n.t("Mikrofon"), Recorder.microphoneAccess, "Privacy_Microphone"),
         (.speech, L10n.t("Spracherkennung"), Recorder.speechAccess, "Privacy_SpeechRecognition")]
    }

    /// The button of a permission row: ask, or open the privacy pane when it was denied.
    private func permissionClicked(_ kind: PermissionRow.Kind) {
        guard let row = permissionRows.first(where: { $0.kind == kind }) else { return }
        switch row.access {
        case .allowed: break
        case .notAsked:
            let refresh: @Sendable () -> Void = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshModel() } }
            }
            if kind == .microphone { AppleEngine.requestMicrophoneAccess(then: refresh) } else { AppleEngine.requestSpeechAccess(then: refresh) }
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
        let stored = storedDestination
        if let directory {
            return DestinationChoice.resolve(stored: stored, directory: directory)
        }
        return .init(destination: stored, notice: orcaReachable == false ? .orcaUnreachable : nil)
    }

    /// What the popover, the settings and the chip menu say about the choice;
    /// nil when there is nothing to say (chosen and there, or Orca is down).
    private static func destinationNotice(_ resolution: DestinationChoice.Resolution) -> String? {
        switch resolution.notice {
        case .missing(let label)?: return L10n.t("„%@“ gibt es nicht mehr. Bitte einen neuen Empfänger wählen.", label)
        case .orcaUnreachable?: return nil
        case nil: return resolution.destination == nil ? L10n.t("Noch kein Empfänger gewählt. Sprachnotizen werden erst gesendet, wenn du einen wählst.") : nil
        }
    }

    /// The destination list for the panel's chip.
    private func fillSendToMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let resolution = currentResolution()
        let current = resolution.destination

        switch resolution.notice {
        case .orcaUnreachable?:
            menu.addItem(info(L10n.t("Orca läuft nicht")))
        case nil where directory == nil:
            menu.addItem(info(loadingDirectory ? L10n.t("Lade…") : L10n.t("Noch nicht geladen")))
        default:
            if let notice = Self.destinationNotice(resolution) { menu.addItem(info(notice)) }
        }

        // Favorites, then the bots; every other chat is one step away in "Weitere…".
        let list = DestinationList.make(directory: directory, query: "", favorites: favorites)
        let sections = [(L10n.t("Favoriten"), list.favorites), (L10n.t("Bots"), list.bots)].filter { !$0.1.isEmpty }
        for (title, items) in sections {
            menu.addItem(NSMenuItem.sectionHeader(title: title))
            for item in items {
                menu.addItem(destinationItem(item, title: Self.menuTitle(item), checked: item.address == current?.address))
            }
        }
        // The chosen chat still shows as the current choice when it is neither.
        let known = Set((list.favorites + list.bots).map(\.address))
        if let current, !known.contains(current.address) {
            if !sections.isEmpty { menu.addItem(.separator()) }
            menu.addItem(destinationItem(current, title: current.label, checked: true))
        }
        if !sections.isEmpty || current != nil { menu.addItem(.separator()) }
        let other = NSMenuItem(title: L10n.t("Weitere…"), action: #selector(showMoreChats(_:)), keyEquivalent: "")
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

    private var favorites: [String] { Favorites.stored(defaults.array(forKey: Favorites.key)) }

    private func toggleFavorite(_ destination: Destination) {
        defaults.set(Favorites.toggled(destination.address, in: favorites), forKey: Favorites.key)
        refreshModel()
    }

    /// A bot shows as `bot:<name> (detail)`, a chat by its title.
    private static func menuTitle(_ d: Destination) -> String {
        d.kind == .bot ? "bot:\(d.label)" + (d.detail.map { " (\($0))" } ?? "") : d.label
    }

    private func store(_ destination: Destination) {
        defaults.set(destination.address, forKey: Keys.destination)
        defaults.set(destination.label, forKey: Keys.destinationLabel)
        normalMode?.destinationChanged()
        refreshModel()
    }

    /// After a window of ours had to take focus: give it back, unless the
    /// panel is open (it keeps the focus and returns it when it closes).
    private func handFocusBack() {
        if normalMode == nil, !settingsOpen { NSApp.hide(nil) }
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
                        if self.snapshotVersion == startedAt {
                            self.store(inputs)
                            self.refreshModel()
                        }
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
            engine.onLoadedChanged = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshModel() } }
            }
            localEngines[model.folderName] = engine
        }
        return (engine, resolution, nil)
    }

    /// The model would not load: Apple takes over until the model is chosen again.
    private func localEngineFailed(_ key: String) {
        failedModels.insert(key)
        refreshModel()
        // Shown now if idle, else right after the current drop or panel ends.
        pendingEnginePill = true
        if case .idle = machine.state {
            pendingEnginePill = false
            dispatch(.failed(L10n.t("Modell nicht geladen – Apple")))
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
        case .notice(.modelMissing(let name))?: return L10n.t("Gewähltes Modell „%@“ nicht gefunden – Apple wird benutzt.", name)
        case .notice(.orcaSettingsUnreadable)?: return L10n.t("Orcas Einstellung ist nicht lesbar – Apple wird benutzt.")
        case .notice(.orcaModelNotInstalled(let name))?: return L10n.t("Orcas Modell „%@“ ist nicht installiert – Apple wird benutzt.", name)
        case .noVAD?: return L10n.t("Das Silero-VAD-Modell fehlt in Orcas Modellordner – Apple wird benutzt.")
        case .loadFailed(let name)?: return L10n.t("„%@“ ließ sich nicht laden – Apple wird benutzt.", name)
        }
    }

    private func applyEngine(_ choice: EngineChoice) {
        defaults.set(choice.stored, forKey: Keys.speechEngine)
        // Choosing a model again gives a model that failed to load another try,
        // with a fresh engine (a fresh once-only failure report).
        failedModels.removeAll()
        pendingEnginePill = false
        _ = engineInputs(refresh: true)
        localEngines.removeAll()  // dropped, not shut down: a running request keeps its engine
        // The speech prompt, if Apple is now the engine and nothing was asked yet.
        if case .apple = currentEngine().resolution.engine { AppleEngine.requestSpeechAccess() }
        preloadLocalEngine()
        refreshModel()
    }

    // MARK: Microphone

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
