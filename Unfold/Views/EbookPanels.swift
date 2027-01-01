import SwiftUI
import UnfoldKit

/// What the buttons of an ebook open.
enum EbookPanel: Identifiable {
    case text, contents, search
    var id: Self { self }
}

/// A title, and what belongs to it. In a sheet on a narrow screen, else beside its button.
private struct PanelFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 18).padding(.bottom, 10)
            content
        }
    }
}

extension View {
    /// The size of a list beside its button. A sheet goes its own way.
    fileprivate func panelSize() -> some View {
        frame(minWidth: 320, idealWidth: 380, maxWidth: .infinity, minHeight: 320, idealHeight: 540, maxHeight: .infinity).presentationDetents([.medium, .large])
    }
}

/// How the text looks: its size, its font and the pages.
struct EbookTextPanel: View {
    @Bindable var settings: EbookSettings
    @State private var height: CGFloat = 260
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollView {
            PanelFrame(title: "Text") {
                VStack(spacing: 16) {
                    row("Size") {
                        HStack(spacing: 10) {
                            Text("A").font(.footnote).accessibilityHidden(true)
                            Slider(value: size, in: 0...Double(EbookSettings.sizes.count - 1), step: 1) { Text("Size") }
                                .labelsHidden()
                                .accessibilityValue("\(settings.size + 1) of \(EbookSettings.sizes.count)")
                            Text("A").font(.title2).accessibilityHidden(true)
                        }
                    }
                    row("Font") {
                        Picker("Font", selection: $settings.font) { ForEach(EbookSettings.Font.allCases, id: \.self) { Text($0.title) } }
                    }
                    row("Pages") {
                        Picker("Pages", selection: $settings.pages) { ForEach(EbookSettings.Pages.allCases, id: \.self) { Text($0.title) } }
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 320, idealWidth: 420, maxWidth: .infinity, idealHeight: height)
        .presentationDetents([.height(height)])
        // The text changes behind it.
        .presentationBackgroundInteraction(.enabled)
    }

    private var size: Binding<Double> { Binding { Double(settings.size) } set: { settings.size = Int($0) } }

    @ViewBuilder private func row(_ name: String, @ViewBuilder control: () -> some View) -> some View {
        let name = Text(name).accessibilityHidden(true)
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                name
                control()
            }
        } else {
            HStack(spacing: 16) {
                name.frame(width: 64, alignment: .leading)
                control()
            }
        }
    }
}

/// The book's own contents page.
struct EbookContentsPanel: View {
    let reader: EbookReader
    let close: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        PanelFrame(title: "Chapters") {
            ScrollViewReader { list in
                List(reader.book.contents) { entry in
                    let isHere = entry == reader.entry
                    Button {
                        reader.go(to: entry)
                        close()
                    } label: {
                        Text(entry.title)
                            .fontWeight(isHere ? .semibold : .regular)
                            .foregroundStyle(isHere ? accent : .primary)
                            .padding(.leading, CGFloat(min(entry.level, 4)) * 18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .rowButton()
                    .accessibilityAddTraits(isHere ? .isSelected : [])
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .overlay { if reader.book.contents.isEmpty { ContentUnavailableView("No Chapters", systemImage: "list.bullet") } }
                // In a sheet that is just coming up the list doesn't move yet.
                .task {
                    try? await Task.sleep(for: .milliseconds(100))
                    if let here = reader.entry { list.scrollTo(here.id, anchor: .center) }
                }
            }
        }
        .panelSize()
    }
}

/// What was looked for in an ebook. It stays while the book is open.
@MainActor
@Observable
final class EbookSearch {
    var words = "" { didSet { if words != oldValue { look() } } }
    private(set) var hits: [EbookHit] = []
    private(set) var isLooking = false
    private let book: Ebook
    private var work: Task<Void, Never>?

    init(_ book: Ebook) { self.book = book }

    var isBlank: Bool { words.allSatisfy(\.isWhitespace) }

    private func look() {
        work?.cancel()
        hits = []
        isLooking = !isBlank
        guard !isBlank else { return }
        work = Task {
            // Until the typing stops.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            for await found in book.hits(for: words) {
                guard !Task.isCancelled else { return }
                hits += found
            }
            if !Task.isCancelled { isLooking = false }
        }
    }
}

struct EbookSearchPanel: View {
    let reader: EbookReader
    @Bindable var search: EbookSearch
    let close: () -> Void
    @FocusState private var isTyping: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        PanelFrame(title: "Search") {
            field
            List {
                ForEach(search.hits) { hit in
                    Button {
                        reader.go(to: hit)
                        close()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            if let name = name(of: hit) { Text(name).font(.caption).foregroundStyle(.secondary) }
                            Text("\(hit.before)\(Text(hit.words).bold().foregroundStyle(accent))\(hit.after)").font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .rowButton()
                    .tint(.primary)
                }
                if search.hits.count == Ebook.mostHits {
                    Text("These are the first \(Ebook.mostHits). More words find fewer.").font(.footnote).foregroundStyle(.secondary).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if search.hits.isEmpty, !search.isBlank {
                    if search.isLooking { ProgressView() } else { ContentUnavailableView.search(text: search.words) }
                }
            }
        }
        .onAppear { if search.hits.isEmpty { isTyping = true } }
        .panelSize()
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search the book", text: $search.words)
                .plainEntry()
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($isTyping)
                .accessibilityAddTraits(.isSearchField)
            if !search.words.isEmpty {
                Button("Clear text", systemImage: "xmark.circle.fill") {
                    search.words = ""
                    isTyping = true
                }
                .labelStyle(.iconOnly).foregroundStyle(.secondary).buttonStyle(.plain)
                .frame(width: 32, height: 44).contentShape(.rect)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(.fill.tertiary, in: .capsule)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func name(of hit: EbookHit) -> String? { reader.book.contents.last { $0.chapter <= hit.place.chapter }?.title }
}
