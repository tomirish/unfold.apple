import PhotosUI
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
        PlainRows {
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
        .toolbarTitleDisplayMode(.inlineLarge)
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
        .listRowBackground(isChosen ? AnyView(Rectangle().fill(.tint.opacity(0.14))) : AnyView(Color(.systemBackground)))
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
