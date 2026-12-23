import Charts
import SwiftUI
import UnfoldKit

/// The signed-in person's listening: today, the last seven days, the books heard most, and
/// recent sessions. All of it is the server's record, from every device.
struct StatsView: View {
    let api: any StatsAPI
    @State private var stats: ListeningStats?
    @State private var failed = false

    var body: some View {
        List {
            if let stats {
                Section {
                    LabeledContent("Today", value: DurationText.length(stats.today))
                    LabeledContent("In a row", value: streakText(stats.streak(endingOn: Date())))
                    LabeledContent("All time", value: DurationText.length(stats.totalTime))
                }
                Section("Last 7 Days") {
                    Chart(stats.lastDays(7, endingOn: Date())) { day in
                        BarMark(x: .value("Day", shortDay(day.day)), y: .value("Minutes", day.seconds / 60))
                            .foregroundStyle(Color.accentColor)
                    }
                    .chartYAxisLabel("Minutes")
                    .frame(height: 160)
                    .accessibilityLabel("Minutes listened on each of the last seven days")
                }
                if !stats.topBooks(5).isEmpty {
                    Section("Most Listened") {
                        ForEach(stats.topBooks(5)) { book in
                            LabeledContent {
                                Text(DurationText.length(book.seconds))
                            } label: {
                                Text(book.title)
                                Text(book.author)
                            }
                        }
                    }
                }
                if !stats.recentSessions.isEmpty {
                    Section("Recent") {
                        ForEach(stats.recentSessions.prefix(10)) { session in
                            LabeledContent {
                                Text(DurationText.length(session.timeListening))
                            } label: {
                                Text(session.displayTitle ?? "Untitled")
                                Text(session.date ?? "")
                            }
                        }
                    }
                }
            } else if failed {
                ContentUnavailableView("Can't Load Stats", systemImage: "chart.bar")
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Listening")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            stats = try await api.listeningStats()
            failed = false
        } catch is CancellationError {
            // The page went away: nothing to say.
        } catch {
            failed = true
        }
    }

    private func streakText(_ days: Int) -> String {
        days == 1 ? "1 day" : "\(days) days"
    }

    /// "2026-12-21" as "Mon".
    private func shortDay(_ key: String) -> String {
        let parse = DateFormatter()
        parse.calendar = Calendar(identifier: .gregorian)
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: key) else { return key }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}
