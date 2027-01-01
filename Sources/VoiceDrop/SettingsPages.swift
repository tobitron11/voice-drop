import AppKit
import SwiftUI
import VoiceDropCore

// MARK: Building blocks

/// Page title and the one-line intro under it.
private struct PageHeader: View {
    let title: String
    let intro: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(VDStyle.swiftUIText)
            Text(intro)
                .font(.system(size: 12.5))
                .foregroundColor(VDStyle.swiftUISecondary)
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A grouped card; rows inside it bring their own hairline.
private struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { CardHeader(text: title) }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VDStyle.cardRadius).fill(VDStyle.swiftUICard))
        .clipShape(RoundedRectangle(cornerRadius: VDStyle.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: VDStyle.cardRadius).stroke(VDStyle.swiftUILine, lineWidth: 1))
        .padding(.bottom, 12)
    }
}

private struct CardHeader: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundColor(VDStyle.swiftUIFaint)
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row of a card: optional leading view, title with detail, trailing view.
private struct Line<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String?
    var detailWarning = false
    var divider = true
    var selected = false
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 11) {
            leading()
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(VDStyle.swiftUIText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundColor(detailWarning ? VDStyle.swiftUIWarning : VDStyle.swiftUISecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? VDStyle.swiftUIAccent.opacity(0.14) : Color.clear)
        .overlay(alignment: .top) {
            if divider { Rectangle().fill(VDStyle.swiftUILine).frame(height: 1) }
        }
        .contentShape(Rectangle())
    }
}

private extension Line where Leading == EmptyView {
    init(title: String, detail: String? = nil, detailWarning: Bool = false, divider: Bool = true,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title: title, detail: detail, detailWarning: detailWarning, divider: divider,
                  leading: { EmptyView() }, trailing: trailing)
    }
}

private struct Radio: View {
    let on: Bool

    var body: some View {
        Circle()
            .stroke(on ? VDStyle.swiftUIAccent : Color.white.opacity(0.28), lineWidth: 1.5)
            .frame(width: 16, height: 16)
            .overlay(Circle().fill(VDStyle.swiftUIAccent).frame(width: 8, height: 8).opacity(on ? 1 : 0))
    }
}

private struct QuietButton: View {
    let title: String
    let help: String
    /// An SF Symbol in front of the title.
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .medium)) }
                Text(title)
            }
                .font(.system(size: 12))
                .foregroundColor(VDStyle.swiftUIText)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(VDStyle.swiftUIControl))
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
        .fixedSize()
    }
}

/// Two or more choices side by side, as in the mockup.
private struct Segmented<Value: Hashable>: View {
    let options: [(value: Value, title: String, help: String)]
    let selection: Value
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.value == selection
                Button { choose(option.value) } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundColor(on ? VDStyle.swiftUIText : VDStyle.swiftUISecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.white.opacity(0.16) : Color.clear))
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(HoverButtonStyle(radius: 7))
                .help(option.help)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(VDStyle.swiftUIControl))
        .fixedSize()
    }
}

private func pillTone(_ pill: EnginePill) -> StatusPill.Tone {
    switch pill {
    case .loaded: .ok
    case .failed: .warning
    case .live, .ready: .neutral
    }
}

/// The button label for a requirement's action.
func requirementActionTitle(_ action: Requirement.Action) -> String {
    switch action {
    case .downloadOrca: L10n.t("Herunterladen")
    case .startOrca: L10n.t("Orca starten")
    case .openOrca: L10n.t("Orca öffnen")
    }
}

func requirementActionHelp(_ action: Requirement.Action) -> String {
    switch action {
    case .downloadOrca: L10n.t("Orcas Seite im Browser öffnen")
    case .startOrca: L10n.t("Orca starten und erneut prüfen")
    case .openOrca: L10n.t("Orca öffnen, um Sprachmodelle zu installieren")
    }
}

/// One row of "Voraussetzungen": a status dot, what it is, a pill and the action.
private struct RequirementLine: View {
    let row: Requirement
    let divider: Bool
    let perform: (Requirement.Action) -> Void

    var body: some View {
        Line(title: row.title, detail: row.detail, detailWarning: row.state == .missing, divider: divider, leading: {
            Circle().fill(dot).frame(width: 8, height: 8)
        }, trailing: {
            HStack(spacing: 8) {
                StatusPill(text: pill, tone: row.state == .ok ? .ok : row.state == .missing ? .warning : .neutral)
                if let action = row.action {
                    QuietButton(title: requirementActionTitle(action), help: requirementActionHelp(action)) { perform(action) }
                }
            }
        })
    }

    private var dot: Color {
        switch row.state {
        case .ok: VDStyle.swiftUIOk
        case .missing: VDStyle.swiftUIWarning
        case .optional, .checking: VDStyle.swiftUIFaint
        }
    }

    private var pill: String {
        switch row.state {
        case .checking: L10n.t("Prüfe…")
        case .optional: L10n.t("Optional")
        case .ok: row.kind == .orcaRunning ? L10n.t("Läuft") : L10n.t("Vorhanden")
        case .missing: row.kind == .orcaRunning ? L10n.t("Läuft nicht") : L10n.t("Fehlt")
        }
    }
}

// MARK: Allgemein

struct GeneralPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Allgemein"), intro: L10n.t("Tastenkürzel, Menüleiste und Berechtigungen."))
            Card(title: L10n.t("Tastenkürzel")) {
                Line(title: L10n.t("Halten zum Sprechen, tippen fürs Panel"),
                     detail: hotkeyDetail,
                     detailWarning: model.hotkeyRecording ? model.hotkeyRecordingIsError : model.hotkeyNote != nil,
                     divider: false) {
                    if model.hotkeyRecording {
                        HStack(spacing: 8) {
                            HotkeyRecordingField(caps: model.hotkeyPreviewCaps)
                            QuietButton(title: L10n.t("Abbrechen"), help: L10n.t("Aufnahme des Tastenkürzels abbrechen"), action: model.actions.cancelHotkeyRecording)
                        }
                    } else {
                        HStack(spacing: 5) {
                            ForEach(Array(model.hotkeyCaps.enumerated()), id: \.offset) { index, cap in
                                HotkeyCapView(text: cap, wide: index == model.hotkeyCaps.count - 1 && cap.count > 1)
                            }
                            QuietButton(title: L10n.t("Ändern…"), help: L10n.t("Neues Tastenkürzel aufnehmen"), action: model.actions.startHotkeyRecording).padding(.leading, 6)
                        }
                    }
                }
            }
            Card(title: L10n.t("Sprache der App")) {
                Line(title: L10n.t("Sprache von Voice Drop"), detail: L10n.t("System folgt der Sprache des Macs"), divider: false) {
                    Segmented(
                        options: AppLanguage.allCases.map { ($0, $0 == .system ? "System" : $0 == .german ? "Deutsch" : "English",
                        $0 == .system ? L10n.t("Der Sprache des Macs folgen") : $0 == .german ? L10n.t("Voice Drop auf Deutsch") : L10n.t("Voice Drop auf Englisch")) },
                        selection: model.appLanguage, choose: model.actions.setAppLanguage)
                }
            }
            Card {
                Line(title: L10n.t("Symbol in der Menüleiste"),
                     detail: L10n.t("Ausgeblendet: App erneut öffnen, um hierher zu kommen"), divider: false) {
                    Toggle("", isOn: Binding(get: { model.iconShown }, set: model.actions.setIconShown))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(VDStyle.swiftUIAccent)
                        .help(L10n.t("Symbol in der Menüleiste ein- oder ausblenden"))
                }
                loginItemLines
            }
            Card(title: L10n.t("Voraussetzungen")) {
                ForEach(Array(model.requirements.enumerated()), id: \.element.id) { index, row in
                    RequirementLine(row: row, divider: index > 0, perform: model.actions.requirement)
                }
            }
            Card(title: L10n.t("Berechtigungen")) {
                ForEach(Array(model.permissions.enumerated()), id: \.element.id) { index, row in
                    Line(title: row.title, detail: row.detail, divider: index > 0, leading: {
                        Circle().fill(row.allowed ? VDStyle.swiftUIOk : VDStyle.swiftUIWarning).frame(width: 8, height: 8)
                    }, trailing: {
                        HStack(spacing: 8) {
                            StatusPill(text: row.allowed ? L10n.t("Erlaubt") : L10n.t("Nicht erlaubt"), tone: row.allowed ? .ok : .warning)
                            if let action = row.actionTitle, !row.allowed {
                                QuietButton(title: action, help: L10n.t("Berechtigung erlauben oder in den Systemeinstellungen öffnen")) { model.actions.permission(row.kind) }
                            }
                        }
                    })
                }
            }
        }
    }
}

// MARK: Aufnahme

struct RecordingPage: View {
    @ObservedObject var model: AppModel

    private var systemDefaultTitle: String { L10n.t("Systemstandard") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Aufnahme"), intro: L10n.t("Mikrofon, Panel und Quick Mode."))
            Card(title: L10n.t("Mikrofon")) {
                Line(title: L10n.t("Eingang"), detail: model.microphoneNote, detailWarning: true, divider: false) {
                    Menu {
                        mic(L10n.t("Systemstandard"), on: model.microphoneUID == nil || !model.microphones.contains(where: { $0.uid == model.microphoneUID }), uid: nil)
                        if !model.microphones.isEmpty { Divider() }
                        ForEach(model.microphones, id: \.uid) { device in
                            mic(device.name, on: device.uid == model.microphoneUID, uid: device.uid)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(model.microphoneTitle)
                                .font(.system(size: 12))
                                .foregroundColor(VDStyle.swiftUIText)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(VDStyle.swiftUIFaint)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(maxWidth: 240)
                        .background(RoundedRectangle(cornerRadius: 8).fill(VDStyle.swiftUIControl))
                        .hoverHighlight(radius: 8)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help(L10n.t("Mikrofon wählen"))
                    .fixedSize()
                }
            }
            Card(title: "Panel") {
                Line(title: L10n.t("Beim Öffnen"), detail: L10n.t("Entspricht dem Schloss im Panel"), divider: false) {
                    Segmented(
                        options: [(false, L10n.t("Sofort aufnehmen"), L10n.t("Das Panel nimmt sofort auf, sobald es sich öffnet")),
                                  (true, L10n.t("Halten zum Sprechen"), L10n.t("Das Panel wartet, bis du die Taste hältst"))],
                        selection: model.pushToTalk, choose: model.actions.setPushToTalk)
                }
            }
            Card(title: "Quick Mode") {
                Line(title: L10n.t("Abbrechen"),
                     detail: L10n.t("Während du sprichst und solange der Text noch nicht gesendet ist"), divider: false) {
                    HotkeyCapView(text: "esc", wide: true)
                }
                Line(title: L10n.t("Töne"), detail: L10n.t("Ein kurzer Ton, wenn die Aufnahme startet und endet")) {
                    Toggle("", isOn: Binding(get: { model.chimeEnabled }, set: model.actions.setChimeEnabled))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(VDStyle.swiftUIAccent)
                        .help(L10n.t("Töne beim Start und Ende der Aufnahme"))
                }
                if model.chimeEnabled {
                    Line(title: L10n.t("Beim Start")) {
                        soundMenu(.start, current: model.chimeStartSound)
                    }
                    Line(title: L10n.t("Beim Ende")) {
                        soundMenu(.end, current: model.chimeEndSound)
                    }
                    Line(title: L10n.t("Lautstärke")) {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(get: { model.chimeVolume }, set: model.actions.setChimeVolume),
                                in: ChimeSettings.minimumVolume...1,
                                onEditingChanged: { editing in if !editing { model.actions.previewChime(.start) } })
                                .tint(VDStyle.swiftUIAccent)
                                .frame(width: 150)
                                .help(L10n.t("Lautstärke der Töne"))
                            StatusPill(text: "\(Int((model.chimeVolume * 100).rounded())) %")
                                .frame(minWidth: 44)
                        }
                    }
                }
            }
        }
    }

    /// The system sounds to pick from; picking one plays it.
    private func soundMenu(_ chime: DropMachine.Chime, current: String) -> some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(ChimeSettings.sounds, id: \.self) { name in
                    Button { model.actions.setChimeSound(chime, name) } label: {
                        if name == current { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(current)
                        .font(.system(size: 12))
                        .foregroundColor(VDStyle.swiftUIText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(VDStyle.swiftUIFaint)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(VDStyle.swiftUIControl))
                .hoverHighlight(radius: 8)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help(L10n.t("Ton wählen"))
            .fixedSize()
            Button { model.actions.previewChime(chime) } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 11))
                    .foregroundColor(VDStyle.swiftUISecondary)
                    .frame(width: 26, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7).fill(VDStyle.swiftUIControl))
            }
            .buttonStyle(HoverButtonStyle(radius: 7))
            .help(L10n.t("Ton anhören"))
        }
    }

    private func mic(_ title: String, on: Bool, uid: String?) -> some View {
        Button { model.actions.chooseMicrophone(uid) } label: {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

// MARK: Erkennung

struct RecognitionPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Erkennung"), intro: L10n.t("Wer Sprache in Text verwandelt. Alles bleibt auf diesem Mac."))
            Card(title: L10n.t("Spracherkennung")) {
                ForEach(Array(model.engineRows.enumerated()), id: \.element.id) { index, row in
                    Button { model.actions.chooseEngine(row.choice) } label: {
                        Line(title: row.title, detail: row.detail, divider: index > 0, selected: row.selected, leading: {
                            Radio(on: row.selected)
                        }, trailing: {
                            StatusPill(text: row.pill.label, tone: pillTone(row.pill))
                        })
                    }
                    .buttonStyle(HoverButtonStyle(radius: 0))
                    .help(L10n.t("%@ für die Erkennung wählen", row.title))
                }
                if let note = model.engineNote {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundColor(VDStyle.swiftUIWarning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(VDStyle.swiftUIWarning.opacity(0.12))
                        .overlay(alignment: .top) { Rectangle().fill(VDStyle.swiftUILine).frame(height: 1) }
                }
            }
            if let models = model.requirements.first(where: { $0.kind == .speechModels }) {
                Card {
                    RequirementLine(row: models, divider: false, perform: model.actions.requirement)
                }
            }
            // The language only matters for Apple's recognizer; local models detect it themselves.
            if model.appleInUse {
                Card(title: L10n.t("Sprache")) {
                    Line(title: L10n.t("Sprache"), detail: languageDetail, detailWarning: missingModelNote != nil, divider: false) {
                        Segmented(
                            options: SpeechLanguage.allCases.map { ($0, $0.shortTitle, L10n.t("Erkennung auf %@ stellen", $0.shortTitle)) },
                            selection: model.language, choose: model.actions.chooseLanguage)
                    }
                }
            }
        }
    }

    /// What "Automatisch" means, or which languages Apple has no on-device model for.
    private var languageDetail: String? {
        if let missingModelNote { return missingModelNote }
        guard model.language == .automatic else { return nil }
        return L10n.t("Lokale Modelle erkennen die Sprache selbst, Apple folgt der Sprache des Macs")
    }

    /// "kein Modell auf dem Gerät" for the languages Apple has no on-device model for.
    private var missingModelNote: String? {
        guard model.appleInUse else { return nil }  // a local model doesn't need Apple's
        let missing = SpeechLanguage.allCases.filter { $0 != .automatic && !model.onDeviceLanguages.contains($0) }
        guard !missing.isEmpty else { return nil }
        return missing.map { L10n.t("%@: kein Modell auf dem Gerät", $0.shortTitle) }.joined(separator: " · ")
    }
}

/// The recording state of the hotkey row: a field with an accent border that
/// shows the keys held so far, or a prompt.
private struct HotkeyRecordingField: View {
    let caps: [String]

    var body: some View {
        HStack(spacing: 5) {
            if caps.isEmpty {
                Text(L10n.t("Kombination drücken…"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VDStyle.swiftUISecondary)
            } else {
                ForEach(Array(caps.enumerated()), id: \.offset) { index, cap in
                    HotkeyCapView(text: cap, wide: index == caps.count - 1 && cap.count > 1)
                }
            }
        }
        .frame(minWidth: 150, minHeight: 30)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(VDStyle.swiftUIAccent.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(VDStyle.swiftUIAccent, lineWidth: 1.5))
    }
}

extension GeneralPage {
    /// "Beim Anmelden starten", and, when macOS still waits for the user's
    /// approval, a note with a button to the Login Items pane.
    @ViewBuilder var loginItemLines: some View {
        Line(title: L10n.t("Beim Anmelden starten"),
             detail: model.loginItemNeedsApproval
                ? L10n.t("Wartet auf deine Erlaubnis in den Systemeinstellungen")
                : L10n.t("Voice Drop startet, sobald du dich am Mac anmeldest")) {
            Toggle("", isOn: Binding(get: { model.openAtLogin }, set: model.actions.setOpenAtLogin))
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(VDStyle.swiftUIAccent)
                .help(L10n.t("Voice Drop beim Anmelden automatisch starten"))
        }
        if model.loginItemNeedsApproval {
            Line(title: L10n.t("In den Systemeinstellungen unter Anmeldeobjekte erlauben")) {
                QuietButton(title: L10n.t("Öffnen…"), help: L10n.t("Anmeldeobjekte in den Systemeinstellungen öffnen"),
                            action: model.actions.openLoginItemsSettings)
            }
        }
    }

    /// Under the hotkey row: the recording hint, a problem, or how a tap is told apart.
    var hotkeyDetail: String {
        if model.hotkeyRecording { return model.hotkeyRecordingHint ?? "" }
        return model.hotkeyNote ?? L10n.t("Unter 0,3 s ist ein Tipp")
    }
}

// MARK: Senden an

struct DestinationsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Senden an"), intro: L10n.t("Wohin Sprachnotizen gehen."))
            Card {
                Line(title: orcaTitle, detail: orcaDetail, divider: false, leading: {
                    Circle().fill(model.orcaNotice == nil ? VDStyle.swiftUIOk : VDStyle.swiftUIWarning).frame(width: 8, height: 8)
                }, trailing: {
                    HStack(spacing: 8) {
                        if let action = orcaAction {
                            QuietButton(title: requirementActionTitle(action), help: requirementActionHelp(action)) { model.actions.requirement(action) }
                        }
                        QuietButton(title: L10n.t("Neu prüfen"), help: L10n.t("Orca erneut abfragen"), action: model.actions.recheckOrca)
                    }
                })
            }
            if let notice = model.destinationNotice {
                Text(notice)
                    .font(.system(size: 11.5))
                    .foregroundColor(VDStyle.swiftUIWarning)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 10)
            }
            Card {
                searchField
                group(L10n.t("Favoriten"), model.destinations.favorites, starred: true)
                group(L10n.t("Bots"), model.destinations.bots)
                ForEach(model.destinations.agents, id: \.agent?.label) { agentGroup in
                    group(agentGroup.agent.map { L10n.t("%@-Chats", $0.label) } ?? L10n.t("Weitere Chats"), agentGroup.chats)
                }
                if model.destinations.isEmpty {
                    Text(L10n.t("Nichts gefunden"))
                        .font(.system(size: 12))
                        .foregroundColor(VDStyle.swiftUISecondary)
                        .padding(14)
                }
            }
        }
    }

    /// Download or start Orca, when that is what's missing.
    private var orcaAction: Requirement.Action? {
        model.requirements.first(where: { $0.kind == .orcaInstalled })?.action
            ?? model.requirements.first(where: { $0.kind == .orcaRunning })?.action
    }

    private var orcaTitle: String {
        if model.orcaStatus == .notFound { return L10n.t("Orca nicht gefunden") }
        return model.orcaNotice ?? L10n.t("Orca läuft")
    }

    private var orcaDetail: String {
        if model.orcaStatus == .notFound { return L10n.t("Orca installieren oder den Pfad prüfen") }
        return model.orcaNotice == nil ? L10n.t("Bots und Chats werden von Orca gelesen") : L10n.t("Starte Orca, dann erscheinen alle Chats")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(VDStyle.swiftUIFaint)
            TextField(L10n.t("Chats durchsuchen"), text: $model.destinationQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(VDStyle.swiftUIText)
            if !model.destinationQuery.isEmpty {
                Button { model.destinationQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(VDStyle.swiftUIFaint)
                }
                .buttonStyle(HoverButtonStyle(radius: 6))
                .help(L10n.t("Suche leeren"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(VDStyle.swiftUIControl))
        .padding(10)
    }

    /// One section of the list. Each row picks the destination; the star on
    /// the right adds it to or removes it from the favorites.
    @ViewBuilder private func group(_ title: String, _ items: [Destination], starred: Bool = false) -> some View {
        if !items.isEmpty {
            CardHeader(text: title)
            ForEach(Array(items.enumerated()), id: \.element.address) { index, item in
                let on = item.address == model.currentDestination?.address
                Button { model.actions.chooseDestination(item) } label: {
                    Line(title: item.label, detail: detail(of: item), divider: index > 0, selected: on, leading: {
                        Radio(on: on)
                    }, trailing: {
                        // Badges tell favorites apart; in the other groups the header says it.
                        if starred, let badge = item.badge { BadgeView(badge: badge) }
                        Color.clear.frame(width: 22, height: 1)  // room for the star
                    })
                }
                .buttonStyle(HoverButtonStyle(radius: 0))
                .help(L10n.t("An %@ senden", item.label))
                .overlay(alignment: .trailing) {
                    Button { model.actions.toggleFavorite(item) } label: {
                        Image(systemName: starred ? "star.fill" : "star")
                            .font(.system(size: 12))
                            .foregroundColor(starred ? Color.yellow : VDStyle.swiftUIFaint)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverButtonStyle(radius: 6))
                    .help(starred ? L10n.t("Aus Favoriten entfernen") : L10n.t("Zu Favoriten hinzufügen"))
                    .padding(.trailing, 14)
                }
            }
        }
    }

    /// Workspace · state, or "pausiert" for a paused bot; Orca delivers it as `detail`.
    private func detail(of item: Destination) -> String? {
        guard let detail = item.detail, !detail.isEmpty else { return nil }
        return detail
    }
}

private struct BadgeView: View {
    let badge: DestinationBadge

    var body: some View {
        Text(badge.label)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
            .fixedSize()
    }

    private var color: Color {
        switch badge {
        case .bot: VDStyle.swiftUIAccent
        case .claude: Color(red: 0xE8 / 255, green: 0x9B / 255, blue: 0x6C / 255)
        case .pi: Color(red: 0x59 / 255, green: 0xC7 / 255, blue: 0xFF / 255)
        case .codex: VDStyle.swiftUIOk
        case .other: VDStyle.swiftUISecondary
        }
    }
}

// MARK: Darstellung

struct AppearancePage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Darstellung"), intro: L10n.t("Wie das Panel aussieht."))
            Card(title: L10n.t("Transparenz des Panels")) {
                HStack(spacing: 12) {
                    Slider(
                        value: Binding(get: { model.transparency }, set: model.actions.setTransparency),
                        in: 0...PanelAppearance.maxTransparency)
                        .tint(VDStyle.swiftUIAccent)
                        .help(L10n.t("Transparenz des Panels einstellen"))
                    StatusPill(text: "\(Int((model.transparency * 100).rounded())) %")
                        .frame(minWidth: 44)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                preview
            }
        }
    }

    /// A mini panel over the brand gradient; only the background takes the transparency.
    private var preview: some View {
        ZStack {
            LinearGradient(colors: VDStyle.swiftUIGradient, startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 9) {
                Circle().fill(VDStyle.swiftUIRecording).frame(width: 9, height: 9)
                Text(L10n.t("Bitte morgen den Termin bestätigen…"))
                    .font(.system(size: 12.5))
                    .foregroundColor(VDStyle.swiftUIText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: 320)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(nsColor: NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 32 / 255, alpha: 1)))
                    .opacity(PanelAppearance.opacity(transparency: model.transparency)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(VDStyle.swiftUILine, lineWidth: 1))
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: VDStyle.rowRadius))
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

// MARK: Über

struct AboutPage: View {
    @ObservedObject var model: AppModel

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L10n.t("Über Voice Drop"), intro: L10n.t("Version %@ · Sprachnotizen für deine Orca-Agenten.", version))
            Card {
                Line(title: L10n.t("Datenschutz"), detail: L10n.t("Erkennung nur auf diesem Mac. Kein Netz, keine Telemetrie."), divider: false) { EmptyView() }
                Line(title: L10n.t("Lizenzen"), detail: "transcribe.cpp, ggml (MIT) · miniz · Silero VAD") {
                    QuietButton(title: L10n.t("Anzeigen"), help: L10n.t("Lizenzen im Finder zeigen"), action: model.actions.revealLicenses)
                }
                Line(title: L10n.t("Fehlerprotokoll"), detail: "~/Library/Logs/VoiceDrop.log") {
                    QuietButton(title: L10n.t("Im Finder"), help: L10n.t("Fehlerprotokoll im Finder zeigen"), action: model.actions.revealErrorLog)
                }
            }
            Card {
                Line(title: L10n.t("Sprachprotokoll (Fehlersuche)"),
                     detail: L10n.t("Zeichnet auf, was du sagst. Nur auf diesem Mac."), divider: false) {
                    Toggle("", isOn: Binding(get: { model.debugSpeech }, set: model.actions.setDebugSpeech))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .tint(VDStyle.swiftUIAccent)
                        .help(L10n.t("Sprachprotokoll ein- oder ausschalten"))
                }
            }
            Card(title: L10n.t("Unterstützen")) {
                Line(title: L10n.t("Gefällt dir Voice Drop?"), detail: L10n.t("Spendier mir einen Kaffee"), divider: false) {
                    QuietButton(title: "Buy Me a Coffee", help: L10n.t("buymeacoffee.com im Browser öffnen"), symbol: "cup.and.saucer.fill") { model.actions.openLink(.buyMeACoffee) }
                }
                Line(title: "Tobias Plewka", detail: L10n.t("Fragen, Ideen, Feedback")) {
                    QuietButton(title: "LinkedIn", help: L10n.t("LinkedIn-Profil im Browser öffnen")) { model.actions.openLink(.linkedIn) }
                }
            }
            Card {
                Line(title: L10n.t("Quellcode"), detail: L10n.t("tobitron11/voice-drop · Updates, Fehler melden, mitmachen"), divider: false) {
                    QuietButton(title: "GitHub", help: L10n.t("Repository auf GitHub öffnen"),
                                symbol: "chevron.left.forwardslash.chevron.right") { model.actions.openLink(.repository) }
                }
            }
        }
    }
}
