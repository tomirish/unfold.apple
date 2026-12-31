import SwiftUI
import UnfoldKit

/// The pages behind the rows of Settings, in their order.
enum SettingsPage: Hashable {
    case playback, sleep, downloads, appearance, server, about

    var title: String {
        switch self {
        case .playback: "Playback"
        case .sleep: "Sleep Timer"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .server: "Server"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .sleep: "moon.zzz"
        case .downloads: "arrow.down.circle"
        case .appearance: "paintpalette"
        case .server: "server.rack"
        case .about: "info.circle"
        }
    }
}

/// Settings in a wide window: a row for each group of them, one for the server and one about the app, and beside them the page of the row that was chosen,
/// Playback at first. The rows can be put away, as in the Library.
struct SettingsView: View {
    let client: ABSClient
    @Bindable var navigation: Navigation

    /// Beside the rows there is always a page.
    private var chosen: SettingsPage { navigation.settingsPage ?? .playback }

    var body: some View {
        let _ = Redraws.count("SettingsView")
        ListBesidePage(isWide: true, isListAway: navigation.areSettingsRowsHidden) {
            NavigationStack {
                SettingsRows(chosen: chosen) { navigation.openSettings($0) }
                    // As in the Library: the room of the menu at the side.
                    .ignoresSafeArea(.container, edges: .trailing)
                    .toolbar { if !navigation.areSettingsRowsHidden { listButton } }
            }
        } page: {
            NavigationStack {
                SettingsPageView(page: chosen, client: client) { navigation.showDownloads() }
                    .toolbar {
                        if navigation.areSettingsRowsHidden { listButton }
                        // Back to Profile. The system has no button for it: this is the first page here.
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Back", systemImage: "chevron.backward") { navigation.profilePath = [] }
                        }
                    }
            }
            .id(chosen)
        }
    }

    private var listButton: SideListButton { SideListButton(isListAway: $navigation.areSettingsRowsHidden) }
}

/// The rows of Settings or one of their pages, on top of Profile.
struct SettingsStop: View {
    let page: SettingsPage?
    let client: ABSClient
    @Environment(Navigation.self) private var navigation

    var body: some View {
        if let page {
            SettingsPageView(page: page, client: client) { navigation.showDownloads() }
        } else {
            SettingsRows(chosen: nil) { navigation.openSettings($0) }
        }
    }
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
                ServerRow(isChosen: chosen == .server) { open(.server) }
                if app.signInNeeded {
                    Button("Sign In Again") { app.isAskingToSignIn = true }
                }
                row(.about)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
    }

    private func row(_ page: SettingsPage, value: String? = nil) -> some View {
        SettingsRow(title: page.title, symbol: page.symbol, isChosen: page == chosen) { open(page) } value: { value.map { Text($0) } }
            .accessibilityValue(value ?? "")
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
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button(action: open) {
            HStack {
                let words = LabeledContent(title) { value.foregroundStyle(.secondary) }
                // Beside the symbol the largest words would be broken.
                if type.isAccessibilitySize {
                    words
                } else {
                    Label { words } icon: { Image(systemName: symbol).foregroundStyle(.tint).accessibilityHidden(true) }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        // With no value beside it the row would have no name.
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .listRowBackground(isChosen ? Color.card.overlay(.tint.opacity(0.14)) : nil)
    }
}
