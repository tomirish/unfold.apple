import SwiftUI
import UnfoldKit

extension HomeRow {
    var title: String {
        switch self {
        case .continueListening: "Continue Listening"
        case .upNext: "Up Next"
        case .continueSeries: "Continue Series"
        case .recentlyAdded: "Recently Added"
        case .discover: "Discover"
        case .listenAgain: "Listen Again"
        case .downloaded: "Downloaded"
        case .thisWeek: "This Week"
        }
    }

    /// What is in it, in a few words.
    var explanation: String {
        switch self {
        case .continueListening: "Always shown"
        case .upNext: "What plays after this book"
        case .continueSeries: "The next book of your other series"
        case .recentlyAdded: "The newest books in your library"
        case .discover: "Books you haven't started, new ones each day"
        case .listenAgain: "Books you finished"
        case .downloaded: "Books on this device"
        case .thisWeek: "How long you listened, opens Stats"
        }
    }

    var symbol: String {
        switch self {
        case .continueListening: "play.circle"
        case .upNext: PlayerPanel.upNext.symbol
        case .continueSeries: "books.vertical"
        case .recentlyAdded: "plus.square"
        case .discover: "binoculars"
        case .listenAgain: "arrow.counterclockwise"
        case .downloaded: "arrow.down.circle"
        case .thisWeek: "chart.bar"
        }
    }
}

/// The rows of Home: on or off, in any order. Every change is on Home at once.
struct CustomizeHome: View {
    @Bindable var home: HomeModel
    @Environment(\.dismiss) private var dismiss
    @State private var asksToReset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(home.layout.rows, id: \.self) { HomeRowSwitch(row: $0, isOn: $home.layout[$0]) }
                        .onMove { home.layout.move(from: $0, to: $1) }
                } footer: {
                    Text("A row with nothing in it stays away.")
                }
                Section {
                    Button("Reset Home") { asksToReset = true }
                        .disabled(home.layout == HomeLayout())
                        .confirmationDialog("Reset Home?", isPresented: $asksToReset, titleVisibility: .visible) {
                            Button("Reset", role: .destructive) { withAnimation { home.layout = HomeLayout() } }
                        } message: {
                            Text("The rows go back to how they were at first.")
                        }
                } footer: {
                    Text("Kept on this device only.")
                }
            }
            // For the handles to drag by.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .barStays()
        }
    }
}

private struct HomeRowSwitch: View {
    let row: HomeRow
    @Binding var isOn: Bool

    var body: some View {
        if row == .continueListening {
            label
        } else {
            Toggle(isOn: $isOn) { label }
        }
    }

    private var label: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.explanation).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: row.symbol).foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
    }
}
