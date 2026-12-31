import SwiftUI
import UnfoldKit

extension BookLayouts.Screen {
    var symbol: String {
        switch self {
        case .books: "book.closed"
        case .series: "books.vertical"
        case .authors: "person"
        case .narrators: "waveform"
        case .lists: "list.bullet.rectangle"
        case .new: "sparkles"
        case .upNext: PlayerPanel.upNext.symbol
        case .downloads: "arrow.down.circle"
        case .bookmarks: "bookmark"
        }
    }
}

/// The lists of the Library: on or off, in any order. Every change is on the page at once.
struct CustomizeLists: View {
    @Bindable var navigation: Navigation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(navigation.lists.rows, id: \.self) { list in
                        Toggle(isOn: $navigation.lists[list]) {
                            // The largest text needs the symbol's room.
                            if type.isAccessibilitySize {
                                Text(list.title)
                            } else {
                                Label { Text(list.title) } icon: { Image(systemName: list.symbol).foregroundStyle(.tint) }
                            }
                        }
                    }
                    .onMove { navigation.lists.move(from: $0, to: $1) }
                } footer: {
                    Text("What is off has no box on your library's page and is not in the line on top. All your books are always there.")
                }
                Section {
                    Button("Reset Lists") { withAnimation { navigation.lists = ListLayout() } }
                        .disabled(navigation.lists == ListLayout())
                } footer: {
                    Text("Kept on this device only.")
                }
            }
            // For the handles to drag by.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .barStays()
        }
    }
}
