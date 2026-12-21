import SwiftUI
import UnfoldKit

struct BookView: View {
    let bookID: String
    let player: Player
    let client: ABSClient
    let openPlayer: () -> Void
    @State private var book: Book?
    @State private var failed = false

    var body: some View {
        ScrollView {
            if let book {
                VStack(spacing: 10) {
                    CoverView(bookID: book.id, client: client, size: 260)
                        .shadow(radius: 12, y: 8)
                        .padding(.bottom, 8)
                    Text(book.title).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(byline(book)).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("\(DurationText.length(book.duration)) · \(DurationText.left(duration: book.duration, progress: book.progress))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button {
                        Task {
                            await player.play(book.id)
                            openPlayer()
                        }
                    } label: {
                        Text(actionTitle(book)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color("OnAccent"))
                    .controlSize(.large)
                    .padding(.top, 8)
                    Text(startsAt(book)).font(.footnote).foregroundStyle(.secondary)
                    if !book.summary.isEmpty {
                        Text(book.summary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
                    }
                }
                .padding()
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            } else if failed {
                ContentUnavailableView("Can't Load This Book", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { book = try await client.book(bookID) } catch { failed = true }
        }
    }

    private func byline(_ book: Book) -> String {
        book.narrator.isEmpty ? book.author : "\(book.author) · Read by \(book.narrator)"
    }

    private func actionTitle(_ book: Book) -> String {
        if player.session?.libraryItemId == book.id, player.isPlaying { return "Now Playing" }
        guard let progress = book.progress else { return "Play" }
        return progress.isFinished ? "Listen Again" : "Resume"
    }

    private func startsAt(_ book: Book) -> String {
        guard let progress = book.progress, !progress.isFinished, progress.currentTime > 0 else { return "Starts at the beginning" }
        return "Starts at \(DurationText.clock(progress.currentTime))"
    }
}

#if DEBUG
#Preview("Book") {
    let client = PreviewData.client()
    NavigationStack {
        BookView(bookID: "b1", player: Player(api: client, engine: AVQueueAudioEngine(),
                                              device: DeviceInfo(deviceId: "preview", clientVersion: "0", model: "iPhone")),
                 client: client) {}
    }
}
#endif
