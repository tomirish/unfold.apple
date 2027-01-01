import SwiftUI
import UnfoldKit

// What several pages are made of.

/// How wide a page of two halves is, and where they meet: on an open Duo's fold.
struct HalfPlace: Equatable {
    /// A phone's, until the first layout tells.
    var width: CGFloat = 370
    var crease: CGFloat = 185

    init() {}

    /// Room for two halves beside each other. An open Duo held upright has the room of one page, an iPad held so of both.
    static func hasRoomForTwo(_ width: CGFloat) -> Bool { width >= 700 }
    var hasRoomForTwo: Bool { Self.hasRoomForTwo(width) }

    /// From the page's own place in the window. In hundredths of a point: a page laid out for this width comes
    /// out wider by the last digit of a sum, and measured to that digit it would be laid out anew for ever.
    @MainActor init(_ frame: CGRect) {
        width = (frame.width * 100 + 0.001).rounded(.down) / 100
        crease = Self.crease(left: (frame.minX * 100).rounded() / 100, width: width, screen: Self.screenWidth ?? width)
    }

    /// An open iPhone Duo folds in the middle of its screen, and the halves meet there. In any other place they meet in
    /// the middle of the page. `left` is the page's own place on the screen.
    static func crease(left: Double, width: Double, screen: Double) -> Double {
        let fold = screen / 2 - left
        return abs(fold - width / 2) <= width * 0.06 ? fold : width / 2
    }

    /// The fold is the screen's, not the window's. The Mac has none.
    @MainActor private static var screenWidth: CGFloat? {
        #if os(macOS)
        nil
        #else
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen.bounds.width }.first
        #endif
    }
}

extension View {
    /// Works the listening out anew when the server told more, or a place or a series changed. A place that only moves on
    /// doesn't count.
    func follows(_ library: LibraryModel, _ model: StatsModel, in recap: Binding<ListeningRecap?>) -> some View {
        modifier(RecapFollower(library: library, model: model, recap: recap))
    }
}

private struct RecapFollower: ViewModifier {
    let library: LibraryModel
    let model: StatsModel
    @Binding var recap: ListeningRecap?
    @Environment(AppModel.self) private var app
    @State private var followed: Source?

    private struct Source: Equatable {
        let loadedAt: Date?
        let turns: Int
        let rounds: Int?
    }

    private var source: Source { Source(loadedAt: model.loadedAt, turns: library.turns, rounds: app.browse?.rounds) }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: follow)
            // Not onChange or a task's id: SwiftUI leaves out a change that comes while the same frame is still being
            // worked out, and when that was the last one the page kept what it had.
            .task {
                for await now in Observations({ source }) where now != followed { follow() }
            }
    }

    private func follow() {
        followed = source
        recap = model.recap(library: library, browse: app.browse, store: app.downloadStore)
    }
}

extension View {
    /// Asked before signing out.
    func signOutQuestion(isPresented: Binding<Bool>) -> some View { modifier(SignOutQuestion(isPresented: isPresented)) }
}

private struct SignOutQuestion: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog("Sign out?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
        } message: {
            Text("Your downloads stay on this device until someone else signs in on it. "
                + "Listening your server does not have yet stays too, and is sent when you sign in again.")
        }
    }
}

/// A grouped card, as Apple's own summary screens have.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// What a part of the page shows, with a word on it at the other end.
struct SectionTitle<Detail: View>: View {
    let text: String
    @ViewBuilder let detail: Detail

    var body: some View {
        let title = Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader), detail = detail.font(.subheadline)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title
                Spacer(minLength: 0)
                detail
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                detail
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, -4)
    }
}

extension SectionTitle where Detail == Text? {
    init(_ text: String, detail: String? = nil, spoken: String? = nil) {
        self.init(text: text) { detail.map { Text($0).foregroundStyle(.secondary).accessibilityLabel(spoken ?? $0) } }
    }
}

/// Nothing to show: why, and what to do about it.
struct CantLoad: View {
    let title: String
    let error: ABSError
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "wifi.exclamationmark")
        } description: {
            Text((app.signInNeeded ? .signedOut : error).message)
        } actions: {
            RetryButton(retry: retry).onAccent().buttonStyle(.borderedProminent)
        }
    }
}

/// What is on the screen is from before: the latest could not be had.
struct StatsNotice: View {
    let error: ABSError
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label((app.signInNeeded ? .signedOut : error).message,
                      systemImage: app.signInNeeded ? "person.crop.circle.badge.exclamationmark" : "wifi.exclamationmark")
                    .font(.subheadline)
                RetryButton(retry: retry).buttonStyle(.borderless)
            }
        }
    }
}

struct RetryButton: View {
    let retry: () async -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.signInNeeded {
            Button("Sign In") { app.isAskingToSignIn = true }
        } else {
            Button("Try Again") { Task { await retry() } }
        }
    }
}

func count(_ number: Int, _ thing: String) -> String { number == 1 ? "1 \(thing)" : "\(number) \(thing)s" }

extension CalendarMonth {
    var name: String { first.date.formatted(.gregorian.month(.wide)) }
    var shortName: String { first.date.formatted(.gregorian.month(.abbreviated)) }
}

/// Days in words.
extension CalendarDay {
    /// "December 30", "Nov 2": where the year is said already.
    var wordsInYear: String { date.formatted(.gregorian.month(.wide).day()) }
    var shortInYear: String { date.formatted(.gregorian.month(.abbreviated).day()) }
    var shortWithYear: String { date.formatted(.gregorian.month(.abbreviated).day().year()) }
    /// "Dec 5", with its year when that isn't this one.
    func shortText(near today: CalendarDay) -> String { year == today.year ? shortInYear : shortWithYear }

    /// "Wednesday, December 23"
    var fullText: String { date.formatted(.gregorian.weekday(.wide).month(.wide).day()) }
    /// "Wed"
    var weekdayText: String { date.formatted(.gregorian.weekday(.abbreviated)) }
    /// "July 3, 2026"
    var wordsWithYear: String { date.formatted(.gregorian.month(.wide).day().year()) }
    /// "July 2026"
    var monthText: String { date.formatted(.gregorian.month(.wide).year()) }
}

extension FormatStyle where Self == Date.FormatStyle {
    /// The server's calendar, whatever the phone is set to.
    static var gregorian: Date.FormatStyle { Date.FormatStyle(calendar: CalendarMonth.calendar, timeZone: .gmt) }
}

extension Color {
    #if os(macOS)
    static let page = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    #else
    static let page = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}

/// How often the body of each larger view ran, for the test that a playing book redraws the small
/// bar and nothing else.
@MainActor
enum Redraws {
    #if DEBUG
    private(set) static var counts: [String: Int] = [:]
    static func count(_ view: String) { counts[view, default: 0] += 1 }
    #else
    static func count(_ view: String) {}
    #endif
}
