import SwiftUI
import UnfoldKit

/// Every book marked finished, the last mark first, with the day of it. A tap opens the book.
struct FinishedBooksPage: View {
    let client: ABSClient
    let library: LibraryModel
    let model: StatsModel
    let open: (String) -> Void
    @State private var recap: ListeningRecap?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollView {
            if let recap {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 120 : 68), spacing: 12, alignment: .top)], spacing: 14) {
                    ForEach(recap.finished) { cover($0, today: recap.today) }
                }
                .padding()
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
        }
        // With nothing in it the list has no width, and what is told in its place would have none either.
        .frame(maxWidth: .infinity)
        .background(Color.page)
        .overlay {
            if let recap {
                if recap.finished.isEmpty { nothing }
            } else if let error = model.error {
                CantLoad(title: Self.problem, error: error) { await model.load() }
            } else {
                ProgressView("Loading your finished books")
            }
        }
        .navigationTitle("Finished Books")
        .inlineTitle()
        .task { await model.open() }
        .follows(library, model, in: $recap)
    }

    private static let problem = "Can't Load Your Finished Books"

    /// The marks come with the library: without it nobody knows of any.
    @ViewBuilder private var nothing: some View {
        if let error = library.error {
            CantLoad(title: Self.problem, error: error) { await library.load() }
        } else if library.isLoading {
            ProgressView("Loading your finished books")
        } else {
            ContentUnavailableView("No Finished Books Yet", systemImage: "checkmark.circle",
                                   description: Text("Mark a book as finished and it shows up here."))
        }
    }

    private func cover(_ book: ListeningRecap.Finished, today: CalendarDay) -> some View {
        Button { open(book.id) } label: {
            VStack(spacing: 5) {
                Square { CoverView(bookID: book.id, client: client, size: $0) }
                Text(book.day?.shortText(near: today) ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((book.title ?? "A book that is not in this library") + (book.day.map { ", finished \($0.year == today.year ? $0.wordsInYear : $0.wordsWithYear)" } ?? ""))
        }
        .buttonStyle(.plain)
    }
}
