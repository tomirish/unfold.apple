import SwiftUI
import UnfoldKit

// What several pages are made of.

/// How wide a page of two halves is, and where they meet: on an open Duo's fold.
struct HalfPlace: Equatable {
    /// A phone's, until the first layout tells.
    var width: CGFloat = 370
    var crease: CGFloat = 185

    init() {}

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
}

/// Days in words.
extension CalendarDay {
    /// "December 30", "Nov 2": where the year is said already.
    var wordsInYear: String { date.formatted(.gregorian.month(.wide).day()) }
    var shortInYear: String { date.formatted(.gregorian.month(.abbreviated).day()) }
    /// "July 3, 2026"
    var wordsWithYear: String { date.formatted(.gregorian.month(.wide).day().year()) }
    /// "July 2026"
    var monthText: String { date.formatted(.gregorian.month(.wide).year()) }
}

private extension FormatStyle where Self == Date.FormatStyle {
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
