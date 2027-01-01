import AppKit
import VoiceDropCore
import SwiftUI

/// The settings window's content: a sidebar with the six pages and the page
/// itself, on dark glass. Reads `AppModel`, changes things only through
/// `model.actions`. Starts no audio input.
struct SettingsView: View {
    @ObservedObject var model: AppModel

    static let size = CGSize(width: 760, height: 520)
    static let sidebarWidth: CGFloat = 200

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
                .background(Color(nsColor: VDStyle.sidebarBackground))
                .overlay(alignment: .trailing) {
                    Rectangle().fill(VDStyle.swiftUILine).frame(width: 1)
                }
            ScrollView {
                page
                    .padding(.horizontal, 26)
                    .padding(.top, 44)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: VDStyle.windowBackground))
        .preferredColorScheme(.dark)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                Image(nsImage: DropIcon.idle())
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .foregroundColor(VDStyle.swiftUIText)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Voice Drop")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(VDStyle.swiftUIText)
                    Text(L10n.t("Einstellungen"))
                        .font(.system(size: 11))
                        .foregroundColor(VDStyle.swiftUISecondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 38)
            .padding(.bottom, 14)

            ForEach(SettingsPage.allCases) { item in
                sidebarRow(item)
            }
            Spacer(minLength: 0)
            Button(action: model.actions.quit) {
                HStack(spacing: 7) {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.t("Voice Drop beenden"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(VDStyle.swiftUIText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 9).fill(VDStyle.swiftUIControl))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(VDStyle.swiftUILine, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(HoverButtonStyle(radius: 9))
            .keyboardShortcut("q", modifiers: .command)
            .help(L10n.t("Voice Drop beenden (⌘Q)"))
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 18)
    }

    private func sidebarRow(_ item: SettingsPage) -> some View {
        let on = model.page == item
        return Button {
            model.page = item
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(item.tileColor))
                Text(item.title)
                    .font(.system(size: 13))
                    .foregroundColor(VDStyle.swiftUIText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.white.opacity(0.12) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(HoverButtonStyle(radius: 8))
        .help(L10n.t("Seite „%@“ öffnen", item.title))
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch model.page {
        case .general: GeneralPage(model: model)
        case .recording: RecordingPage(model: model)
        case .recognition: RecognitionPage(model: model)
        case .destinations: DestinationsPage(model: model)
        case .appearance: AppearancePage(model: model)
        case .about: AboutPage(model: model)
        }
    }
}
