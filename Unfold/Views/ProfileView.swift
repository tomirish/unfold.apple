import PhotosUI
import SwiftUI
import UnfoldKit

/// What opens on top of Profile.
enum ProfileStop: Hashable {
    case book(String), stats, finishedBooks
}

/// Profile, and what is opened from it.
struct ProfileTab: View {
    let library: LibraryModel
    let player: Player
    let client: ABSClient
    @Bindable var navigation: Navigation
    let openPlayer: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack(path: $navigation.profilePath) {
            if let stats = app.stats {
                ProfileView(client: client, library: library, model: stats, strip: navigation.recentStrip) { stop in
                    switch stop {
                    case .book(let id): navigation.profilePath.append(.book(id))
                    case .stats: navigation.profilePath.append(.stats)
                    case .finishedBooks: navigation.profilePath.append(.finishedBooks)
                    }
                }
                .windowTitle("Profile")
                .navigationDestination(for: LibraryStop.self) { stop in
                    if let browse = app.browse {
                        LibraryStopPage(stop: stop, tools: LibraryTools(library: library, browse: browse, player: player, client: client) {
                            navigation.profilePath.append($0)
                        }, path: $navigation.profilePath, openPlayer: openPlayer)
                    }
                }
            }
        }
    }
}

/// Who is signed in and their books: the photo, three numbers, the way to Listening Stats, and the books they listened to
/// last. On an iPad, and an open Duo held sideways, the books are at the right. Nothing is set here but the photo.
struct ProfileView: View {
    let client: ABSClient
    let library: LibraryModel
    let model: StatsModel
    let strip: StripPlace
    let open: (ProfileStop) -> Void
    @State private var recap: ListeningRecap?
    @State private var place = HalfPlace()
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    private var isWide: Bool { place.hasRoomForTwo && !type.isAccessibilitySize }

    var body: some View {
        ScrollView {
            Group {
                if isWide {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 22) {
                            person
                            statsRow
                        }
                        .frame(width: place.crease - 12)
                        VStack(spacing: 12) { books }.padding(.leading, 24).padding(.top, 12)
                    }
                } else {
                    // On a closed Duo the title under the strip has to end above the small player.
                    VStack(spacing: 16) {
                        person
                        statsRow
                        VStack(spacing: 12) { books }
                    }
                }
            }
            // As wide as the page offers, and never as wide as what is in it: the halves are laid out for this width.
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGRect.self) { CGRect(x: $0.frame(in: .global).minX, y: 0, width: $0.size.width, height: 0) } action: { place = HalfPlace($0) }
            .padding(.horizontal)
            .padding(.bottom, 24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .task { await model.open() }
        .refreshable {
            await library.refreshPlaces()
            await model.load()
        }
        .follows(library, model, in: $recap)
    }

    // MARK: The person

    private var name: String { app.credentials?.username ?? "" }

    private var person: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                if let photo = app.photo { PhotoButton(photo: photo, name: name) }
                Text(name).font(.title2.bold()).padding(.top, 6).accessibilityAddTraits(.isHeader)
                if let since = recap?.since { Text("Listening since \(since.monthText)").font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            if let figures = recap.map({ Self.figures($0, knowsBooks: !library.progress.isEmpty) }), !figures.isEmpty {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 28))
                layout {
                    ForEach(figures, id: \.name) { figure in
                        VStack(spacing: 1) {
                            Text(figure.value.formatted()).font(.title3.bold())
                            Text(figure.name).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 14)
            }
            #if os(iOS)
            SyncNotice(library: library, client: client)
            #endif
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }

    struct Figure: Equatable {
        let value: Int
        let name: String
    }

    static func figures(_ recap: ListeningRecap, knowsBooks: Bool) -> [Figure] {
        func figure(_ value: Int, _ thing: String) -> Figure { Figure(value: value, name: value == 1 ? thing : thing + "s") }
        let hours = Int(recap.seconds / 3600)
        let books = knowsBooks && (recap.seconds > 0 || !recap.finished.isEmpty) ? figure(recap.finished.count, "Book") : nil
        guard recap.seconds > 0 else { return [books].compactMap(\.self) }
        return [hours > 0 ? figure(hours, "Hour") : figure(max(1, Int(recap.seconds / 60)), "Minute"), books, figure(recap.days, "Day")].compactMap(\.self)
    }

    // MARK: The way to the numbers

    private var statsRow: some View {
        Button { open(.stats) } label: {
            Card {
                let name = Text("Listening Stats"), symbol = Image(systemName: "chart.bar.fill").foregroundStyle(.tint).accessibilityHidden(true)
                if type.isAccessibilitySize {
                    // Beside the symbol the words would be broken.
                    VStack(alignment: .leading) {
                        symbol
                        name
                    }
                } else {
                    HStack(spacing: 12) {
                        symbol
                        name
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: The books

    @ViewBuilder private var books: some View {
        if let recap {
            if let error = model.error { StatsNotice(error: error) { await model.load() } }
            if !recap.recent.isEmpty || !recap.finished.isEmpty {
                SectionTitle(text: "Recent Books") {
                    if !recap.finished.isEmpty { Button("Show All") { open(.finishedBooks) }.buttonStyle(.borderless).font(.body).accessibilityHint("Shows every finished book") }
                }
            }
            if recap.recent.isEmpty {
                ContentUnavailableView("No Listening Yet", systemImage: "headphones", description: Text("Listen to a book and it shows up here."))
            } else {
                RecentStrip(books: recap.recent, client: client, place: strip, staysInColumn: isWide) { open(.book($0)) }
            }
        } else if let error = model.error {
            CantLoad(title: "Can't Load Your Listening", error: error) { await model.load() }
        } else {
            ProgressView("Loading your listening").padding(.vertical, 40)
        }
    }
}

/// The strip of a series' page with the books heard last, and the title of the one that lies open. A view of its own: it
/// follows the strip.
private struct RecentStrip: View {
    let books: [ListeningRecap.Book]
    let client: ABSClient
    let place: StripPlace
    let staysInColumn: Bool
    let open: (String) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverStrip(books: books.map { BookSummary(id: $0.id, title: $0.title, author: "", duration: $0.duration) }, client: client, next: 0, place: place,
                       staysInColumn: staysInColumn, open: open)
            // The strip tells VoiceOver.
            Text(books[min(place.open ?? 0, books.count - 1)].title).lineLimit(type.isAccessibilitySize ? 3 : 1).padding(.horizontal, 4).accessibilityHidden(true)
        }
    }
}

/// The circle on top of Profile. A tap opens Apple's photo picker, which shows the app the chosen photo and no
/// other; with a photo there it asks first whether to change or remove it.
struct PhotoButton: View {
    @Bindable var photo: ProfilePhoto
    let name: String
    @State private var isChoosing = false
    @State private var item: PhotosPickerItem?
    @ScaledMetric(relativeTo: .title) private var scaled: CGFloat = 96
    private var size: CGFloat { min(scaled, 160) }

    var body: some View {
        Group {
            if photo.picture == nil {
                Button { isChoosing = true } label: { label("Add Photo") }
            } else {
                Menu {
                    Button("Choose Photo", systemImage: "photo") { isChoosing = true }
                    Button("Remove Photo", systemImage: "trash", role: .destructive) { Task { await photo.remove() } }
                } label: {
                    label(nil)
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

    private func label(_ words: String?) -> some View {
        VStack(spacing: 8) {
            PhotoCircle(picture: photo.picture, name: name, size: size)
            if let words { Text(words).font(.subheadline).foregroundStyle(.tint) }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words ?? "Change Photo")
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
            .overlay { Circle().stroke(.tint, lineWidth: 3) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
