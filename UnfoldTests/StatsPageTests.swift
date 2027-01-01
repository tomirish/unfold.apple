import SwiftUI
import Testing
import UIKit
@testable import Unfold
@testable import UnfoldKit

/// Listening Stats of someone who finished many books, or none, drawn as tall as it is.
@MainActor
@Suite(.serialized)
struct StatsPageTests {
    /// This many days of listening up to today, all of it in the first of the books, and this many books finished today.
    private final class ListeningServer: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var statsCount = 0
        private var isAway = false
        private var holds = false
        private let days: Int, books: Int
        var statsAsked: Int { lock.withLock { statsCount } }

        init(days: Int, books: Int) {
            self.days = days
            self.books = books
        }

        /// Of single books: refused, or not answered before it is over.
        func lose(_ isLost: Bool) { lock.withLock { isAway = isLost } }
        func hold(_ isHeld: Bool) { lock.withLock { holds = isHeld } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let path = request.url?.path() ?? ""
            func ok(_ json: String) -> HTTPResponse { HTTPResponse(status: 200, body: Data(json.utf8)) }
            if path.hasSuffix("/listening-stats") {
                lock.withLock { statsCount += 1 }
                let today = CalendarDay(Date(), in: .current)
                let heard = (0..<days).map { #""\#(today.adding(-$0).key)":\#(600 + $0 % 7 * 900)"# }.joined(separator: ",")
                let items = (0..<5).map { #""b\#($0)":{"id":"b\#($0)","timeListening":\#(9000 - $0 * 1000),"mediaMetadata":{"title":"Book \#($0)","authors":[{"name":"An Author"}]}}"# }
                return ok(#"{"totalTime":\#(days * 3000),"today":600,"days":{\#(heard)},"items":{\#(items.joined(separator: ","))}}"#)
            }
            if path.hasSuffix("/listening-sessions") || path.contains("/item/listening-sessions/") {
                if path.contains("/item/") {
                    while lock.withLock({ holds }) { try await Task.sleep(for: .milliseconds(10)) }
                    if lock.withLock({ isAway }) { throw URLError(.notConnectedToInternet) }
                }
                let today = CalendarDay(Date(), in: .current)
                let rows = (0..<days).map { #"{"id":"s\#($0)","libraryItemId":"b0","mediaType":"book","displayTitle":"Book 0","date":"\#(today.adding(-$0).key)","timeListening":\#(600 + $0 % 7 * 900),"updatedAt":\#(Int(today.adding(-$0).date.timeIntervalSince1970 * 1000))}"# }
                return ok(#"{"numPages":1,"sessions":[\#(rows.joined(separator: ","))]}"#)
            }
            if path == "/api/me" {
                let now = Int(Date().timeIntervalSince1970 * 1000)
                let rows = (0..<books).map { #"{"libraryItemId":"f\#($0)","isFinished":true,"currentTime":9,"duration":9,"finishedAt":\#(now - $0),"lastUpdate":\#(now)}"# }
                return ok(#"{"mediaProgress":[\#(rows.joined(separator: ","))]}"#)
            }
            return HTTPResponse(status: 404, body: Data())
        }
    }

    /// Keeps a movement at its start until it is let go: no test has to be quick enough to see one. Or skips it,
    /// for a test of the page as it is after that.
    @MainActor private final class Hold {
        private(set) var isOn = false
        private var isSkipped = false
        func on() { isOn = true }
        func letGo() { isOn = false }
        func skip() { isSkipped = true }
        /// Starts in the far future while held, and so has not begun at any moment there is.
        func now() -> Date { isOn ? .distantFuture : Date() }
        func wait(_ seconds: TimeInterval) async throws {
            if isSkipped { return }
            guard isOn else { return try await Task.sleep(for: .seconds(seconds)) }
            while isOn { try await Task.sleep(for: .milliseconds(10)) }
        }
    }

    /// Knows whether its book and bars have come to rest: they stand still for a moment before they move too.
    private final class PageWindow: UIWindow {
        var opening: BookOpening?, turn: SoundWaveTurn?
    }

    private let book = Hold(), wave = Hold()

    private let defaults = UserDefaults(suiteName: "unfold-stats-page-\(UUID().uuidString)")!

    private func open(_ server: ListeningServer, width: CGFloat, height: CGFloat = 3800, range: StatsRange = .year, picked: PickedBook = PickedBook()) async throws -> PageWindow {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)")
        let app = AppModel(store: InMemorySecretStore(person()), transport: server, downloadStore: DownloadStore(root: folder)) { SilentEngine() }
        CoverStore.shared.empty()
        await app.start()
        await app.library?.load()
        let client = try #require(app.client), library = try #require(app.library)
        let model = StatsModel(api: client, defaults: defaults)
        model.pick(range)
        if picked.book != nil { await model.load() }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = PageWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.overrideUserInterfaceStyle = .light
        let opening = BookOpening(now: book.now, wait: book.wait), turn = SoundWaveTurn(now: wave.now, wait: wave.wait)
        (window.opening, window.turn) = (opening, turn)
        let host = UIHostingController(rootView: NavigationStack { StatsView(client: client, library: library, model: model, opening: opening, turn: turn, picked: picked) { _ in } }.environment(app))
        host.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = host
        window.isHidden = false
        return window
    }

    /// A point to a pixel.
    private func picture(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Taller than the screen: the layers are drawn, for a picture of the screen would be empty.
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
    }

    /// Asked again until it answers yes, or for ten seconds.
    private func wait(until done: () throws -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            if try done() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The page's picture once the book lies open and nothing on it moves.
    private func settled(_ window: PageWindow) async throws -> UIImage {
        var last = picture(window), bytes = try pixels(last).bytes, same = 0
        let isStill = try await wait {
            let isAtRest = book.isOn || window.opening?.isOpen == true && (wave.isOn || window.turn?.isStill == true)
            let now = picture(window), new = try pixels(now).bytes
            same = try isAtRest && new.count == bytes.count && isSame(new, bytes, count: new.count) && longestGap(now) != nil ? same + 1 : 0
            (last, bytes) = (now, new)
            return same == 4
        }
        try #require(isStill, "the page never stood still")
        return last
    }

    /// The page's picture.
    private func page(days: Int, books: Int, width: CGFloat, range: StatsRange = .year) async throws -> UIImage {
        book.skip()
        wave.skip()
        let server = ListeningServer(days: days, books: books)
        let window = try await open(server, width: width, range: range)
        defer { window.isHidden = true }
        let picture = try await settled(window)
        let pictures = FileManager.default.temporaryDirectory.appending(path: "Unfold pictures")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try picture.pngData()?.write(to: pictures.appending(path: "stats-\(range)-\(Int(width))-\(days)-days-\(books)-books.png"))
        return picture
    }

    /// The switch, turned by hand.
    private func pick(_ range: StatsRange, in window: UIWindow) async throws {
        func control(_ view: UIView) -> UISegmentedControl? { view as? UISegmentedControl ?? view.subviews.lazy.compactMap(control).first }
        try #require(try await wait { control(window) != nil }, "the page has no switch")
        let control = try #require(control(window))
        control.selectedSegmentIndex = try #require(StatsRange.allCases.firstIndex(of: range))
        control.sendActions(for: .valueChanged)
    }

    /// Compared as memory: a debug build takes a second to go through a page point by point.
    private func isSame(_ one: [UInt8], from: Int = 0, _ other: [UInt8], from start: Int = 0, count: Int) -> Bool {
        one.withUnsafeBytes { one in other.withUnsafeBytes { memcmp(one.baseAddress! + from, $0.baseAddress! + start, count) == 0 } }
    }

    /// Four bytes for each pixel: red, green, blue and one that is always the same.
    private func pixels(_ picture: UIImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let image = try #require(picture.cgImage), width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (bytes, width, height)
    }

    /// How many points have the full accent, a deep blue: the closed book's cover is all of it.
    private func accent(_ picture: UIImage) throws -> Int {
        let bytes = try pixels(picture).bytes
        return stride(from: 0, to: bytes.count, by: 4).count { Int(bytes[$0 + 2]) - Int(bytes[$0]) > 125 }
    }

    /// How much shorter than its neighbour a half of the page is: the longest stretch with nothing in it, in
    /// points. Nil while there is no page yet. The calendar of a month may go on below what stands beside it.
    private func longestGap(_ picture: UIImage, butTheEnd: Bool = false) throws -> Int? {
        let (pixels, width, height) = try self.pixels(picture)
        let empty = Array(repeating: pixels.prefix(4), count: width).flatMap(\.self)
        // At times the window's foot, far below the page, stays white: one color from edge to edge is nothing of the page.
        let isPlain = (0..<height).map { y in isSame(pixels, from: y * width * 4, pixels, from: (y * width + 1) * 4, count: (width - 1) * 4) }
        let halves = [40..<(width / 2 - 40), (width / 2 + 40)..<(width - 40)].map { half in
            (0..<height).map { y in !isPlain[y] && !isSame(pixels, from: (y * width + half.lowerBound) * 4, empty, count: half.count * 4) }
        }
        let rows = (0..<height).filter { halves[0][$0] || halves[1][$0] }
        guard let top = rows.first, let bottom = rows.last, bottom - top > 300 else { return nil }
        var worst = 0
        for half in halves {
            var empty = 0, gap = 0
            for y in top...bottom {
                empty = half[y] ? 0 : empty + 1
                if !butTheEnd { worst = max(worst, empty) } else if half[y] { worst = max(worst, gap) }
                gap = empty
            }
        }
        return worst
    }

    @Test(arguments: [0, 1, 7, 90], [340, 40, 4]) func noHalfOfAWidePageIsLeftEmpty(books: Int, days: Int) async throws {
        let gap = try #require(try longestGap(try await page(days: days, books: books, width: 900)))
        // The room beside a title is about 60 high.
        #expect(gap < 100, "\(gap)")
    }

    @Test(arguments: StatsRange.allCases, [340, 4]) func norInAnotherRange(range: StatsRange, days: Int) async throws {
        let gap = try #require(try longestGap(try await page(days: days, books: 7, width: 900, range: range), butTheEnd: range == .month || range == .week))
        #expect(gap < 100, "\(gap)")
    }

    /// The heading, a figure and the rows are the range's own, and the switch is remembered.
    @Test func thePageFollowsTheSwitch() async throws {
        let server = ListeningServer(days: 800, books: 3)
        let window = try await open(server, width: 390, height: 1400, range: .month)
        defer { window.isHidden = true }
        let stats = try JSONDecoder().decode(ListeningStats.self, from: try await server.send(URLRequest(url: URL(string: "/listening-stats")!)).body)
        let summary = ListeningSummary(stats: stats, now: Date(), timeZone: .current, firstWeekday: Calendar.current.firstWeekday)
        for range in [StatsRange.week, .year, .all, .month] {
            try await pick(range, in: window)
            let total = try #require(summary.total(of: range))
            // A new year has its biggest day after seven days, and its best run after three.
            let early = range != .year ? [] : (total.daysHeard < 7 ? ["Biggest Day"] : []) + (total.daysHeard < 3 ? ["Best Run"] : [])
            let own = switch range {
            case .week, .month: ["Books", "Most"]
            case .year: ["Biggest Day", "Best Run"].filter { !early.contains($0) }
            case .all: ["Since", "Biggest Day", "Best Run"]
            }
            try await expect(window, says: [total.title(summary), "\(DurationText.length(total.seconds)) on \(count(total.daysHeard, "day"))"] + own,
                             not: range == .all ? ["Books", "Average"] : range == .year ? ["Since", "Average"] + early : ["Since", "Best Run"], "\(range)")
            #expect(defaults.string(forKey: StatsModel.rangeKey) == range.rawValue)
        }
    }

    /// Another range starts from the bars before it and comes to rest as if the page had opened with it.
    @Test func anotherRangeWavesAndSettles() async throws {
        let window = try await open(ListeningServer(days: 340, books: 0), width: 390)
        defer { window.isHidden = true }
        _ = try await settled(window)
        wave.on()
        try await pick(.week, in: window)
        let start = try await settled(window)
        wave.letGo()
        #expect(try await wait { try accent(picture(window)) != accent(start) }, "the wave never began")
        let after = try await settled(window)
        let straight = try await page(days: 340, books: 0, width: 390, range: .week)
        #expect(try accent(after) == accent(straight))
    }

    // MARK: Words

    private func summary(_ days: [String: Double], now: String) throws -> ListeningSummary {
        let stats = try JSONDecoder().decode(ListeningStats.self, from: try JSONSerialization.data(withJSONObject: ["days": days]))
        return ListeningSummary(stats: stats, now: try #require(CalendarDay(key: now)).date, timeZone: .gmt, firstWeekday: 1)
    }

    private func titles(_ range: StatsRange, _ backs: [Int], _ summary: ListeningSummary) -> [String?] {
        backs.map { summary.total(of: range, back: $0)?.title(summary) }
    }

    @Test func otherTimesHaveTheirNames() throws {
        let summary = try summary(["2025-01-01": 60], now: "2027-01-01")
        #expect(titles(.week, [0, 1], summary) == ["This Week", "Last Week"])
        let weeks = titles(.week, [2, 60], summary).map { $0 ?? "" }
        #expect(weeks[0].contains("13") && weeks[0].contains("19") && weeks[0].contains("2026") && weeks[1].contains("2025"), "\(weeks)")
        #expect(titles(.month, [0, 1, 12], summary) == ["January", "December 2026", "January 2026"])
        #expect(titles(.year, [0, 1], summary) == ["2027", "2026"])
    }

    /// The same way in every range and at every width.
    @Test func timesOverTheBarsAreWrittenOneWay() throws {
        let summary = try summary(["2026-12-24": 5400, "2026-12-23": 3000, "2026-11-24": 45000], now: "2026-12-24")
        func times(_ range: StatsRange) throws -> [String] {
            let total = try #require(summary.total(of: range))
            return total.bars.filter { $0.seconds > 0 }.map { $0.time(total) }
        }
        #expect(try times(.week) == [hard("50 m"), hard("1 h 30")] && times(.year) == [hard("12 h"), hard("2 h")] && times(.all) == [hard("14 h")])
    }

    @Test func theGrayLineComparesTheSameDays() throws {
        func line(_ range: StatsRange, _ days: [String: Double], back: Int = 0, now: String = "2026-12-24") throws -> String? {
            let summary = try summary(days, now: now)
            return summary.total(of: range, back: back)?.line(summary, back: back)
        }
        let days: [String: Double] = ["2026-12-24": 3600, "2026-12-17": 60, "2026-12-10": 7200, "2026-11-24": 3600 + 7260 + 7200, "2025-12-24": 60]
        #expect(try line(.week, days) == hard("59 min more than last week by Thursday"))
        #expect(try line(.week, days, back: 1) == hard("1 h 59 min less than the week before"))
        #expect(try line(.month, days) == hard("2 h less than November by the 24th"))
        #expect(try line(.year, ["2026-12-24": 3600, "2025-12-24": 3590]) == "As much as 2025 by December 24")
        #expect(try line(.all, days) == "Since December 24, 2025")
        #expect(try line(.week, ["2026-12-24": 60]) == "Your first week" && line(.year, ["2026-12-24": 60]) == "Your first year")
        // Nothing yet: the page says so, with a way back.
        #expect(try line(.month, ["2026-12-31": 60], now: "2027-01-01") == nil)
    }

    /// Turned, folded and opened with the page on screen, it looks as if it had been opened that way.
    @Test(arguments: StatsRange.allCases) func thePageFollowsItsWindowsWidth(range: StatsRange) async throws {
        book.skip()
        wave.skip()
        let turned = try await open(ListeningServer(days: 340, books: 7), width: 900, range: range)
        defer { turned.isHidden = true }
        _ = try await settled(turned)
        for width in [640.0, 900, 390] {
            turned.frame.size.width = width
            let fresh = try await open(ListeningServer(days: 340, books: 7), width: width, range: range)
            defer { fresh.isHidden = true }
            let new = try pixels(try await settled(fresh)), old = try pixels(try await settled(turned))
            try #require(new.bytes.count == old.bytes.count)
            let line = new.width * 4
            let other = (0..<new.height).map { $0 * line }.filter { !isSame(new.bytes, from: $0, old.bytes, from: $0, count: line) }
                .reduce(0) { sum, y in sum + zip(new.bytes[y..<(y + line)], old.bytes[y..<(y + line)]).count { abs(Int($0) - Int($1)) > 24 } }
            #expect(other < new.bytes.count / 1000, "\(range) at \(width): \(other)")
        }
    }

    private let tapped = DayBook(id: "b0", title: "Book 0", isPodcast: false, seconds: 4500)

    /// With a book tapped: its name and all its days in place of the month, until another range is picked.
    @Test func aBookShowsItsOwnDays() async throws {
        book.skip()
        let server = ListeningServer(days: 3, books: 0)
        server.hold(true)
        let window = try await open(server, width: 390, height: 900, range: .month, picked: PickedBook(tapped))
        defer { window.isHidden = true }
        try await expect(window, says: ["Book 0", "Asking your server for its days", "Books"], not: ["Your first month", "Average a Day"])
        server.hold(false)
        try await expect(window, says: ["Book 0", "1 h 15 min on 3 days"], not: ["Asking your server"])
        try await pick(.week, in: window)
        try await expect(window, says: ["This Week", "Books", "Average a Day"], not: ["Book 0"])
    }

    /// The bar lies over the top of the page, and nothing of the page may stay under it. On a Duo it goes away on the way
    /// down and comes back a moment after the tap: here the window's edge does the same.
    @Test(arguments: [0.0, 300]) func aTappedBookLeavesThePageAtItsTop(down: Double) async throws {
        book.skip()
        wave.skip()
        let screen = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first).screen.bounds, picked = PickedBook()
        let window = try await open(ListeningServer(days: 40, books: 0), width: screen.width, height: 360, range: .month, picked: picked)
        defer { window.isHidden = true }
        try await expect(window, says: ["Listening Stats", "All Time"])
        func page(_ view: UIView) -> UIScrollView? { view as? UIScrollView ?? view.subviews.lazy.compactMap(page).first }
        let host = try #require(window.rootViewController)
        host.additionalSafeAreaInsets.top = 58
        window.layoutIfNeeded()
        let scroll = try #require(page(window)), top = -scroll.adjustedContentInset.top
        #expect(try await becomes { scroll.contentSize.height > 500 })
        for one in [tapped, nil] {
            if down > 0 { host.additionalSafeAreaInsets.top = 0 }
            scroll.contentOffset.y = top + down
            try await Task.sleep(for: .milliseconds(300))
            withAnimation(.smooth(duration: 0.45)) { picked.book = one }
            try await Task.sleep(for: .milliseconds(100))
            host.additionalSafeAreaInsets.top = 58
            try await Task.sleep(for: .seconds(1.5))
            #expect(abs(scroll.contentOffset.y - top) < 1, "\(scroll.contentOffset.y) in place of \(top)")
            try await expect(window, says: ["Listening Stats", "All Time"] + (one == nil ? [] : ["Book 0"]), not: one == nil ? ["Book 0"] : [])
        }
    }

    @Test func aRefreshKeepsTheTappedBook() async throws {
        book.skip()
        let server = ListeningServer(days: 3, books: 0), window = try await open(server, width: 390, height: 900, range: .month, picked: PickedBook(tapped))
        defer { window.isHidden = true }
        try await expect(window, says: ["Book 0", "1 h 15 min on 3 days"])
        func refresher(_ view: UIView) -> UIRefreshControl? { (view as? UIScrollView)?.refreshControl ?? view.subviews.lazy.compactMap(refresher).first }
        let asked = server.statsAsked
        try #require(refresher(window)).sendActions(for: .valueChanged)
        #expect(try await wait { server.statsAsked == asked + 1 })
        try await Task.sleep(for: .seconds(1))
        try await expect(window, says: ["Book 0", "1 h 15 min on 3 days"], not: ["Asking your server"])
    }

    @Test func withNoSignalABookSaysSo() async throws {
        book.skip()
        let server = ListeningServer(days: 3, books: 0)
        server.lose(true)
        let window = try await open(server, width: 390, height: 900, range: .week, picked: PickedBook(tapped))
        defer { window.isHidden = true }
        try await expect(window, says: ["Book 0", "Can't reach the server", "Try Again", "Books"])
    }

    @Test func aBooksSpanSaysItsYearsAndWhatIsMissing() throws {
        func span(_ days: [String], isWhole: Bool = true) throws -> String {
            let summary = try summary(["2026-12-24": 60], now: "2026-12-24")
            let total = summary.total(of: BookDays(days: Dictionary(uniqueKeysWithValues: days.map { (CalendarDay(key: $0)!, 60) }), isWhole: isWhole), most: 8)
            return BookHeading.span(total, isWhole: isWhole, today: summary.today)
        }
        #expect(try span(["2026-10-29", "2026-11-02"]) == "October 29 to November 2" && span(["2026-10-29"]) == "October 29")
        #expect(try span(["2025-10-29", "2026-11-02"]) == "October 29, 2025 to November 2, 2026")
        #expect(try span(["2026-10-29", "2026-11-02"], isWhole: false).hasPrefix("Since October 29. What was before"))
    }

    /// It opens with the page and then lies still; a pull to refresh leaves it open.
    @Test func theBookOpensWithThePageAndNotAfterARefresh() async throws {
        let server = ListeningServer(days: 340, books: 1)
        book.on()
        let window = try await open(server, width: 390)
        defer { window.isHidden = true }
        let closed = try accent(try await settled(window))
        book.letGo()
        // A cover is all accent, and pages have it in bars and squares only.
        #expect(try await wait { try accent(picture(window)) < closed }, "the book was never closed")
        let lies = try await settled(window), open = lies.pngData()
        #expect(try accent(lies) < closed)

        func refresher(_ view: UIView) -> UIRefreshControl? {
            (view as? UIScrollView)?.refreshControl ?? view.subviews.lazy.compactMap(refresher).first
        }
        let asked = server.statsAsked
        try #require(refresher(window)).sendActions(for: .valueChanged)
        #expect(try await wait { server.statsAsked == asked + 1 })
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            #expect(picture(window).pngData() == open)
        }
    }

    /// Two books of a day with their times. The one that is gone is there, and opens nothing.
    @Test func aDaysBooksSayWhenTheyWereHeard() async throws {
        let app = AppModel(store: InMemorySecretStore(person()), transport: ListeningServer(days: 1, books: 0),
                           downloadStore: DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Unfold tests \(UUID().uuidString)"))) { SilentEngine() }
        await app.start()
        let day = CalendarDay(key: "2026-12-23")!, morning = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 7, minute: 10))!
        func session(_ item: String, _ title: String, after hours: Double, minutes: Double, heard: Double? = nil) -> ListenedSession {
            let start = morning.addingTimeInterval(hours * 3600)
            return ListenedSession(id: "\(item)\(hours)", day: day, itemID: item, title: title, isPodcast: false, seconds: (heard ?? minutes) * 60,
                                   startedAt: start, updatedAt: start.addingTimeInterval(minutes * 60))
        }
        let shelf = Sessions(sessions: [session("b1", "Field Notes", after: 0, minutes: 55)] + (0..<5).map { session("b2", "Salt and Iron", after: 2 + Double($0), minutes: 20) }
            + [session("b3", "Gone Since", after: 10, minutes: 300, heard: 9)])
        let books = DayBooks(source: MonthBooks(api: shelf))
        await books.load(day.month)
        let detail = DayDetail(day: day, seconds: 9840, books: books, finished: [], client: try #require(app.client), isThere: { $0.id != "b3" }) { _ in }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = UIHostingController(rootView: detail.padding())
        window.isHidden = false
        defer { window.isHidden = true }
        func time(_ hour: Int, _ minute: Int) -> String {
            Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: hour, minute: minute))!.formatted(date: .omitted, time: .shortened)
        }
        try await expect(window, says: ["Field Notes", "\(time(7, 10)) to \(time(8, 5))", "Salt and Iron", "\(time(11, 10)) to \(time(11, 30))", "and 2 more", "Gone Since", "Started \(time(17, 10))"],
                         not: ["\(time(12, 10)) to"])
    }

    private struct Sessions: SessionsAPI {
        let sessions: [ListenedSession]
        func listeningSessions(page: Int, size: Int) async throws -> SessionPage { SessionPage(sessions: sessions, pages: 1) }
        func listeningSessions(of item: String, page: Int, size: Int) async throws -> SessionPage { SessionPage(sessions: sessions.filter { $0.itemID == item }, pages: 1) }
    }
}
