import AppKit
import SwiftUI
import VoiceDropCore

/// Dark glass behind SwiftUI content: the system blur, tinted like the panel.
struct GlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A key cap as in the mockup: small rounded square, a thicker bottom edge.
struct HotkeyCapView: View {
    let text: String
    var wide = false

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(VDStyle.swiftUIText)
            .frame(minWidth: wide ? 58 : 26, minHeight: 26)
            .padding(.horizontal, 7)
            .background(
                RoundedRectangle(cornerRadius: 7).fill(VDStyle.swiftUICard))
            .overlay(
                RoundedRectangle(cornerRadius: 7).stroke(VDStyle.swiftUILine, lineWidth: 1))
            .overlay(alignment: .bottom) {
                Rectangle().fill(VDStyle.swiftUILine).frame(height: 1).padding(.horizontal, 4)
            }
            .fixedSize()
    }
}

/// A rounded status pill ("Geladen").
struct StatusPill: View {
    enum Tone { case neutral, ok, warning }
    let text: String
    var tone: Tone = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .lineLimit(1)
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(fill))
            .fixedSize()
    }

    private var color: Color {
        switch tone {
        case .neutral: VDStyle.swiftUISecondary
        case .ok: VDStyle.swiftUIOk
        case .warning: VDStyle.swiftUIWarning
        }
    }

    private var fill: Color {
        switch tone {
        case .neutral: VDStyle.swiftUIControl
        case .ok: VDStyle.swiftUIOk.opacity(0.16)
        case .warning: VDStyle.swiftUIWarning.opacity(0.16)
        }
    }
}

/// The popover under the menu bar icon. Reads `AppModel`, changes things only
/// through `model.actions`. Starts no audio input.
struct PopoverView: View {
    @ObservedObject var model: AppModel

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let notice = model.orcaNotice {
                alert(notice)
            }
            keys
            VStack(spacing: 7) {
                destinationRow
                engineRow
                microphoneRow
            }
            footer
        }
        .padding(14)
        .frame(width: Self.width)
        .background(
            ZStack {
                GlassBackground()
                Color(nsColor: VDStyle.glassTint)
            })
        .clipShape(RoundedRectangle(cornerRadius: VDStyle.popoverRadius))
        .overlay(RoundedRectangle(cornerRadius: VDStyle.popoverRadius).stroke(VDStyle.swiftUILine, lineWidth: 1))
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(dotColor.opacity(0.2), lineWidth: 4))
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.status.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(VDStyle.swiftUIText)
                Text(model.status.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(VDStyle.swiftUISecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var dotColor: Color {
        switch model.status.tone {
        case .ok: VDStyle.swiftUIOk
        case .recording: VDStyle.swiftUIRecording
        case .warning: VDStyle.swiftUIWarning
        }
    }

    /// Download or start Orca, whichever is missing; nil while it is only being
    /// checked, or when a path set by hand is wrong (then "Neu prüfen" after fixing it).
    private var orcaAction: Requirement.Action? {
        if model.orcaStatus == .notFound, model.orcaPathIsCustom { return nil }
        return model.requirements.first(where: { $0.kind == .orcaInstalled })?.action
            ?? model.requirements.first(where: { $0.kind == .orcaRunning })?.action
    }

    private func alert(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
            Text(model.orcaStatus != .notFound ? L10n.t("Starte Orca, dann ist alles bereit.")
                 : model.orcaPathIsCustom ? L10n.t("Kein Orca unter dem eingestellten Pfad.")
                 : L10n.t("Voice Drop sendet über Orca. Installiere es zuerst."))
                .font(.system(size: 12))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if let action = orcaAction { model.actions.requirement(action) } else { model.actions.recheckOrca() }
            } label: {
                Text(orcaAction.map(requirementActionTitle) ?? L10n.t("Neu prüfen"))
                    .font(.system(size: 12))
                    .foregroundColor(VDStyle.swiftUIText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(VDStyle.swiftUIControl))
            }
            .buttonStyle(HoverButtonStyle())
            .help(orcaAction.map(requirementActionHelp) ?? L10n.t("Orca erneut abfragen"))
        }
        .foregroundColor(VDStyle.swiftUIWarning)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: VDStyle.rowRadius).fill(VDStyle.swiftUIWarning.opacity(0.14)))
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: Hotkey

    private var keys: some View {
        HStack(spacing: 5) {
            ForEach(Array(model.hotkeyCaps.enumerated()), id: \.offset) { index, cap in
                HotkeyCapView(text: cap, wide: index == model.hotkeyCaps.count - 1 && cap.count > 1)
            }
            if let note = model.hotkeyNote {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundColor(VDStyle.swiftUIWarning)
                    .lineLimit(2)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    // MARK: Rows

    private func row<Trailing: View>(
        color: Color, symbol: String, title: String, detail: String, detailWarning: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(color))
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VDStyle.swiftUIText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundColor(detailWarning ? VDStyle.swiftUIWarning : VDStyle.swiftUISecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: VDStyle.rowRadius).fill(VDStyle.swiftUICard))
        .overlay(RoundedRectangle(cornerRadius: VDStyle.rowRadius).stroke(VDStyle.swiftUILine, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: VDStyle.rowRadius))
        .hoverHighlight(radius: VDStyle.rowRadius)
    }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(VDStyle.swiftUIFaint)
    }

    private func checked(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    // MARK: Senden an

    private func menuTitle(_ d: Destination) -> String {
        d.kind == .bot ? "bot:" + d.label : d.label
    }

    private var destinationRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                let list = model.destinations
                let current = model.currentDestination
                let known = Set((list.favorites + list.bots).map(\.address))
                if !list.favorites.isEmpty {
                    Section(L10n.t("Favoriten")) {
                        ForEach(list.favorites, id: \.address) { item in
                            checked(menuTitle(item), item.address == current?.address) { model.actions.chooseDestination(item) }
                        }
                    }
                }
                if !list.bots.isEmpty {
                    Section(L10n.t("Bots")) {
                        ForEach(list.bots, id: \.address) { bot in
                            checked(menuTitle(bot), bot.address == current?.address) { model.actions.chooseDestination(bot) }
                        }
                    }
                }
                // The chosen chat still shows as the current choice when it is neither.
                if let current, !known.contains(current.address) {
                    if !known.isEmpty { Divider() }
                    checked(current.label, true) { model.actions.chooseDestination(current) }
                }
                if !known.isEmpty || current != nil { Divider() }
                Button(L10n.t("Weitere…")) { model.actions.openSettings(.destinations) }
            } label: {
                row(color: Color(red: 0x2F / 255, green: 0x9B / 255, blue: 0xFF / 255), symbol: "paperplane.fill",
                    title: model.currentDestination?.label ?? L10n.t("Empfänger wählen"), detail: L10n.t("Senden an")) { chevron }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help(L10n.t("Wohin Sprachnotizen gehen, wählen"))
            if let notice = model.destinationNotice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundColor(VDStyle.swiftUIWarning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: Erkennung

    private var engineRow: some View {
        let selected = model.selectedEngineRow
        return Menu {
            ForEach(model.engineRows) { engine in
                checked(engine.title, engine.selected) { model.actions.chooseEngine(engine.choice) }
            }
            // The language only matters for Apple's recognizer.
            if model.appleInUse {
                Divider()
                ForEach(SpeechLanguage.allCases, id: \.rawValue) { language in
                    let title = model.onDeviceLanguages.contains(language) ? language.menuTitle : L10n.t("%@ – kein Modell auf dem Gerät", language.menuTitle)
                    checked(title, language == model.language) { model.actions.chooseLanguage(language) }
                }
            }
        } label: {
            row(color: Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0xFF / 255), symbol: "waveform",
                title: model.engineNote != nil ? "Apple" : (selected?.title ?? "Apple"),
                detail: model.engineNote != nil || !model.appleInUse ? L10n.t("Erkennung") : L10n.t("Erkennung · %@", model.language.shortTitle)) {
                if model.engineNote != nil {
                    StatusPill(text: L10n.t("Apple wird benutzt"), tone: .warning)
                } else if let pill = selected?.pill {
                    StatusPill(text: pill.label, tone: pill == .loaded ? .ok : (pill == .failed ? .warning : .neutral))
                }
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .help(L10n.t("Spracherkennung wählen"))
    }

    // MARK: Mikrofon

    private var microphoneRow: some View {
        Menu {
            checked(L10n.t("Systemstandard"), model.microphoneUID == nil || !model.microphones.contains(where: { $0.uid == model.microphoneUID })) {
                model.actions.chooseMicrophone(nil)
            }
            if !model.microphones.isEmpty { Divider() }
            ForEach(model.microphones, id: \.uid) { device in
                checked(device.name, device.uid == model.microphoneUID) { model.actions.chooseMicrophone(device.uid) }
            }
        } label: {
            row(color: Color(nsColor: VDStyle.recording), symbol: "mic.fill",
                title: model.microphoneTitle, detail: model.microphoneNote ?? L10n.t("Mikrofon"),
                detailWarning: model.microphoneNote != nil) { chevron }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .help(L10n.t("Mikrofon wählen"))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            footerButton(L10n.t("Einstellungen…"), help: L10n.t("Einstellungen öffnen")) { model.actions.openSettings(nil) }
            footerButton(L10n.t("Beenden"), help: L10n.t("Voice Drop beenden"), action: model.actions.quit)
        }
        .padding(.top, 10)
    }

    private func footerButton(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(VDStyle.swiftUIText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(VDStyle.swiftUIControl))
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
    }
}
