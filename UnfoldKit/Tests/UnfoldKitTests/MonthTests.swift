import Foundation
import Testing
@testable import UnfoldKit

/// A server's sessions, newest first, handed out a page at a time.
private final class SessionShelf: SessionsAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [ListenedSession]
    private var log: [Int] = []
    private var broken: Set<Int> = []
    private var held: Set<Int> = []
    private let saysHowMany: Bool
    /// The server doesn't have them any more.
    private let gone: Set<String>
    private var ofItems: [String] = []

    init(_ sessions: [ListenedSession], saysHowMany: Bool = true, gone: Set<String> = []) {
        self.gone = gone
        self.sessions = sessions
        self.saysHowMany = saysHowMany
    }

    func listeningSessions(of item: String, page: Int, size: Int) async throws -> SessionPage {
        lock.withLock { ofItems.append(item) }
        if gone.contains(item) { throw ABSError.server(404) }
        if lock.withLock({ broken.contains(page) }) { throw ABSError.offline }
        return lock.withLock {
            let own = sessions.filter { $0.itemID == item }
            return SessionPage(sessions: Array(own.dropFirst(page * size).prefix(size)), pages: (own.count + size - 1) / size)
        }
    }

    var askedOfItems: [String] { lock.withLock { ofItems } }
    var asked: [Int] { lock.withLock { log } }
    func add(_ session: ListenedSession) { lock.withLock { sessions.insert(session, at: 0) } }
    func fail(_ page: Int, _ fails: Bool = true) { lock.withLock { if fails { broken.insert(page) } else { broken.remove(page) } } }
    func hold(_ page: Int, _ holds: Bool = true) { lock.withLock { if holds { held.insert(page) } else { held.remove(page) } } }

    func listeningSessions(page: Int, size: Int) async throws -> SessionPage {
        let isBroken = lock.withLock {
            log.append(page)
            return broken.contains(page)
        }
        if isBroken { throw ABSError.offline }
        while lock.withLock({ held.contains(page) }) { try await Task.sleep(for: .milliseconds(1)) }
        return lock.withLock {
            SessionPage(sessions: Array(sessions.dropFirst(page * size).prefix(size)),
                        pages: saysHowMany ? (sessions.count + size - 1) / size : nil)
        }
    }
}

private func session(_ key: String, _ item: String? = "b1", seconds: Double = 60, hour: Double = 12, updated: String? = nil,
                     id: String? = nil) -> ListenedSession {
    ListenedSession(id: id ?? "\(key)-\(item ?? "none")-\(hour)", day: day(key), itemID: item, title: "Book \(item ?? "")", isPodcast: false,
                    seconds: seconds, updatedAt: day(updated ?? key).date.addingTimeInterval((hour - 12) * 3600))
}

/// One session a day, newest first, ending on `last`.
private func daily(_ count: Int, last: String = "2026-12-23") -> [ListenedSession] {
    (0..<count).map { session(day(last).adding(-$0).key) }
}

private let december = CalendarMonth(year: 2026, month: 12)

struct MonthBooksTests {
    @Test func theOneHeardLongestIsFirst() async throws {
        let shelf = SessionShelf([session("2026-12-23", "b2", seconds: 50, hour: 20), session("2026-12-23", "b1", seconds: 60, hour: 18),
                                  session("2026-12-23", "b2", seconds: 20, hour: 9), session("2026-12-22", "b1", seconds: 5)])
        let covers = try await MonthBooks(api: shelf, size: 10).books(of: december)
        #expect(covers[day("2026-12-23")] == [DayBook(id: "b2", title: "Book b2", isPodcast: false, seconds: 70), DayBook(id: "b1", title: "Book b1", isPodcast: false, seconds: 60)])
        #expect(covers[day("2026-12-22")]?.first?.id == "b1")
        #expect(covers.count == 2)
    }

    @Test func pagingStopsWhenTheMonthIsComplete() async throws {
        let shelf = SessionShelf(daily(300))
        let covers = try await MonthBooks(api: shelf, size: 10).books(of: december)
        #expect(covers.count == 23)
        #expect(shelf.asked == [0, 1, 2])
    }

    /// Far back, it looks for the month instead of reading everything since.
    @Test func anOldMonthIsFoundWithoutReadingAllSince() async throws {
        let shelf = SessionShelf(daily(700))
        let covers = try await MonthBooks(api: shelf, size: 10).books(of: CalendarMonth(year: 2025, month: 3))
        #expect(covers.count == 31)
        #expect(Set(shelf.asked).count <= 17, "\(shelf.asked)")
        #expect(Set(shelf.asked).count == shelf.asked.count)
    }

    @Test func steppingBackAsksOnlyForWhatIsNew() async throws {
        let shelf = SessionShelf(daily(300))
        let source = MonthBooks(api: shelf, size: 10)
        _ = try await source.books(of: december)
        let november = try await source.books(of: december.adding(-1))
        #expect(november.count == 30)
        #expect(Set(shelf.asked).count == shelf.asked.count)
        let before = shelf.asked.count
        _ = try await source.books(of: december)
        #expect(shelf.asked.count == before)
    }

    /// The month's edges by the server's clock can be most of a day from UTC's.
    @Test func sessionsAtTheEdgesOfTheMonthAreFound() async throws {
        // In Tokyo 1 December begins at 15:00 UTC on 30 November.
        let tokyo = [session("2026-12-01", "b8", seconds: 10, hour: 23.5, updated: "2026-11-30"),
                     session("2026-12-01", "b9", hour: 16, updated: "2026-11-30")]
        let shelf = SessionShelf(tokyo + daily(40, last: "2026-11-30"))
        #expect(try await MonthBooks(api: shelf, size: 1).books(of: december)[day("2026-12-01")]?.first?.id == "b9")
    }

    /// A session keeps the day it began on, though it was last heard days later.
    @Test func aSessionLeftOpenIsStillItsFirstDays() async throws {
        let left = session("2026-11-30", "b9", updated: "2026-12-03")
        let shelf = SessionShelf(daily(20) + [left] + daily(3, last: "2026-12-03") + daily(60, last: "2026-11-29"))
        let covers = try await MonthBooks(api: shelf, size: 4).books(of: december.adding(-1))
        #expect(covers[day("2026-11-30")]?.first?.id == "b9")
    }

    /// Listening while the calendar is open pushes every session one place down.
    @Test func aNewSessionMeanwhileIsNotCountedTwice() async throws {
        // The last of the first page, 60 seconds of b2, would beat b3's 100 if it counted again.
        var sessions = (0..<30).map { session("2026-12-23", "b\(100 + $0)", seconds: 1, hour: 20 - Double($0) / 100) }
        sessions[9] = session("2026-12-23", "b2", seconds: 60, hour: 19.91)
        sessions.append(session("2026-12-23", "b3", seconds: 100, hour: 1))
        let shelf = SessionShelf(sessions)
        let source = MonthBooks(api: shelf, size: 10)
        shelf.fail(1)
        await #expect(throws: ABSError.offline) { try await source.books(of: december) }
        shelf.fail(1, false)
        shelf.add(session("2026-12-23", "b4", seconds: 1, hour: 21))
        #expect(try await source.books(of: december)[day("2026-12-23")]?.first?.id == "b3")
    }

    @Test func aServerThatRepeatsAPageOrSaysNoCountStillEnds() async throws {
        let repeating = SessionShelf(daily(5), saysHowMany: false)
        #expect(try await MonthBooks(api: repeating, size: 10).books(of: december).count == 5)
        #expect(repeating.asked == [0, 1])
        #expect(try await MonthBooks(api: SessionShelf([]), size: 10).books(of: december).isEmpty)
    }

    @Test func listeningWithoutABookHasNoCover() async throws {
        #expect(try await MonthBooks(api: SessionShelf([session("2026-12-23", seconds: 0)]), size: 10).books(of: december).isEmpty)
        #expect(try await MonthBooks(api: SessionShelf([session("2026-12-23", nil)]), size: 10).books(of: december).isEmpty)
    }

    @Test func leavingStopsTheAsking() async throws {
        let shelf = SessionShelf(daily(300))
        shelf.hold(1)
        let source = MonthBooks(api: shelf, size: 10)
        let task = Task { try await source.books(of: december) }
        while shelf.asked.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(shelf.asked == [0, 1])
    }

    // MARK: One book

    /// Over the end of a month, and again half a year before.
    @Test func aBooksDaysAreAllThereAre() async throws {
        let own = [session("2026-11-02", "b2", seconds: 100, hour: 20), session("2026-11-02", "b2", seconds: 20, hour: 9), session("2026-10-31", "b2", seconds: 30),
                   session("2026-05-05", "b2", seconds: 7)]
        let shelf = SessionShelf(daily(5) + own + daily(3, last: "2026-01-01"))
        let days = try await MonthBooks(api: shelf, size: 3).days(of: "b2", heard: nil)
        #expect(days == BookDays(days: [day("2026-11-02"): 120, day("2026-10-31"): 30, day("2026-05-05"): 7], isWhole: true))
        #expect(shelf.asked.isEmpty, "not all the others are read for it")
        #expect(try await MonthBooks(api: shelf, size: 3).days(of: "none", heard: nil) == BookDays(days: [:], isWhole: true))
    }

    /// One the server doesn't have any more is among all the sessions: until its time is found, and no further than a bound.
    @Test func aBookThatIsGoneIsLookedForAmongAll() async throws {
        let own = [session("2026-11-02", "b2", seconds: 100), session("2026-10-31", "b2", seconds: 30)]
        let shelf = SessionShelf(daily(4) + own + daily(300, last: "2026-10-01"), gone: ["b2"]), source = MonthBooks(api: shelf, size: 3)
        #expect(try await source.days(of: "b2", heard: 130) == BookDays(days: [day("2026-11-02"): 100, day("2026-10-31"): 30], isWhole: true))
        #expect(shelf.asked == [0, 1])
        let cut = try await source.days(of: "b2", heard: 500)
        #expect(!cut.isWhole && cut.days.count == 2 && shelf.asked.count == MonthBooks.mostRead)
    }

    /// Further back than is looked for a book: the month it was tapped in has been read, and tells its days there.
    @Test func aBookThatIsGoneAndWasHeardLongAgoHasTheDaysOfItsMonth() async throws {
        let own = [session("2026-01-08", "b2", seconds: 100), session("2026-01-07", "b2", seconds: 30)]
        let shelf = SessionShelf(daily(300) + own + daily(30, last: "2026-01-06"), gone: ["b2"]), source = MonthBooks(api: shelf, size: 3)
        _ = try await source.books(of: CalendarMonth(year: 2026, month: 1))
        let asked = shelf.asked.count, all = [day("2026-01-08"): 100.0, day("2026-01-07"): 30]
        #expect(try await source.days(of: "b2", heard: 130) == BookDays(days: all, isWhole: true))
        #expect(shelf.asked.count == asked, "it is all there already")
        #expect(try await source.days(of: "b2", heard: 500) == BookDays(days: all, isWhole: false))
        // A refresh asks for both at once, and the month comes while the book is looked for.
        let anew = MonthBooks(api: shelf, size: 3)
        shelf.hold(5)
        async let found = anew.days(of: "b2", heard: 500)
        while shelf.asked.last != 5 { try await Task.sleep(for: .milliseconds(1)) }
        _ = try await anew.books(of: CalendarMonth(year: 2026, month: 1))
        shelf.hold(5, false)
        #expect(try await found.days == all)
    }

    @Test func readsTheSessionsOfOneBook() async throws {
        let net = FakeTransport { _ in HTTPResponse(status: 200, body: Data(#"{"numPages":1,"sessions":[{"id":"s1","libraryItemId":"b1","date":"2026-12-21","timeListening":60}]}"#.utf8)) }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
        #expect(try await client.listeningSessions(of: "b1", page: 0, size: 50).sessions.map(\.id) == ["s1"])
        #expect(net.requests.first?.path == "/api/me/item/listening-sessions/b1")
    }

    @Test func readsThePagesTheServerSends() async throws {
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"""
            {"total":4,"numPages":2,"page":1,"itemsPerPage":50,"sessions":[
              {"id":"s1","libraryItemId":"b1","mediaType":"book","libraryId":"lib","displayTitle":"One","date":"2026-12-21","timeListening":60,"startedAt":1797824600000,"updatedAt":1797824661882},
              {"id":"s2","libraryItemId":"p1","mediaType":"podcast","displayTitle":"Episode 4","mediaMetadata":{"title":"The Tide Table"},"date":"2026-12-20","timeListening":30,"updatedAt":1797824660000},
              {"id":"s3","date":null,"timeListening":null},
              "odd"]}
            """#.utf8))
        }
        let client = ABSClient(server: Sample.server, keeper: TokenKeeper(store: InMemorySecretStore(Sample.credentials()), transport: net), transport: net)
        let page = try await client.listeningSessions(page: 1, size: 50)
        #expect(net.requests.first?.path == "/api/me/listening-sessions")
        #expect(net.requests.first?.url?.query()?.split(separator: "&").sorted() == ["itemsPerPage=50", "page=1"])
        #expect(page.pages == 2)
        #expect(page.sessions.map(\.id) == ["s1", "s2", "s3"])
        #expect(page.sessions[0].day == day("2026-12-21"))
        #expect(page.sessions[0].startedAt == Date(timeIntervalSince1970: 1_797_824_600) && page.sessions[0].libraryID == "lib")
        #expect(page.sessions[1].title == "The Tide Table")
        #expect(page.sessions[1].isPodcast)
        #expect(page.sessions[2].seconds == 0)
    }
}

@MainActor
struct DayBooksTests {
    @Test func aMonthIsAskedForOnceAndTellsEveryDay() async {
        let shelf = SessionShelf(daily(60))
        // More pages than are kept.
        let books = DayBooks(source: MonthBooks(api: shelf, size: 1))
        #expect(books.books(of: day("2026-11-23")) == nil)
        await books.load(december.adding(-1))
        await books.load(december)
        let asked = shelf.asked.count
        await books.load(december.adding(-1))
        await books.load(december)
        #expect(shelf.asked.count == asked && !books.isLoading(december))
        #expect(books.books(of: day("2026-12-23"))?.map(\.id) == ["b1"] && books.books(of: day("2026-12-24")) == [])
        #expect(books.books(of: day("2026-10-31")) == nil)
    }

    @Test func aFailureSaysSoAndCanBeTriedAgain() async {
        let shelf = SessionShelf(daily(3))
        shelf.fail(0)
        let books = DayBooks(source: MonthBooks(api: shelf))
        await books.load(december)
        #expect(books.error(of: december) == .offline && !books.isLoading(december) && books.books(of: day("2026-12-23")) == nil)
        #expect(books.error(of: december.adding(-1)) == nil)
        shelf.fail(0, false)
        await books.load(december)
        #expect(books.error(of: december) == nil && books.books(of: day("2026-12-23"))?.count == 1)
    }

    /// Away from a month and back before the server answered: it is asked for again, and says it is on its way.
    @Test func comingBackToAMonthLeftHalfwayLoadsIt() async throws {
        let shelf = SessionShelf(daily(3))
        shelf.hold(0)
        let books = DayBooks(source: MonthBooks(api: shelf))
        let left = Task { await books.load(december) }
        while shelf.asked.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        #expect(books.isLoading(december))
        left.cancel()
        let back = Task { await books.load(december) }
        await left.value
        #expect(books.isLoading(december) && books.error(of: december) == nil)
        shelf.hold(0, false)
        await back.value
        #expect(!books.isLoading(december) && books.books(of: day("2026-12-23"))?.count == 1)
    }

    /// Each once, with its time in that month, and together they are the month.
    @Test func theBooksOfAMonthAddUpToIt() async {
        let shelf = SessionShelf([session("2026-12-23", "b1", seconds: 50, hour: 20), session("2026-12-23", "b2", seconds: 70, hour: 9), session("2026-12-01", "b1", seconds: 5),
                                  session("2026-12-01", "b3", seconds: 9), session("2026-11-30", "b1", seconds: 1000)])
        let books = DayBooks(source: MonthBooks(api: shelf))
        #expect(books.books(from: december.first, to: day("2026-12-31")) == nil)
        await books.load(december)
        let heard = books.books(from: december.first, to: day("2026-12-31"))
        #expect(heard?.map(\.id) == ["b2", "b1", "b3"] && heard?.map(\.seconds) == [70, 55, 9])
        // A week over the end of a month waits for both.
        #expect(books.books(from: day("2026-11-29"), to: day("2026-12-05")) == nil)
        await books.load(december.adding(-1))
        #expect(books.books(from: day("2026-11-29"), to: day("2026-12-05"))?.map(\.seconds) == [9, 1005])
    }

    @Test func aBooksDaysAreAskedForOnceAndAgainAfterAFailure() async {
        let shelf = SessionShelf(daily(3))
        shelf.fail(0)
        let books = DayBooks(source: MonthBooks(api: shelf))
        await books.load(book: "b1", heard: nil)
        #expect(books.days(ofBook: "b1") == nil && books.error(ofBook: "b1") == .offline)
        shelf.fail(0, false)
        await books.load(book: "b1", heard: nil)
        await books.load(book: "b1", heard: nil)
        #expect(books.days(ofBook: "b1")?.days.count == 3 && books.error(ofBook: "b1") == nil && shelf.askedOfItems.count == 2)
    }
}
