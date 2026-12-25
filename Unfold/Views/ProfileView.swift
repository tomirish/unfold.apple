import PhotosUI
import SwiftUI
import UnfoldKit

/// The pages behind the rows of Profile, in their order.
enum ProfilePage: Hashable {
    case downloads, bookmarks, recent
    case playback, sleep, upNext, appearance
    case account, users, help

    var title: String {
        switch self {
        case .downloads: "Downloads"
        case .bookmarks: "Bookmarks"
        case .recent: "Recent Listening"
        case .playback: "Playback"
        case .sleep: "Sleep Timer"
        case .upNext: "Up Next"
        case .appearance: "Appearance"
        case .account: "Account"
        case .users: "Users"
        case .help: "Help and About"
        }
    }

    var symbol: String {
        switch self {
        case .downloads: "arrow.down.circle"
        case .bookmarks: "bookmark"
        case .recent: "clock.arrow.circlepath"
        case .playback: "play.circle"
        case .sleep: "moon.zzz"
        case .upNext: PlayerPanel.upNext.symbol
        case .appearance: "paintpalette"
        case .account: "person.crop.circle"
        case .users: "person.2"
        case .help: "questionmark.circle"
        }
    }
}

/// The person and their listening, and a row for each of their things and settings. A row opens its
/// page; in a wide window the two are side by side, as in the Library, and the rows can be put away.
struct ProfileView: View {
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    /// Room for the page beside the rows.
    let isWide: Bool

    /// Beside the rows there is always a page.
    private var chosen: ProfilePage { navigation.profilePage ?? .downloads }

    private var isListAway: Bool { isWide && navigation.areProfileRowsHidden }

    private var pushed: Binding<ProfilePage?> {
        Binding(get: { isWide ? nil : navigation.profilePage }, set: { if !isWide { navigation.profilePage = $0 } })
    }

    var body: some View {
        let _ = Redraws.count("ProfileView")
        ListBesidePage(isWide: isWide, isListAway: isListAway) {
            NavigationStack {
                ProfileRows(chosen: isWide ? chosen : nil) { navigation.profilePage = $0 }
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

    private var listButton: SideListButton { SideListButton(isListAway: $navigation.areProfileRowsHidden) }

    private func page(_ page: ProfilePage) -> some View { ProfilePageView(page: page, player: player, client: client) }
}

private struct ProfileRows: View {
    let chosen: ProfilePage?
    let open: (ProfilePage) -> Void
    @Environment(AppModel.self) private var app
    @State private var refused: [String] = []

    var body: some View {
        PlainRows {
            Section {
                ProfileHead()
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                if app.signInNeeded {
                    Button("Sign In Again") { app.isAskingToSignIn = true }
                }
            }
            .listSectionSeparator(.hidden, edges: .top)
            if !refused.isEmpty {
                Section {
                    ForEach(refused, id: \.self) { Text($0) }
                } header: {
                    Text("Not Taken by Your Server")
                } footer: {
                    Text("Your server won't take the listening for these books. They may have been deleted there, or this account can't open them now. It is safe on this device, and Unfold tries again once a day.")
                }
            }
            Section {
                row(.downloads, value: downloads)
                row(.bookmarks)
                row(.recent)
            }
            Section {
                row(.playback)
                row(.sleep)
                row(.upNext)
                row(.appearance)
            }
            Section {
                row(.account)
                if app.credentials?.isAdmin == true { row(.users) }
                row(.help)
            }
        }
        .onAppear { refused = app.downloadStore.refusedBooks }
        .navigationTitle("Profile")
        .toolbarTitleDisplayMode(.inlineLarge)
        // Alone the rows need no bar. Beside a page it has the button that puts them away.
        .toolbar(chosen == nil ? .hidden : .visible, for: .navigationBar)
    }

    private func row(_ page: ProfilePage, value: String? = nil) -> some View {
        ProfileRow(page: page, value: value, isChosen: page == chosen) { open(page) }
    }

    private var downloads: String {
        let books = app.downloads.downloaded
        guard !books.isEmpty else { return "None" }
        return books.reduce(0) { $0 + app.downloadStore.size(of: $1) }.formatted(.byteCount(style: .file))
    }
}

private struct ProfileRow: View {
    let page: ProfilePage
    let value: String?
    let isChosen: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Label {
                    if let value {
                        LabeledContent(page.title) { Text(value).foregroundStyle(.secondary) }
                    } else {
                        Text(page.title)
                    }
                } icon: {
                    Image(systemName: page.symbol).foregroundStyle(.tint)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .listRowBackground(isChosen ? AnyView(Rectangle().fill(.tint.opacity(0.14))) : AnyView(Color(.systemBackground)))
    }
}

/// The photo or the initial, the name and the server, and the year in three figures.
private struct ProfileHead: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            if let photo = app.photo { PhotoButton(photo: photo, name: app.credentials?.username ?? "") }
            Text(app.credentials?.username ?? "").font(.title2.bold()).padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(app.credentials?.server.host ?? "").font(.subheadline).foregroundStyle(.secondary).padding(.top, 2)
            Figures(tiles: app.stats?.summary?.yearInFigures ?? []).padding(.top, 22)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 22)
        .task { await app.stats?.open() }
    }
}

extension ListeningSummary {
    /// The books and the hours of the year Stats shows, and the days in a row. Nothing when there is
    /// nothing to say.
    var yearInFigures: [Tile] {
        guard !isEmpty, !isUnreadable, let streak else { return [] }
        let isThisYear = year.year == today.year, listened = Tile(hours: year.seconds, name: "")
        return [finished.map { Tile(value: "\($0.count)", name: isThisYear ? "Books This Year" : "Books in \(year.year)") },
                Tile(value: listened.value, spoken: "\(listened.spoken) listened", name: isThisYear ? "This Year" : "In \(year.year)"),
                Tile(value: count(streak, "day"), name: "In a Row")].compactMap(\.self)
    }
}

/// Figures side by side in the middle, or one under another when the text is large.
private struct Figures: View {
    let tiles: [Tile]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            ForEach(tiles, id: \.name) { tile in
                VStack(spacing: 4) {
                    Text(tile.value).font(.title2.bold())
                    Text(tile.name).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(tile.name), \(tile.spoken)")
            }
        }
    }
}

/// The circle at the top. A tap opens Apple's photo picker, which shows Unfold the chosen photo and no
/// other; with a photo there it asks first whether to change or remove it.
private struct PhotoButton: View {
    @Bindable var photo: ProfilePhoto
    let name: String
    @State private var isChoosing = false
    @State private var item: PhotosPickerItem?
    @ScaledMetric(relativeTo: .title) private var scaled: CGFloat = 104
    private var size: CGFloat { min(scaled, 160) }

    var body: some View {
        Group {
            if photo.picture == nil {
                Button { isChoosing = true } label: { circle }
                    .accessibilityLabel("Choose Photo")
            } else {
                Menu {
                    Button("Choose Photo", systemImage: "photo") { isChoosing = true }
                    Button("Remove Photo", systemImage: "trash", role: .destructive) { Task { await photo.remove() } }
                } label: {
                    circle
                }
                .accessibilityLabel("Your Photo")
            }
        }
        .buttonStyle(.plain)
        .photosPicker(isPresented: $isChoosing, selection: $item, matching: .images)
        .onChange(of: item) { _, chosen in
            guard let chosen else { return }
            // The same photo can be chosen again.
            item = nil
            Task { await photo.choose { try await chosen.loadTransferable(type: Data.self) } }
        }
        .alert("Can't Use That Photo", isPresented: Binding(get: { photo.problem != nil }, set: { if !$0 { photo.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(photo.problem ?? "")
        }
    }

    private var circle: some View {
        Circle().fill(.tint.opacity(0.22))
            .overlay {
                if let picture = photo.picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFill().clipShape(.circle)
                } else {
                    Text(name.prefix(1).uppercased()).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.tint)
                }
            }
            .overlay { Circle().stroke(.tint, lineWidth: 3) }
            .frame(width: size, height: size)
            .contentShape(.circle)
    }
}
