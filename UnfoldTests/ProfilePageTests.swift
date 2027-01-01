import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Profile for a new listener, for one with a week behind them and for one with half a year, in every size.
@MainActor
@Suite(.serialized)
struct ProfilePageTests {
    /// It is the last day of 2026 there.
    private final class HeardServer: HTTPTransport, @unchecked Sendable {
        struct Heard {
            let title: String
            let hours: Double
            let length: Double
            /// Month and day in 2026.
            let last: String
            var isFinished = true
        }

        private let lock = NSLock()
        private var isLost = false
        private var asked: [String] = []
        private let days: [String], books: [Heard], marked: Int
        var statsAsked: Int { lock.withLock { asked.count { $0.hasSuffix("/listening-stats") } } }
        func loseSignal(_ isLost: Bool = true) { lock.withLock { self.isLost = isLost } }

        /// `days` with an hour and a half each, the last one with nine more.
        init(days: [String], books: [Heard], marked: Int = 0) {
            self.days = days
            self.books = books
            self.marked = marked
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            let lost = lock.withLock {
                asked.append(path)
                return isLost
            }
            if lost { throw URLError(.notConnectedToInternet) }
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            func stamp(_ day: String) -> Int { Int(CalendarDay(key: "2026-\(day)")!.date.timeIntervalSince1970 * 1000) }
            let rows = Array(books.enumerated())
            switch path {
            case "/api/libraries": return ok(#"{"libraries":[{"id":"lib","name":"Audiobooks","mediaType":"book"}]}"#)
            case "/api/libraries/lib/items":
                let all = rows.map { i, book in
                    #"{"id":"b\#(i)","media":{"metadata":{"title":"\#(book.title)","authorName":"Ana Example","seriesName":"\#(i < 5 ? "Tidewater Chronicles #\(i + 1)" : "")"},"duration":\#(book.length * 3600)}}"#
                }
                return ok(#"{"results":[\#(all.joined(separator: ","))],"total":\#(all.count)}"#)
            case "/api/me/items-in-progress": return ok(#"{"libraryItems":[]}"#)
            case "/api/me":
                let heard = rows.map { i, book in
                    #"{"libraryItemId":"b\#(i)","currentTime":\#(book.hours * 3600),"duration":\#(book.length * 3600),"isFinished":\#(book.isFinished),"lastUpdate":\#(stamp(book.last)),"finishedAt":\#(book.isFinished ? "\(stamp(book.last))" : "null")}"#
                }
                let marks = (0..<marked).map { #"{"libraryItemId":"m\#($0)","currentTime":0,"duration":3600,"isFinished":true,"finishedAt":\#(stamp("07-04"))}"# }
                return ok(#"{"mediaProgress":[\#((heard + marks).joined(separator: ","))]}"#)
            case "/api/me/listening-stats":
                let heard = days.map { (day: String) in #""2026-\#(day)":\#(day == days.last ? 37_800 : 5400)"# }
                let items = rows.map { i, book in #""b\#(i)":{"id":"b\#(i)","timeListening":\#(book.hours * 3600),"mediaMetadata":{"title":"\#(book.title)","authors":[{"name":"Ana Example"}]}}"# }
                return ok(#"{"totalTime":\#(max(0, days.count * 5400 + (days.isEmpty ? 0 : 32_400))),"today":0,"days":{\#(heard.joined(separator: ","))},"items":{\#(items.joined(separator: ","))}}"#)
            default: break
            }
            if path.hasSuffix("/cover"), let digit = path.split(separator: "/").dropLast().last?.last?.wholeNumberValue {
                return HTTPResponse(status: 200, body: await MainActor.run {
                    UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).jpegData(withCompressionQuality: 0.8) {
                        UIColor(hue: CGFloat(digit) / 10, saturation: 0.6, brightness: 0.6, alpha: 1).setFill()
                        $0.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
                    }
                })
            }
            return HTTPResponse(status: 404, body: Data())
        }

        static func days(_ month: Int, _ days: ClosedRange<Int>) -> [String] { days.map { String(format: "%02d-%02d", month, $0) } }

        static func halfAYear() -> HeardServer {
            HeardServer(days: days(7, 3...20) + days(10, 1...31) + days(11, 1...12) + days(12, 13...30), books: [
                Heard(title: "The Long Causeway", hours: 9, length: 12, last: "12-30", isFinished: false),
                Heard(title: "Salt and Lantern", hours: 14.5, length: 16, last: "12-20"),
                Heard(title: "A Harbor in Winter", hours: 12.2, length: 13, last: "12-15"),
                Heard(title: "The Ferryman's Ledger", hours: 11, length: 12, last: "12-13"),
                Heard(title: "Low Water", hours: 10, length: 11, last: "12-02"),
                Heard(title: "Constellations Uncharted", hours: 20, length: 22.5, last: "11-12"),
                Heard(title: "Quiet Machines", hours: 8, length: 9, last: "11-05"),
                Heard(title: "The Orchard Keeper's Son", hours: 7, length: 9, last: "10-20"),
                Heard(title: "Only Looked Into", hours: 0.1, length: 9, last: "10-21", isFinished: false),
            ], marked: 17)
        }
    }

    private func start(_ server: HeardServer) async throws -> AppModel {
        let store = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: store) { SilentEngine() }
        CoverStore.shared.empty()
        await app.start()
        await app.library?.load()
        return app
    }

    private func show(_ app: AppModel, width: CGFloat = 402, height: CGFloat = 1400, style: UIUserInterfaceStyle = .dark,
                      type: UIContentSizeCategory = .large, strip: StripPlace = StripPlace(), open: @escaping (ProfileStop) -> Void = { _ in }) throws -> UIWindow {
        let client = try #require(app.client), library = try #require(app.library)
        let model = StatsModel(api: client, timeZone: .gmt, now: { CalendarDay(key: "2026-12-31")!.date })
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.overrideUserInterfaceStyle = style
        let page = UIHostingController(rootView: NavigationStack { ProfileView(client: client, library: library, model: model, strip: strip, open: open) }
            .environment(app).environment(\.downloadStore, app.downloadStore))
        page.traitOverrides.preferredContentSizeCategory = type
        window.rootViewController = page
        window.makeKeyAndVisible()
        return window
    }

    @Test(arguments: [UIUserInterfaceStyle.dark, .light])
    func halfAYear(style: UIUserInterfaceStyle) async throws {
        let window = try show(try await start(.halfAYear()), style: style)
        defer { window.isHidden = true }
        // 79 days of an hour and a half, and nine hours; 7 books heard to the end, and 17 that are only marked.
        try await expect(window, says: ["Add Photo", "demo", "Listening since July 2026", "127", "Hours", "24", "Books", "79", "Days", "Listening Stats", "Recent Books",
                                        "Show All", "The Long Causeway"],
                         not: ["December", "Earlier", "Longest", "Biggest", "36 h", "marked", "Only Looked"])
    }

    @MainActor private final class Kept { var recap: ListeningRecap? }

    /// SwiftUI leaves out a change that comes while the same frame is still being worked out. Profile then said it was
    /// loading for good.
    @Test func whatComesInTheSameFrameIsNotLost() async throws {
        let app = try await start(.halfAYear()), library = try #require(app.library), kept = Kept()
        let model = StatsModel(api: try #require(app.client), timeZone: .gmt, now: { CalendarDay(key: "2026-12-31")!.date })
        await model.load()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: Color.clear
            .follows(library, model, in: Binding { kept.recap } set: { kept.recap = $0 }).environment(app))
        window.makeKeyAndVisible()
        #expect(try await becomes { kept.recap != nil })
        for round in 0..<40 {
            let end = round.isMultiple(of: 2)
            for isFinished in [end, !end, end, !end, end] {
                library.note(MediaProgress(libraryItemId: "b0", currentTime: 9 * 3600, duration: 12 * 3600, isFinished: isFinished))
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(try await becomes { kept.recap?.finished.contains { $0.id == "b0" } == end })
        }
    }

    /// On a closed Duo the title under the strip lay behind the small player, with the text a little larger than usual.
    @Test func theTitleUnderTheStripIsHighEnough() async throws {
        let window = try show(try await start(.halfAYear()), width: 382, type: .extraExtraLarge)
        defer { window.isHidden = true }
        try await expect(window, says: ["Add Photo", "The Long Causeway"])
        let lines = try Screen.lines(of: window)
        // Counted from the window's foot.
        let top = try #require(lines.first { $0.text == "Add Photo" }).place.maxY, title = try #require(lines.first { $0.text == "The Long Causeway" }).place.minY
        #expect(top - title < 480, "\(top - title)")
    }

    /// Beside the person on an open Duo's side, and below when it is upright.
    @Test(arguments: [919.0, 637]) func theBooksAreBesideThePersonOnlyWithRoom(width: Double) async throws {
        let window = try show(try await start(.halfAYear()), width: width + 32, height: 900)
        defer { window.isHidden = true }
        try await expect(window, says: ["Recent Books", "Listening Stats"])
        let lines = try Screen.lines(of: window)
        let books = try #require(lines.first { $0.text.contains("Recent Books") }).place, stats = try #require(lines.first { $0.text.contains("Listening Stats") }).place
        // Counted from the window's foot.
        #expect((books.minX > stats.maxX) == (width > 700) && (books.maxY < stats.minY) == (width < 700), "\(books) \(stats)")
    }

    /// The strip of a series' page: another cover open, another title under it.
    @Test func theTitleIsOfTheOpenBook() async throws {
        let strip = StripPlace(), window = try show(try await start(.halfAYear()), strip: strip)
        defer { window.isHidden = true }
        try await expect(window, says: ["The Long Causeway"], not: ["A Harbor in Winter"])
        strip.go(to: 2, glides: false)
        try await expect(window, says: ["A Harbor in Winter"], not: ["The Long Causeway"])
    }

    @Test func allFinishedBooksWithTheDayOfTheirMark() async throws {
        let (window, _) = try showFinished(try await start(.halfAYear()))
        defer { window.isHidden = true }
        try await expect(window, says: ["Finished Books", "Dec 20", "Dec 15", "Oct 20"], not: ["Dec 30"])
    }

    private func showFinished(_ app: AppModel, style: UIUserInterfaceStyle = .light, type: UIContentSizeCategory = .large) throws -> (UIWindow, StatsModel) {
        let client = try #require(app.client), library = try #require(app.library)
        let model = StatsModel(api: client, timeZone: .gmt, now: { CalendarDay(key: "2026-12-31")!.date })
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 900)
        window.overrideUserInterfaceStyle = style
        let page = UIHostingController(rootView: NavigationStack { FinishedBooksPage(client: client, library: library, model: model) { _ in } }
            .environment(app).environment(\.downloadStore, app.downloadStore))
        page.traitOverrides.preferredContentSizeCategory = type
        window.rootViewController = page
        window.makeKeyAndVisible()
        return (window, model)
    }

    @Test func withNoFinishedBooksThePageSaysSo() async throws {
        let app = try await start(HeardServer(days: [], books: [.init(title: "Low Water", hours: 4, length: 11, last: "12-30", isFinished: false)]))
        let (window, _) = try showFinished(app)
        defer { window.isHidden = true }
        try await expect(window, says: ["Finished Books", "No Finished Books Yet", "Mark a book as finished"], not: ["Try Again"])
    }

    /// The listening and the marks come with two answers, and either can be missing.
    @Test(arguments: [true, false]) func finishedBooksThatCannotBeLoadedSaySo(hasLibrary: Bool) async throws {
        let server = HeardServer.halfAYear()
        if !hasLibrary { server.loseSignal() }
        let app = try await start(server)
        server.loseSignal(hasLibrary)
        let (window, model) = try showFinished(app)
        defer { window.isHidden = true }
        try await expect(window, says: ["Finished Books", "Can't Load Your Finished Books", "Can't reach the server", "Try Again"], not: ["Yet"])
        server.loseSignal(false)
        if hasLibrary { await model.load() } else { await app.library?.load() }
        try await expect(window, says: ["Dec 20", "Dec 15"], not: ["Try Again"])
    }

    @Test func aWideWindowHasThePersonBesideTheBooks() async throws {
        let window = try show(try await start(.halfAYear()), width: 1000, height: 900)
        defer { window.isHidden = true }
        try await expect(window, says: ["Listening since", "Listening Stats", "Recent Books", "The Long Causeway"])
        // Counted from below.
        let lines = try Screen.lines(of: window)
        let person = try #require(lines.first { $0.text.contains("Listening since") }?.place), books = try #require(lines.first { $0.text.contains("Recent Books") }?.place)
        #expect(person.maxX < books.minX && books.midY > person.midY, "\(person) \(books)")
    }

    @Test func theLargestTextFits() async throws {
        let window = try show(try await start(.halfAYear()), height: 2700, type: .accessibilityExtraExtraExtraLarge)
        defer { window.isHidden = true }
        try await expect(window, says: ["Listening since", "Hours", "Days", "Listening Stats", "Recent Books"])
    }

    @Test func withNothingFinishedThereIsNoMore() async throws {
        let server = HeardServer(days: HeardServer.days(12, 28...30), books: [.init(title: "Low Water", hours: 4, length: 11, last: "12-30", isFinished: false)])
        let window = try show(try await start(server))
        defer { window.isHidden = true }
        try await expect(window, says: ["Listening since December 2026", "Hours", "Books", "Recent Books", "Low Water"], not: ["Show All"])
    }

    @Test func someoneNewIsToldWhatComesHere() async throws {
        let app = try await start(HeardServer(days: [], books: []))
        let window = try show(app)
        defer { window.isHidden = true }
        try await expect(window, says: ["demo", "Add Photo", "Listening Stats", "No Listening Yet"], not: ["Hours", "since", "2026", "Recent Books"])
    }

    @Test func withNoSignalThePersonIsThereAndWhatWaits() async throws {
        let server = HeardServer.halfAYear(), app = try await start(server)
        server.loseSignal()
        await app.library?.load()
        var record = ListeningRecord(session: LocalSession(libraryItemId: "b0", displayTitle: "The Long Causeway", displayAuthor: "", duration: 43_200, startTime: 0, now: Date()))
        record.unsent = 1500
        record.session.timeListening = 1500
        try app.downloadStore.listening.save(record)
        await app.sync?.refresh()
        let window = try show(app)
        defer { window.isHidden = true }
        try await expect(window, says: ["demo", "Offline · 25 min", "Can't Load Your Listening", "Try Again"])
    }

    @Test func withEverythingSentNothingIsSaidOfIt() async throws {
        let window = try show(try await start(.halfAYear()))
        defer { window.isHidden = true }
        try await expect(window, says: ["demo", "Recent Books"], not: ["Offline", "All on your server", "Waiting"])
    }

    @Test func aPhotoStandsAloneWithoutWords() async throws {
        let app = try await start(.halfAYear())
        await app.photo?.choose { UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).pngData { UIColor.systemTeal.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 600)) } }
        #expect(app.photo?.picture != nil)
        let window = try show(app)
        defer { window.isHidden = true }
        try await expect(window, says: ["demo", "Recent Books"], not: ["Add Photo", "Change Photo", "Choose Photo"])
    }

    @Test func theNumbersSaySingularAndMinutes() throws {
        let stats = try JSONDecoder().decode(ListeningStats.self, from: Data(#"{"totalTime":2520,"days":{"2026-12-30":2520},"items":{}}"#.utf8))
        let marked = MediaProgress(libraryItemId: "m", currentTime: 0, duration: 9, isFinished: true, finishedAt: 1)
        let recap = ListeningRecap(stats: stats, progress: ["m": marked], books: { _ in nil }, series: { _ in nil }, lastHeard: { _ in nil }, now: CalendarDay(key: "2026-12-31")!.date, timeZone: .gmt)
        #expect(ProfileView.figures(recap, knowsBooks: true).map { "\($0.value) \($0.name)" } == ["42 Minutes", "1 Book", "1 Day"])
        #expect(ProfileView.figures(recap, knowsBooks: false).map(\.name) == ["Minutes", "Day"])
        // Only old books, moved over and marked.
        let none = try JSONDecoder().decode(ListeningStats.self, from: Data(#"{"totalTime":0,"days":{},"items":{}}"#.utf8))
        func figures(_ progress: [String: MediaProgress]) -> [String] {
            ProfileView.figures(ListeningRecap(stats: none, progress: progress, books: { _ in nil }, series: { _ in nil }, lastHeard: { _ in nil }, now: .now, timeZone: .gmt), knowsBooks: true)
                .map { "\($0.value) \($0.name)" }
        }
        #expect(figures(["m": marked]) == ["1 Book"] && figures([:]).isEmpty)
    }

    /// An open Duo is 950 wide, with the tabs at its right side.
    @Test func theHalvesMeetOnTheFold() {
        #expect(HalfPlace.crease(left: 16, width: 850, screen: 950) == 459)
        #expect(HalfPlace.crease(left: 16, width: 370, screen: 402) == 185)
        // The player beside the pages, and a window far from the middle.
        #expect(HalfPlace.crease(left: 491, width: 380, screen: 950) == 190)
        #expect(HalfPlace.crease(left: 0, width: 600, screen: 1400) == 300)
    }

    /// The page is laid out for the width it measures, and that adds up to a last digit more.
    @Test func aRoundingErrorIsNoOtherPlace() {
        let place = HalfPlace(CGRect(x: 16, y: 0, width: 835, height: 0))
        #expect(HalfPlace(CGRect(x: 15.99999999999983, y: 0, width: 835.0000000000003, height: 0)) == place)
        #expect(HalfPlace(CGRect(x: 16.00000000000017, y: 0, width: 834.9999999999997, height: 0)) == place)
        #expect(HalfPlace(CGRect(x: 16, y: 0, width: 834.6666666666667, height: 0)).width <= 834.6666666666667)
    }
}
