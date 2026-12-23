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

    init(_ sessions: [ListenedSession], saysHowMany: Bool = true) {
        self.sessions = sessions
        self.saysHowMany = saysHowMany
    }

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

struct MonthCoversTests {
    @Test func theCoverIsTheOneHeardLongest() async throws {
        let shelf = SessionShelf([session("2026-12-23", "b2", seconds: 50, hour: 20), session("2026-12-23", "b1", seconds: 60, hour: 18),
                                  session("2026-12-23", "b2", seconds: 20, hour: 9), session("2026-12-22", "b1", seconds: 5)])
        let covers = try await MonthCovers(api: shelf, size: 10).covers(of: december)
        #expect(covers[day("2026-12-23")] == DayCover(id: "b2", title: "Book b2", isPodcast: false))
        #expect(covers[day("2026-12-22")]?.id == "b1")
        #expect(covers.count == 2)
    }

    @Test func pagingStopsWhenTheMonthIsComplete() async throws {
        let shelf = SessionShelf(daily(300))
        let covers = try await MonthCovers(api: shelf, size: 10).covers(of: december)
        #expect(covers.count == 23)
        #expect(shelf.asked == [0, 1, 2])
    }

    /// Far back, it looks for the month instead of reading everything since.
    @Test func anOldMonthIsFoundWithoutReadingAllSince() async throws {
        let shelf = SessionShelf(daily(700))
        let covers = try await MonthCovers(api: shelf, size: 10).covers(of: CalendarMonth(year: 2025, month: 3))
        #expect(covers.count == 31)
        #expect(Set(shelf.asked).count <= 17, "\(shelf.asked)")
        #expect(Set(shelf.asked).count == shelf.asked.count)
    }

    @Test func steppingBackAsksOnlyForWhatIsNew() async throws {
        let shelf = SessionShelf(daily(300))
        let source = MonthCovers(api: shelf, size: 10)
        _ = try await source.covers(of: december)
        let november = try await source.covers(of: december.adding(-1))
        #expect(november.count == 30)
        #expect(Set(shelf.asked).count == shelf.asked.count)
        let before = shelf.asked.count
        _ = try await source.covers(of: december)
        #expect(shelf.asked.count == before)
    }

    /// The month's edges by the server's clock can be most of a day from UTC's.
    @Test func sessionsAtTheEdgesOfTheMonthAreFound() async throws {
        // In Tokyo 1 December begins at 15:00 UTC on 30 November.
        let tokyo = [session("2026-12-01", "b8", seconds: 10, hour: 23.5, updated: "2026-11-30"),
                     session("2026-12-01", "b9", hour: 16, updated: "2026-11-30")]
        let shelf = SessionShelf(tokyo + daily(40, last: "2026-11-30"))
        #expect(try await MonthCovers(api: shelf, size: 1).covers(of: december)[day("2026-12-01")]?.id == "b9")
    }

    /// A session keeps the day it began on, though it was last heard days later.
    @Test func aSessionLeftOpenIsStillItsFirstDays() async throws {
        let left = session("2026-11-30", "b9", updated: "2026-12-03")
        let shelf = SessionShelf(daily(20) + [left] + daily(3, last: "2026-12-03") + daily(60, last: "2026-11-29"))
        let covers = try await MonthCovers(api: shelf, size: 4).covers(of: december.adding(-1))
        #expect(covers[day("2026-11-30")]?.id == "b9")
    }

    /// Listening while the calendar is open pushes every session one place down.
    @Test func aNewSessionMeanwhileIsNotCountedTwice() async throws {
        // The last of the first page, 60 seconds of b2, would beat b3's 100 if it counted again.
        var sessions = (0..<30).map { session("2026-12-23", "b\(100 + $0)", seconds: 1, hour: 20 - Double($0) / 100) }
        sessions[9] = session("2026-12-23", "b2", seconds: 60, hour: 19.91)
        sessions.append(session("2026-12-23", "b3", seconds: 100, hour: 1))
        let shelf = SessionShelf(sessions)
        let source = MonthCovers(api: shelf, size: 10)
        shelf.fail(1)
        await #expect(throws: ABSError.offline) { try await source.covers(of: december) }
        shelf.fail(1, false)
        shelf.add(session("2026-12-23", "b4", seconds: 1, hour: 21))
        #expect(try await source.covers(of: december)[day("2026-12-23")]?.id == "b3")
    }

    @Test func aServerThatRepeatsAPageOrSaysNoCountStillEnds() async throws {
        let repeating = SessionShelf(daily(5), saysHowMany: false)
        #expect(try await MonthCovers(api: repeating, size: 10).covers(of: december).count == 5)
        #expect(repeating.asked == [0, 1])
        #expect(try await MonthCovers(api: SessionShelf([]), size: 10).covers(of: december).isEmpty)
    }

    @Test func listeningWithoutABookHasNoCover() async throws {
        #expect(try await MonthCovers(api: SessionShelf([session("2026-12-23", nil)]), size: 10).covers(of: december).isEmpty)
    }

    @Test func leavingStopsTheAsking() async throws {
        let shelf = SessionShelf(daily(300))
        shelf.hold(1)
        let source = MonthCovers(api: shelf, size: 10)
        let task = Task { try await source.covers(of: december) }
        while shelf.asked.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(shelf.asked == [0, 1])
    }

    @Test func readsThePagesTheServerSends() async throws {
        let net = FakeTransport { _ in
            HTTPResponse(status: 200, body: Data(#"""
            {"total":4,"numPages":2,"page":1,"itemsPerPage":50,"sessions":[
              {"id":"s1","libraryItemId":"b1","mediaType":"book","displayTitle":"One","date":"2026-12-21","timeListening":60,"updatedAt":1797824661882},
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
        #expect(page.sessions[1].title == "The Tide Table")
        #expect(page.sessions[1].isPodcast)
        #expect(page.sessions[2].seconds == 0)
    }
}

@MainActor
struct MonthModelTests {
    private func summary(_ days: [String: Double]) throws -> ListeningSummary {
        let body = try JSONSerialization.data(withJSONObject: ["days": days, "totalTime": 1] as [String: Any])
        return ListeningSummary(stats: try JSONDecoder().decode(ListeningStats.self, from: body), finished: nil, now: day("2026-12-23").date,
                                timeZone: .gmt, firstWeekday: 1)
    }

    @Test func stepsBetweenTheFirstMonthAndThisOne() throws {
        let model = MonthModel(month: december, summary: try summary(["2026-12-23": 60, "2025-11-03": 60]), source: MonthCovers(api: SessionShelf([])))
        #expect(!model.canStep(by: 1))
        model.step(by: 1)
        #expect(model.month.month == december)
        for _ in 0..<13 { model.step(by: -1) }
        #expect(model.month.month == CalendarMonth(year: 2025, month: 11))
        #expect(!model.canStep(by: -1))
        #expect(model.month.seconds == 60)
    }

    @Test func aFailureKeepsTheTimesAndCanBeTriedAgain() async throws {
        let shelf = SessionShelf(daily(3))
        shelf.fail(0)
        let model = MonthModel(month: december, summary: try summary(["2026-12-23": 60]), source: MonthCovers(api: shelf))
        await model.load()
        #expect(model.error == .offline)
        #expect(model.month.seconds == 60)
        shelf.fail(0, false)
        await model.load()
        #expect(model.error == nil)
        #expect(model.covers.count == 3)
        #expect(!model.isLoading)
    }

    /// An answer for the month left behind never lands on the one now shown.
    @Test func steppingAwayDropsTheOldMonthsAnswer() async throws {
        let shelf = SessionShelf(daily(60))
        let model = MonthModel(month: december, summary: try summary(["2026-12-23": 60, "2026-11-01": 60]), source: MonthCovers(api: shelf, size: 100))
        shelf.hold(0)
        let load = Task { await model.load() }
        while shelf.asked.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        model.step(by: -1)
        shelf.hold(0, false)
        await load.value
        #expect(model.covers.isEmpty)
    }
}
