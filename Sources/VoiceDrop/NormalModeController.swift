import AppKit
import UniformTypeIdentifiers
import VoiceDropCore

/// Normal Mode: the quick-entry panel a tap on the hotkey opens. Text from
/// speech and typing, image attachments, a destination chip, Enter to send.
@MainActor
final class NormalModeController: NSObject, NSTextViewDelegate, NSWindowDelegate, PanelInputDelegate {
    struct SendFailure: Error { let message: String }

    struct Hooks {
        var destinationLabel: () -> String
        var showDestinations: (NSView) -> Void
        var language: () -> SpeechLanguage
        /// 0 (today's look) ... 0.7: how see-through the background is.
        var transparency: () -> Double
        var engine: () -> SpeechEngine
        var deviceUID: () -> String?
        /// Sends the body; the result is the destination label or a German error.
        var send: (DropMachine.InboxText, @escaping @MainActor (Result<String, SendFailure>) -> Void) -> Void
        /// The panel is gone. `sentTo` is the label when it sent.
        var closed: (_ sentTo: String?) -> Void
        /// Audio is being captured (mic on and the stream running) or not. Paused
        /// and push-to-talk idle are false. Called only when the value changes.
        var recordingChanged: (Bool) -> Void
        /// A setting the panel writes (the lock) changed.
        var preferencesChanged: () -> Void
    }

    private struct Attachment {
        let item: AttachmentStore.Item
        let thumbnail: NSImage?
        let title: String
        var writtenPath: String?
    }

    private let hooks: Hooks
    private let defaults = UserDefaults.standard
    private let panel = QuickEntryPanel()
    private let stream = SpeechStream()
    private var mic: PanelMic

    // Views
    /// The window's content: the blurred background underneath, the controls on top.
    private let root = PanelRoot()
    private let background = PanelBackground()
    private let closeButton = RoundButton(diameter: 22)
    private var preview: AttachmentPreview?
    private let dropView = DropView()
    private let chip = ChipView()
    private let thumbs = NSStackView()
    private let scroll = NSScrollView()
    private let textView = PanelTextView()
    private var textHeight: NSLayoutConstraint!
    private let message = NSTextField(wrappingLabelWithString: "")
    private let micButton = HoldButton()
    private let lockButton = RoundButton(diameter: 26)
    private let waveform = CapsuleWaveformView(barCount: 44)
    private let plusButton = RoundButton(diameter: 26)
    private let shotButton = RoundButton(diameter: 26)
    private let sendButton = RoundButton(diameter: 34)

    // State
    private var attachments: [Attachment] = []
    private var previousApp: NSRunningApplication?
    private var sending = false
    private var closedAlready = false
    private var escArmed = false
    private var escToken = 0
    private var settingFrame = false
    private var reportedRecording = false
    /// The panel is hidden while the user drags a screenshot rectangle.
    private var capturing = false

    // Where speech goes: the current request's text sits at anchor..<anchor+inserted (UTF-16).
    private var anchor = 0
    private var inserted = 0
    private var activeRequest: Int?
    private var pendingAnchor: Int?
    private var applyingSpeech = false

    private let width: CGFloat = 560
    private var inner: CGFloat { width - 32 }

    init(hooks: Hooks) {
        self.hooks = hooks
        mic = PanelMic(locked: PanelMic.initialLocked(pushToTalk: UserDefaults.standard.object(forKey: PanelMic.defaultsKey)))
        super.init()
        buildViews()
        wireStream()
    }

    // MARK: Open and close

    /// `returningTo`: the app to give the focus back to, when the frontmost app
    /// right now is Voice Drop itself (opened from the popover).
    func open(returningTo app: NSRunningApplication? = nil) {
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == NSRunningApplication.current ? (app ?? front) : front
        chip.title = hooks.destinationLabel()
        background.alphaValue = PanelAppearance.opacity(transparency: hooks.transparency())
        HoverHighlight.reset(in: root)
        updateMicUI()
        updateSendUI()
        updateTextHeight(resize: false)
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        apply(mic.onOpen())
    }

    /// The hotkey went down or up while the panel is open: push-to-talk.
    func hotkey(down: Bool) {
        apply(down ? mic.beginHold(.hotkey) : mic.endHold(.hotkey))
    }

    func destinationChanged() {
        chip.title = hooks.destinationLabel()
        resizeKeepingTop()
    }

    private func close(sentTo label: String?) {
        guard !closedAlready else { return }
        closedAlready = true
        preview?.close()
        _ = mic.close()
        stream.cancel()
        updateMicUI()  // stops the waveform's display link and the mic pulse
        reportRecording()
        if label == nil {
            // Discarded: files written for a failed send go too.
            for path in attachments.compactMap(\.writtenPath) { unlink(path) }
        }
        panel.orderOut(nil)
        if NSApp.isActive, let previousApp, previousApp != NSRunningApplication.current {
            previousApp.activate()
        }
        hooks.closed(label)
    }

    // MARK: PanelInputDelegate

    func panelSend() {
        guard !sending else { return }
        let pending = attachments.indices.filter { attachments[$0].writtenPath == nil }
        if !pending.isEmpty {
            do {
                let paths = try AttachmentStore.write(
                    pending.map { attachments[$0].item },
                    to: Attachments.directory(home: NSHomeDirectory()), date: Date())
                for (index, path) in zip(pending, paths) { attachments[index].writtenPath = path }
            } catch {
                FileLog.error("attachment not written", error)
                return showMessage(L10n.t("Anhang konnte nicht gespeichert werden."), error: true)
            }
        }
        guard let body = MessageBody.compose(text: textView.string, attachmentPaths: attachments.compactMap(\.writtenPath))
        else { return showMessage(L10n.t("Nichts zu senden."), error: false) }

        // Recording stops; what is in the field is what goes out.
        _ = mic.close()
        stream.cancel()
        updateMicUI()
        sending = true
        sendButton.isEnabled = false
        updateSendUI()
        showMessage(L10n.t("Sende…"), error: false)
        hooks.send(DropMachine.InboxText(body)) { [weak self] result in
            guard let self else { return }
            self.sending = false
            self.sendButton.isEnabled = true
            self.updateSendUI()
            switch result {
            case .success(let label):
                self.close(sentTo: label)
            case .failure(let failure):
                self.showMessage("✗ " + failure.message, error: true)
                self.micStopped()  // usable again, but not recording
                self.updateMicUI()
            }
        }
    }

    func panelEscape() {
        // The message and its attachment files are on their way; closing now
        // would delete files the agent is about to read.
        guard !sending else { return }
        if MessageBody.needsDiscardConfirm(textView.string) && !escArmed {
            escArmed = true
            escToken += 1
            let token = escToken
            showMessage(L10n.t("Noch einmal Esc oder ✕: Text verwerfen."), error: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                MainActor.assumeIsolated {
                    // Only the confirmation this timer was started for.
                    guard let self, self.escArmed, self.escToken == token else { return }
                    self.escArmed = false
                    self.hideMessage()
                }
            }
            return
        }
        close(sentTo: nil)
    }

    func panelCanTakeAttachments(from pasteboard: NSPasteboard) -> Bool {
        if hasFileURLs(pasteboard) { return true }
        if pasteboard.string(forType: .string) != nil { return false }
        return pasteboard.availableType(from: Self.imageTypes) != nil
    }

    func panelTakeAttachments(from pasteboard: NSPasteboard) -> Bool {
        if hasFileURLs(pasteboard) {
            let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            var refused = 0
            for url in urls {
                guard let ext = Attachments.normalizedExtension(url.pathExtension),
                      let data = try? Data(contentsOf: url)
                else {
                    refused += 1
                    continue
                }
                add(AttachmentStore.Item(data: data, ext: ext), title: url.lastPathComponent)
            }
            if refused > 0 { showMessage(L10n.t("Nur Bilder (png, jpg, heic, gif) und PDF."), error: true) }
            return true
        }
        if pasteboard.string(forType: .string) != nil { return false }
        if let data = pasteboard.data(forType: .png) {
            add(.init(data: data, ext: "png"), title: L10n.t("Bild"))
            return true
        }
        if let data = pasteboard.data(forType: .tiff),
           let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            add(.init(data: png, ext: "png"), title: L10n.t("Bild"))
            return true
        }
        if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)) {
            add(.init(data: data, ext: "heic"), title: L10n.t("Bild"))
            return true
        }
        if let data = pasteboard.data(forType: .pdf) {
            add(.init(data: data, ext: "pdf"), title: "PDF")
            return true
        }
        return false
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .pdf, NSPasteboard.PasteboardType(UTType.heic.identifier),
    ]

    private func hasFileURLs(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    // MARK: Attachments

    private func add(_ item: AttachmentStore.Item, title: String) {
        attachments.append(Attachment(item: item, thumbnail: NSImage(data: item.data), title: title, writtenPath: nil))
        updateSendUI()
        escArmed = false
        hideMessage()
        rebuildThumbnails()
    }

    private func remove(at index: Int) {
        guard attachments.indices.contains(index) else { return }
        if let path = attachments[index].writtenPath { unlink(path) }
        attachments.remove(at: index)
        updateSendUI()
        rebuildThumbnails()
    }

    private func rebuildThumbnails() {
        thumbs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, attachment) in attachments.enumerated() {
            let view = ThumbnailView(image: attachment.thumbnail, title: attachment.title)
            view.onRemove = { [weak self] in self?.remove(at: index) }
            view.onOpen = { [weak self] in self?.showPreview(at: index) }
            thumbs.addArrangedSubview(view)
        }
        thumbs.isHidden = attachments.isEmpty
        resizeKeepingTop()
    }

    private func showPreview(at index: Int) {
        guard attachments.indices.contains(index) else { return }
        preview?.close()
        let attachment = attachments[index]
        guard let window = AttachmentPreview(
            data: attachment.item.data, ext: attachment.item.ext, title: attachment.title, near: panel,
            onClose: { [weak self] in
                guard let self else { return }
                self.preview = nil
                guard !self.closedAlready else { return }
                // The panel was key before; Esc and typing go back to it.
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.textView)
            })
        else {
            return showMessage(L10n.t("Vorschau nicht möglich."), error: true)
        }
        preview = window
        window.show()
    }

    @objc private func pickFiles() {
        let open = NSOpenPanel()
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.allowedContentTypes = [.png, .jpeg, .heic, .gif, .pdf]
        open.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        open.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard let self else { return }
                if response == .OK {
                    for url in open.urls {
                        guard let ext = Attachments.normalizedExtension(url.pathExtension),
                              let data = try? Data(contentsOf: url) else { continue }
                        self.add(.init(data: data, ext: ext), title: url.lastPathComponent)
                    }
                }
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.textView)
            }
        }
    }

    // MARK: Screenshot

    /// Hides the panel, lets the user drag a rectangle (`screencapture -i`),
    /// and brings the panel back with the shot attached. The panel is not
    /// closed: the previous app stays the one to return to, and the mic keeps
    /// running meanwhile.
    @objc private func takeScreenshot() {
        guard !capturing, !sending, !closedAlready else { return }
        capturing = true
        // A pending "Esc again to discard" must not survive the hidden moment.
        escArmed = false
        escToken += 1
        preview?.close()  // its onClose shows the panel; it is hidden right after
        hideMessage()
        panel.orderOut(nil)
        // Give the window server a moment so the panel is gone before the
        // selection starts and never appears in the shot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated { self?.runCapture() }
        }
    }

    private func runCapture() {
        ScreenshotCapture.run { [weak self] outcome in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.screenshotFinished(outcome) }
            }
        }
    }

    private func screenshotFinished(_ outcome: ScreenshotCapture.Outcome) {
        capturing = false
        guard !closedAlready else { return }  // the panel was closed meanwhile; nothing to show
        HoverHighlight.reset(in: root)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        switch outcome {
        case .image(let data):
            guard NSImage(data: data) != nil else {
                return showMessage(L10n.t("Screenshot nicht möglich."), error: true)
            }
            add(.init(data: data, ext: "png"), title: L10n.t("Bild"))
        case .cancelled:
            break
        case .noPermission:
            showMessage(L10n.t("Bildschirmaufnahme in den Systemeinstellungen erlauben"), error: true)
        case .failed:
            showMessage(L10n.t("Screenshot nicht möglich."), error: true)
        }
    }

    // MARK: Mic

    private func apply(_ change: PanelMic.Change?) {
        switch change {
        case .start?:
            hideMessage()
            pendingAnchor = textView.selectedRange().location
            if !stream.start(language: hooks.language(), deviceUID: hooks.deviceUID()) {
                pendingAnchor = nil
                micStopped()
            }
        case .stop?:
            stream.stop()
        case nil:
            break
        }
        updateMicUI()
    }

    /// The stream is not running, so the mic state must say so: locked means
    /// paused (a click or the next hold starts it again), push-to-talk means
    /// no hold. Otherwise the mic would count as recording while it is not.
    private func micStopped() {
        mic = PanelMic(locked: mic.locked)
        if mic.locked { _ = mic.clickMic() }
    }

    @objc private func toggleLock() {
        var next = mic
        _ = next.toggleLock()
        defaults.set(!next.locked, forKey: PanelMic.defaultsKey)  // saved before anything is reported
        apply(mic.toggleLock())
        hooks.preferencesChanged()
        panel.makeFirstResponder(textView)
    }

    private func updateMicUI() {
        let recording = mic.isRecording && stream.isRunning
        let symbol = mic.locked && mic.paused ? "mic.slash" : (recording ? "mic.fill" : "mic")
        micButton.image = Symbols.image(symbol, L10n.t("Mikrofon"), size: 16)
        micButton.contentTintColor = recording ? .white : VDStyle.secondary
        micButton.recording = recording
        micButton.toolTip = mic.locked ? L10n.t("Klicken: Pause oder weiter") : L10n.t("Halten zum Sprechen (oder den Hotkey halten)")
        lockButton.image = Symbols.image(mic.locked ? "lock.fill" : "lock.open", L10n.t("Mikrofon sperren"), size: 13)
        lockButton.contentTintColor = mic.locked ? VDStyle.accent : VDStyle.secondary
        lockButton.toolTip = mic.locked ? L10n.t("Gesperrt: nimmt dauerhaft auf. Klicken zum Entsperren.") : L10n.t("Sperren: dauerhaft aufnehmen")
        waveform.active = recording
        textView.placeholder = mic.locked || recording ? L10n.t("Sprechen oder tippen…") : L10n.t("Tippen, oder Mikrofon halten zum Sprechen…")
        textView.needsDisplay = true
        reportRecording()
    }

    /// Tells the app when audio capture starts or stops (for the status icon).
    private func reportRecording() {
        let recording = mic.isRecording && stream.isRunning
        guard recording != reportedRecording else { return }
        reportedRecording = recording
        hooks.recordingChanged(recording)
    }

    /// The send button is dimmed while there is nothing to send or it is sending.
    private func updateSendUI() {
        let empty = textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty
        sendButton.alphaValue = empty || sending ? 0.45 : 1
    }

    /// The app is quitting: stop listening and release the recognizer.
    func shutdownSpeech() {
        stream.cancel()
        reportRecording()
    }

    private func wireStream() {
        stream.engine = hooks.engine
        stream.onRequestStarted = { [weak self] id in
            guard let self else { return }
            self.activeRequest = id
            if let p = self.pendingAnchor {
                self.anchor = p
                self.pendingAnchor = nil
            }
            self.inserted = 0
            self.updateMicUI()
        }
        stream.onText = { [weak self] text, isFinal, id in
            guard let self, id == self.activeRequest else { return }
            // An empty final only ends the request; it must not wipe the text shown so far.
            if !text.isEmpty { self.insertSpeech(text) }
            if isFinal {
                self.anchor += self.inserted
                self.inserted = 0
            }
        }
        stream.onLevel = { [weak self] level in self?.waveform.push(level) }
        stream.onError = { [weak self] message in
            self?.showMessage("✗ " + message, error: true)
            self?.updateMicUI()
        }
    }

    /// Replaces this request's text so far with the newest version.
    private func insertSpeech(_ text: String) {
        guard let storage = textView.textStorage else { return }
        let length = storage.length
        anchor = min(anchor, length)
        inserted = min(inserted, length - anchor)
        let before = anchor > 0 ? (storage.string as NSString).character(at: anchor - 1) : 0x20
        let needsSpace = !text.isEmpty && !(CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(before) ?? " "))
        let piece = (needsSpace ? " " : "") + text
        let old = NSRange(location: anchor, length: inserted)
        let cursor = textView.selectedRange()
        let cursorWasInPiece = cursor.length == 0 && cursor.location >= old.location && cursor.location <= NSMaxRange(old)

        applyingSpeech = true
        storage.replaceCharacters(in: old, with: NSAttributedString(string: piece, attributes: textView.typingAttributes))
        applyingSpeech = false
        updateSendUI()
        inserted = (piece as NSString).length
        if cursorWasInPiece {
            textView.setSelectedRange(NSRange(location: anchor + inserted, length: 0))
        }
        textView.scrollRangeToVisible(textView.selectedRange())
        updateTextHeight(resize: true)
    }

    // MARK: NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard !applyingSpeech else { return }
        // A user edit: keep the speech text as it is now and continue at the cursor.
        inserted = 0
        anchor = textView.selectedRange().location
        if stream.isRunning {
            pendingAnchor = anchor
            stream.restartRequest()
        }
        escArmed = false
        updateSendUI()
        if !sending { hideMessage() }
        updateTextHeight(resize: true)
    }

    // MARK: Layout

    private func buildViews() {
        panel.delegate = self
        VDStyle.makeDark(panel)
        root.addSubview(background)
        background.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        panel.contentView = root

        dropView.inputDelegate = self
        dropView.registerForDraggedTypes([.fileURL] + Self.imageTypes)
        dropView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(dropView)

        closeButton.fill = VDStyle.card
        closeButton.image = Symbols.image("xmark", L10n.t("Schließen"), size: 10, weight: .semibold)
        closeButton.contentTintColor = VDStyle.secondary
        closeButton.toolTip = L10n.t("Schließen (Esc)")
        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        chip.onClick = { [weak self] view in self?.hooks.showDestinations(view) }

        thumbs.orientation = .horizontal
        thumbs.spacing = 8
        thumbs.isHidden = true

        let bodyFont = NSFont.systemFont(ofSize: 16)
        textView.inputDelegate = self
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = bodyFont
        textView.textColor = VDStyle.text
        textView.insertionPointColor = VDStyle.accent
        textView.selectedTextAttributes = [.backgroundColor: VDStyle.accent.withAlphaComponent(0.4)]
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.textContainer?.lineFragmentPadding = 2
        textView.frame = NSRect(x: 0, y: 0, width: 0, height: 28)  // the scroll view sizes the width
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.typingAttributes = [.font: bodyFont, .foregroundColor: VDStyle.text]
        textView.registerForDraggedTypes([.fileURL] + Self.imageTypes)
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        textHeight = scroll.heightAnchor.constraint(equalToConstant: 28)
        textHeight.isActive = true

        message.font = .systemFont(ofSize: 11)
        message.isHidden = true

        micButton.onDown = { [weak self] in
            guard let self else { return }
            self.apply(self.mic.beginHold(.button))
        }
        micButton.onUp = { [weak self] heldFor in
            guard let self else { return }
            self.apply(self.mic.endHold(.button))
            if heldFor < SendPolicy.minimumHold { self.apply(self.mic.clickMic()) }
            self.panel.makeFirstResponder(self.textView)
        }

        for (button, symbol, action, tip) in [
            (lockButton, "lock.open", #selector(toggleLock), L10n.t("Sperren")),
            (plusButton, "plus", #selector(pickFiles), L10n.t("Bild oder PDF anhängen")),
            (shotButton, "camera", #selector(takeScreenshot), L10n.t("Screenshot aufnehmen")),
            (sendButton, "arrow.up", #selector(sendTapped), L10n.t("Senden (Enter)")),
        ] {
            button.image = Symbols.image(symbol, tip, size: 13)
            button.target = self
            button.action = action
            button.toolTip = tip
        }
        lockButton.cornerRadius = 8
        plusButton.cornerRadius = 8
        shotButton.cornerRadius = 8
        shotButton.contentTintColor = VDStyle.secondary
        shotButton.image = Symbols.image("camera", L10n.t("Screenshot aufnehmen"), size: 14)
        sendButton.hoverAlpha = 0.16
        sendButton.image = Symbols.image("arrow.up", L10n.t("Senden"), size: 15, weight: .bold)
        sendButton.fill = VDStyle.accent
        sendButton.contentTintColor = .white
        plusButton.image = Symbols.image("plus", L10n.t("Bild oder PDF anhängen"), size: 14)
        plusButton.contentTintColor = VDStyle.secondary

        waveform.setContentHuggingPriority(.init(1), for: .horizontal)
        waveform.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        waveform.translatesAutoresizingMaskIntoConstraints = false
        waveform.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let row = NSStackView(views: [micButton, waveform, lockButton, plusButton, shotButton, sendButton])
        row.orientation = .horizontal
        row.spacing = 10
        row.setCustomSpacing(6, after: lockButton)
        row.setCustomSpacing(6, after: plusButton)
        row.setCustomSpacing(8, after: shotButton)

        let chipFiller = NSView()
        chipFiller.setContentHuggingPriority(.init(1), for: .horizontal)
        let chipRow = NSStackView(views: [chip, chipFiller, closeButton])
        chipRow.orientation = .horizontal
        chip.setContentCompressionResistancePriority(.init(250), for: .horizontal)

        let divider = HairlineView()
        let stack = NSStackView(views: [chipRow, thumbs, scroll, message, divider, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(10, after: message)
        stack.setCustomSpacing(10, after: divider)
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        dropView.addSubview(stack)

        NSLayoutConstraint.activate([
            dropView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            dropView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            dropView.topAnchor.constraint(equalTo: root.topAnchor),
            dropView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: dropView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: dropView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: dropView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: dropView.bottomAnchor),
            dropView.widthAnchor.constraint(equalToConstant: width),
            chipRow.widthAnchor.constraint(equalToConstant: inner),
            scroll.widthAnchor.constraint(equalToConstant: inner),
            message.widthAnchor.constraint(equalToConstant: inner),
            divider.widthAnchor.constraint(equalToConstant: inner),
            row.widthAnchor.constraint(equalToConstant: inner),
        ])
        message.preferredMaxLayoutWidth = inner
    }

    @objc private func sendTapped() { panelSend() }

    /// The ✕ does what Esc does, including the second press for a long text.
    @objc private func closeTapped() { panelEscape() }

    private func showMessage(_ text: String, error: Bool) {
        message.stringValue = text
        message.textColor = error ? VDStyle.recording : VDStyle.secondary
        message.isHidden = false
        resizeKeepingTop()
    }

    private func hideMessage() {
        guard !message.isHidden else { return }
        message.isHidden = true
        resizeKeepingTop()
    }

    /// 1 line when empty, growing to about 6, then it scrolls.
    private func updateTextHeight(resize: Bool) {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        layout.ensureLayout(for: container)
        let font = textView.font ?? .systemFont(ofSize: 16)
        let line = layout.defaultLineHeight(for: font)
        let insets = textView.textContainerInset.height * 2
        let used = layout.usedRect(for: container).height
        let height = min(max(used, line), line * 6) + insets
        if abs(textHeight.constant - height) > 0.5 {
            textHeight.constant = ceil(height)
            if resize { resizeKeepingTop() }
        }
    }

    private func resizeKeepingTop() {
        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        let top = panel.frame.maxY
        setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height))
    }

    private func setFrame(_ frame: NSRect) {
        settingFrame = true
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        settingFrame = false
    }

    // MARK: Placement

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private static func screenID(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "main"
    }

    private func place() {
        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        guard let screen = activeScreen() else { return }
        let v = screen.visibleFrame
        let saved = (defaults.dictionary(forKey: PanelPlacement.defaultsKey) as? [String: String])?[Self.screenID(screen)]
        let topLeft = PanelPlacement.topLeft(
            saved: PanelPlacement.decode(saved), width: size.width, height: size.height,
            visible: .init(x: v.minX, y: v.minY, width: v.width, height: v.height))
        setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height))
    }

    func windowDidMove(_ notification: Notification) {
        guard !settingFrame, let screen = panel.screen else { return }
        var all = defaults.dictionary(forKey: PanelPlacement.defaultsKey) as? [String: String] ?? [:]
        all[Self.screenID(screen)] = PanelPlacement.encode(.init(x: panel.frame.minX, y: panel.frame.maxY))
        defaults.set(all, forKey: PanelPlacement.defaultsKey)
    }
}
