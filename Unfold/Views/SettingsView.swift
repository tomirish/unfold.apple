import PhotosUI
import SwiftUI
import UnfoldKit

/// The pages behind the rows of Settings, in their order.
enum SettingsPage: Hashable {
    case account
    case playback, sleep, downloads, appearance
    case users, about

    var title: String {
        switch self {
        case .account: "Account"
        case .playback: "Playback"
        case .sleep: "Sleep Timer"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .users: "Users"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .account: "person.crop.circle"
        case .playback: "play.circle"
        case .sleep: "moon.zzz"
        case .downloads: "arrow.down.circle"
        case .appearance: "paintpalette"
        case .users: "person.2"
        case .about: "info.circle"
        }
    }
}

/// The account, and a row for each group of settings. A row opens its page; in a wide window the two are side by side, as in the Library, and the rows can be put away.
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
    @State private var refused: [String] = []

    var body: some View {
        PlainRows {
            Section {
                AccountRow(isChosen: chosen == .account) { open(.account) }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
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
                row(.playback)
                row(.sleep)
                row(.downloads, value: downloads)
                row(.appearance)
            }
            Section {
                SyncRow()
                if app.credentials?.isAdmin == true { row(.users) }
                row(.about)
            }
        }
        .onAppear { refused = app.downloadStore.refusedBooks }
        .navigationTitle("Settings")
        .toolbarTitleDisplayMode(.inlineLarge)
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
        .listRowBackground(isChosen ? AnyView(Rectangle().fill(.tint.opacity(0.14))) : AnyView(Color(.systemBackground)))
    }
}

/// Whose account this is, on which server.
private struct AccountRow: View {
    let isChosen: Bool
    let open: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Button(action: open) {
            RowStack {
                PhotoCircle(picture: app.photo?.picture, name: app.credentials?.username ?? "", size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.credentials?.username ?? "").font(.title3.bold())
                    Text(app.credentials?.server.host ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(isChosen ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(Color(.secondarySystemBackground)), in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Your photo, your server and Sign Out")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The circle on top of Account. A tap opens Apple's photo picker, which shows Unfold the chosen photo and no
/// other; with a photo there it asks first whether to change or remove it.
struct PhotoButton: View {
    @Bindable var photo: ProfilePhoto
    let name: String
    @State private var isChoosing = false
    @State private var item: PhotosPickerItem?
    @ScaledMetric(relativeTo: .title) private var scaled: CGFloat = 104
    private var size: CGFloat { min(scaled, 160) }

    var body: some View {
        Group {
            if photo.picture == nil {
                Button { isChoosing = true } label: { label("Choose Photo") }
            } else {
                Menu {
                    Button("Choose Photo", systemImage: "photo") { isChoosing = true }
                    Button("Remove Photo", systemImage: "trash", role: .destructive) { Task { await photo.remove() } }
                } label: {
                    label("Change Photo")
                }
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

    private func label(_ words: String) -> some View {
        VStack(spacing: 10) {
            PhotoCircle(picture: photo.picture, name: name, size: size)
            Text(words).font(.subheadline).foregroundStyle(.tint)
        }
        .contentShape(.rect)
    }
}

/// The person's photo, or the first letter of their name.
private struct PhotoCircle: View {
    let picture: CGImage?
    let name: String
    let size: CGFloat

    var body: some View {
        Circle().fill(.tint.opacity(0.22))
            .overlay {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFill().clipShape(.circle)
                } else {
                    Text(name.prefix(1).uppercased()).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.tint)
                }
            }
            .overlay { Circle().stroke(.tint, lineWidth: size > 80 ? 3 : 2) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
