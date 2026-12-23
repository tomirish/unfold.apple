import SwiftUI
import UnfoldKit

/// Where the listener was in this book, and when. A tap goes there.
struct HistoryPanel: View {
    let player: Player
    let history: PlaybackHistory

    var body: some View {
        List(history.lines) { line in
            Button { player.go(to: line) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.text(of: line)).monospacedDigit()
                    Text(line.at.formatted(date: Calendar.current.isDateInToday(line.at) ? .omitted : .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .rowButton()
            .tint(.primary)
            .accessibilityHint("Goes to \(DurationText.clock(line.from))")
        }
        .overlay {
            if history.lines.isEmpty {
                ContentUnavailableView("No History Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Jumps in this book show up here, so you can go back."))
            }
        }
        .task(id: player.session?.libraryItemId) {
            if let book = player.session?.libraryItemId { history.open(book) }
        }
    }

    static func text(of line: HistoryLine) -> String {
        let from = DurationText.clock(line.from), to = DurationText.clock(line.to)
        return switch line.kind {
        case .skip: "Skipped from \(from) to \(to)"
        case .jump: "Jumped from \(from) to \(to)"
        case .otherDevice: "Moved from \(from) to \(to), where another device was"
        case .slept: "Slept at \(from)"
        case .rewind: "Went back from \(from) to \(to) after sleep"
        case .finished: "Marked as finished at \(from)"
        }
    }
}

/// Says that a book was marked as finished, with Undo, for a few seconds.
struct FinishedNotice: View {
    let finish: FinishModel

    var body: some View {
        if let marked = finish.marked {
            HStack {
                Text("\(marked.title) is marked as finished").lineLimit(2)
                Spacer()
                Button("Undo") { Task { await finish.undo() } }.bold()
            }
            .font(.footnote)
            .task(id: marked) {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { finish.forget() }
            }
        }
    }
}
