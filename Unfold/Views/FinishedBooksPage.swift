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
        .background(Color.page)
        .navigationTitle("Finished Books")
        .inlineTitle()
        .task { await model.open() }
        .follows(library, model, in: $recap)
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
