import SwiftUI
import UnfoldKit

/// One day: its time, and its books with theirs.
struct DayDetail: View {
    let day: CalendarDay
    let seconds: Double
    let books: DayBooks
    /// The ones finished on it.
    let finished: Set<String>
    let client: ABSClient
    /// Whether the server still has it, as far as is known.
    let isThere: (DayBook) -> Bool
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(day.fullText)
                    Spacer(minLength: 0)
                    Text(DurationText.length(seconds))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.fullText)
                    Text(DurationText.length(seconds))
                }
            }
            .font(.headline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.fullText), \(DurationText.spoken(seconds))")
            .accessibilityAddTraits(.isHeader)
            if let heard = books.books(of: day) {
                if heard.isEmpty { Text("Your server doesn't say which book.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(heard) { row($0) }
            } else if let error = books.error(of: day.month) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(error.message, systemImage: "wifi.exclamationmark").font(.subheadline)
                    RetryButton { await books.load(day.month) }.buttonStyle(.borderless)
                }
            } else {
                LoadingBooks()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ book: DayBook) -> some View {
        // A podcast has no page in Unfold.
        if book.isPodcast || !isThere(book) {
            label(book, opens: false)
        } else {
            Button { open(book.id) } label: { label(book, opens: true).contentShape(.rect) }
                .buttonStyle(.plain)
        }
    }

    private func label(_ book: DayBook, opens: Bool) -> some View {
        let times = times(of: book)
        return HStack(spacing: 12) {
            CoverView(bookID: book.id, client: client, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).lineLimit(2)
                if !times.isEmpty { Text(times.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary) }
                if finished.contains(book.id) { Text("Finished").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Text(DurationText.length(book.seconds)).font(.subheadline).foregroundStyle(.secondary).fixedSize()
            if opens { Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary) }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([book.title] + (book.isPodcast ? ["podcast"] : []) + [DurationText.spoken(book.seconds)] + times + (finished.contains(book.id) ? ["finished"] : []))
            .joined(separator: ", "))
    }
}

private extension DayDetail {
    /// "7:10 AM to 8:05 AM", a line for each sitting up to three.
    func times(of book: DayBook) -> [String] {
        let shown = book.sittings.prefix(3).map { $0.text(on: day, timeZone: .current) }, more = book.sittings.count - shown.count
        return more > 0 ? shown + ["and \(more) more"] : shown
    }
}

/// While the server looks: far back it can take a while.
struct LoadingBooks: View {
    var words = "Asking your server for the books"

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(words).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .accessibilityElement(children: .combine)
    }
}
