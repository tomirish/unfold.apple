import PhotosUI
import SwiftUI
import UnfoldKit

/// Who is signed in and what they listened to, the newest month first: their photo, three numbers, the books of each
/// month and a few facts about the year. On an open Duo and an iPad the person and the year are at the left, the months
/// at the right. Nothing is set here but the photo.
struct ProfileView: View {
    let client: ABSClient
    let library: LibraryModel
    let model: StatsModel
    /// Opens a book's page on top of this one.
    let open: (String) -> Void
    @State private var recap: ListeningRecap?
    @State private var showsAll = false
    @State private var place = HalfPlace()
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the page is worked out from. A place that only moves on is not among it.
    private struct Source: Equatable {
        let loadedAt: Date?
        let turns: Int
        let rounds: Int?
    }

    private var isWide: Bool { place.width >= 628 && !type.isAccessibilitySize }

    var body: some View {
        ScrollView {
            Group {
                if isWide {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 22) {
                            person
                            year
                            origin
                        }
                        .frame(width: place.crease - 12)
                        VStack(spacing: 22) { months }.padding(.leading, 24).padding(.top, 12)
                    }
                } else {
                    VStack(spacing: 22) {
                        person
                        months
                        year
                        origin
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
        .onChange(of: Source(loadedAt: model.loadedAt, turns: library.turns, rounds: app.browse?.rounds), initial: true) {
            recap = model.recap(library: library, browse: app.browse, store: app.downloadStore)
        }
    }

    // MARK: The person

    private var name: String { app.credentials?.username ?? "" }

    private var person: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                if let photo = app.photo { PhotoButton(photo: photo, name: name) }
                Text(name).font(.title2.bold()).padding(.top, 6).accessibilityAddTraits(.isHeader)
                if let since = recap?.since { Text("Listening since \(since.monthText)").font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            if let recap, recap.seconds > 0 {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 28))
                layout {
                    ForEach(Self.figures(recap, knowsBooks: !library.progress.isEmpty), id: \.name) { figure in
                        VStack(spacing: 1) {
                            Text(figure.value.formatted()).font(.title3.bold())
                            Text(figure.name).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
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
        return [hours > 0 ? figure(hours, "Hour") : figure(max(1, Int(recap.seconds / 60)), "Minute"),
                knowsBooks ? figure(recap.books, "Book") : nil, figure(recap.days, "Day")].compactMap(\.self)
    }

    // MARK: The months

    @ViewBuilder private var months: some View {
        if let recap {
            if let error = model.error { StatsNotice(error: error) { await model.load() } }
            if recap.months.isEmpty {
                ContentUnavailableView("No Listening Yet", systemImage: "headphones", description: Text("Listen to a book and it shows up here."))
            }
            ForEach(showsAll ? recap.months : Array(recap.months.prefix(2))) { month in
                MonthCovers(month: month, today: recap.today, perRow: type.isAccessibilitySize ? 2 : isWide ? 5 : 4, library: library, client: client, open: open)
            }
            if recap.months.count > 2 { moreButton }
        } else if let error = model.error {
            CantLoad(title: "Can't Load Your Listening", error: error) { await model.load() }
        } else {
            ProgressView("Loading your listening").padding(.vertical, 40)
        }
    }

    private var moreButton: some View {
        Button { withAnimation(reduceMotion ? nil : .smooth) { showsAll.toggle() } } label: {
            HStack(spacing: 6) {
                Text(showsAll ? "Fewer Months" : "Earlier Months")
                Image(systemName: showsAll ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.card, in: .rect(cornerRadius: 22, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: The year

    @ViewBuilder private var year: some View {
        if let recap, !recap.year.isEmpty {
            let facts = Self.facts(recap.year, today: recap.today), perRow = type.isAccessibilitySize ? 1 : 2
            VStack(alignment: .leading, spacing: 10) {
                Text(String(recap.year.year)).font(.title3.bold()).padding(.leading, 4).accessibilityAddTraits(.isHeader)
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    ForEach(Array(stride(from: 0, to: facts.count, by: perRow)), id: \.self) { first in
                        GridRow { ForEach(facts[first..<min(facts.count, first + perRow)], id: \.title) { FactCard(fact: $0, client: client) } }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    struct Fact: Equatable {
        let title: String
        /// A book's cover, or else a symbol.
        var bookID: String?
        var symbol = ""
        let name: String
        let detail: String
        let spoken: String
    }

    static func facts(_ year: ListeningRecap.Year, today: CalendarDay) -> [Fact] {
        var facts: [Fact] = []
        if let series = year.series {
            // In whole hours once there is one.
            let books = count(series.books, "book"), time = series.seconds < 3600 ? series.seconds : (series.seconds / 3600).rounded(.down) * 3600
            facts.append(Fact(title: "Longest Series", bookID: series.last, name: series.name, detail: "\(books) · \(DurationText.length(time))", spoken: "\(books), \(DurationText.spoken(time))"))
        }
        if let book = year.book {
            facts.append(Fact(title: "Longest Book", bookID: book.id, name: book.title, detail: DurationText.length(book.duration), spoken: DurationText.spoken(book.duration)))
        }
        if let day = year.day {
            facts.append(Fact(title: "Biggest Day", symbol: "calendar", name: day.day.wordsInYear, detail: DurationText.length(day.seconds), spoken: DurationText.spoken(day.seconds)))
        }
        if let run = year.run {
            let end = "in a row, " + (run.end >= today.adding(-1) ? "up to now" : "to \(run.end.shortInYear)")
            facts.append(Fact(title: "Best Run", symbol: "flame", name: count(run.days, "day"), detail: end, spoken: end))
        }
        return facts
    }

    // MARK: Where it is from

    @ViewBuilder private var origin: some View {
        if let recap, let words = Self.origin(recap) {
            Text(words).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func origin(_ recap: ListeningRecap) -> String? {
        guard let since = recap.since else { return nil }
        let marked = switch recap.onlyMarked {
        case ...0: ""
        case 1: " 1 more book is only marked finished on your server and is not counted here."
        case let books: " \(books) more books are only marked finished on your server and are not counted here."
        }
        return "What you listened to in any app, since \(since.wordsWithYear)." + marked
    }
}

/// A month: its time and days, and the covers of its books with how long each was heard.
private struct MonthCovers: View {
    let month: ListeningRecap.Month
    let today: CalendarDay
    let perRow: Int
    let library: LibraryModel
    let client: ABSClient
    let open: (String) -> Void

    private var name: String { month.month.year == today.year ? month.month.name : month.month.first.monthText }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: 12)
                    time
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    time
                }
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(month.seconds > 0 ? "\(name), \(DurationText.spoken(month.seconds)) on \(count(month.days, "day"))" : name)
            .accessibilityAddTraits(.isHeader)
            if !month.books.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: perRow), spacing: 12) {
                    ForEach(month.books) { HeardCover(book: $0, library: library, client: client, open: open) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View { Text(name).font(.title3.bold()) }

    @ViewBuilder private var time: some View {
        if month.seconds > 0 { Text("\(DurationText.length(month.seconds)) · \(count(month.days, "day"))").font(.subheadline).foregroundStyle(.secondary) }
    }
}

/// A cover as in the Library, with how long its book was heard. A tap opens the book.
private struct HeardCover: View {
    let book: ListeningRecap.Book
    let library: LibraryModel
    let client: ABSClient
    let open: (String) -> Void

    var body: some View {
        Button { open(book.id) } label: {
            VStack(spacing: 5) {
                Square { CoverView(bookID: book.id, client: client, size: $0) }
                    .overlay(alignment: .bottom) {
                        CoverPlace(book: BookSummary(id: book.id, title: book.title, author: "", duration: book.duration), library: library, saysDownloaded: false)
                    }
                Text(DurationText.length(book.seconds)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.5)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(book.title), \(DurationText.spoken(book.seconds)) heard\(book.isFinished ? ", finished" : "")")
        }
        .buttonStyle(.plain)
    }
}

private struct FactCard: View {
    let fact: ProfileView.Fact
    let client: ABSClient

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let id = fact.bookID {
                    CoverView(bookID: id, client: client, size: 40)
                } else {
                    Image(systemName: fact.symbol).foregroundStyle(.tint)
                }
                Text(fact.title).font(.caption).foregroundStyle(.secondary)
            }
            // The name has the whole width: beside the cover a long word would be broken in two.
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.name).font(.headline).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(fact.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        // The two beside each other are as high as the higher one.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.card, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fact.title), \(fact.name), \(fact.spoken)")
    }
}

/// The circle on top of Profile. A tap opens Apple's photo picker, which shows Unfold the chosen photo and no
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
