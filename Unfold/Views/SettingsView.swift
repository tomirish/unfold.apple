import SwiftUI
import UnfoldKit

/// The pages behind the rows of Settings, in their order.
enum SettingsPage: Hashable {
    case playback, sleep, downloads, appearance, account

    var title: String {
        switch self {
        case .playback: "Playback"
        case .sleep: "Sleep Timer"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .account: "Account"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .sleep: "moon.zzz"
        case .downloads: "arrow.down.circle"
        case .appearance: "paintpalette"
        case .account: "person.crop.circle"
        }
    }
}

/// A row for each group of settings, and one for the account. A row opens its page; in a wide window the two are side by side, as in the Library, and the rows can be put away.
struct SettingsView: View {
    let client: ABSClient
    @Bindable var navigation: Navigation
    /// Room for the page beside the rows.
    let isWide: Bool

    /// Beside the rows there is always a page.
    private var chosen: SettingsPage { navigation.settingsPage ?? .playback }

    private var isListAway: Bool { isWide && navigation.areSettingsRowsHidden }

    private var pushed: Binding<SettingsPage?> {
        Binding(get: { isWide ? nil : navigation.settingsPage }, set: { if !isWide { navigation.settingsPage = $0 } })
    }

    var body: some View {
        let _ = Redraws.count("SettingsView")
        ListBesidePage(isWide: isWide, isListAway: isListAway) {
            NavigationStack {
                SettingsRows(chosen: isWide ? chosen : nil) { navigation.settingsPage = $0 }
                    // As in the Library: the room of the menu at the side.
                    .ignoresSafeArea(isWide ? .container : [], edges: .trailing)
                    .toolbar { if isWide, !isListAway { listButton } }
                    .navigationDestination(item: pushed) { page($0) }
            }
        } page: {
            NavigationStack {
                page(chosen).toolbar { if isListAway { listButton } }
            }
            .id(chosen)
        }
    }

    private var listButton: SideListButton { SideListButton(isListAway: $navigation.areSettingsRowsHidden) }

    private func page(_ page: SettingsPage) -> some View { SettingsPageView(page: page, client: client) { navigation.showDownloads() } }
}

private struct SettingsRows: View {
    let chosen: SettingsPage?
    let open: (SettingsPage) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsCards {
            Section {
                row(.playback)
                row(.sleep)
                row(.downloads, value: downloads)
                row(.appearance)
            }
            Section {
                AccountRow(isChosen: chosen == .account) { open(.account) }
                if app.signInNeeded {
                    Button("Sign In Again") { app.isAskingToSignIn = true }
                }
            } footer: {
                Text(about).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
    }

    /// Which versions these are, in the words a question about them needs.
    private var about: String {
        let info = Bundle.main.infoDictionary
        let unfold = "Unfold \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
        return [unfold, app.serverVersion.map { "Audiobookshelf \($0)" }].compactMap(\.self).joined(separator: " · ")
            + "\nUnfold is an independent app, not made by the Audiobookshelf project."
    }

    private func row(_ page: SettingsPage, value: String? = nil) -> some View {
        SettingsRow(title: page.title, symbol: page.symbol, isChosen: page == chosen) { open(page) } value: { value.map { Text($0) } }
    }

    private var downloads: String {
        let books = app.downloads.downloaded
        guard !books.isEmpty else { return "None" }
        return books.reduce(0) { $0 + app.downloadStore.size(of: $1) }.formatted(.byteCount(style: .file))
    }
}

struct SettingsRow<Value: View>: View {
    let title: String
    let symbol: String
    var isChosen = false
    let open: () -> Void
    @ViewBuilder let value: Value

    var body: some View {
        Button(action: open) {
            HStack {
                Label {
                    LabeledContent(title) { value.foregroundStyle(.secondary) }
                } icon: {
                    Image(systemName: symbol).foregroundStyle(.tint)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .listRowBackground(isChosen ? Color.card.overlay(.tint.opacity(0.14)) : nil)
    }
}
