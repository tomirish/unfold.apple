import Foundation
import Observation

/// The books of single days, and the days of single books. The times are known already; which books they were is fetched a
/// month at a time, and the days of a book by itself, when somebody looks.
@MainActor
@Observable
public final class DayBooks {
    private var months: [CalendarMonth: [CalendarDay: [DayBook]]] = [:]
    private var errors: [CalendarMonth: ABSError] = [:]
    /// The number of the asking that is under way.
    private var loading: [CalendarMonth: Int] = [:]
    private var asked = 0
    private var ofBooks: [String: BookDays] = [:]
    private var bookErrors: [String: ABSError] = [:]
    private let source: MonthBooks

    public init(source: MonthBooks) { self.source = source }

    /// The one heard longest first. Nil until the server has told, and empty when it knows of none.
    public func books(of day: CalendarDay) -> [DayBook]? { months[day.month].map { $0[day] ?? [] } }
    /// The books heard from one day to another, each once with its time in between, the one heard last first. Together
    /// they are the time of those days. Nil until the server has told all of it.
    public func books(from first: CalendarDay, to last: CalendarDay) -> [DayBook]? {
        guard Self.months(from: first, to: last).allSatisfy({ months[$0] != nil }) else { return nil }
        var found: [String: DayBook] = [:], order: [String] = []
        for day in Self.months(from: first, to: last).flatMap({ months[$0]?.keys.sorted() ?? [] }).reversed() where first <= day && day <= last {
            for book in months[day.month]?[day] ?? [] {
                if found[book.id] == nil { order.append(book.id) }
                let before = found[book.id]?.seconds ?? 0
                found[book.id, default: book].seconds = before + book.seconds
            }
        }
        return order.compactMap { found[$0] }
    }

    public static func months(from first: CalendarDay, to last: CalendarDay) -> [CalendarMonth] {
        first.month == last.month ? [first.month] : [first.month, last.month]
    }

    /// Nil until the server has told.
    public func days(ofBook id: String) -> BookDays? { ofBooks[id] }
    public func error(ofBook id: String) -> ABSError? { bookErrors[id] }

    /// `heard` is all its time, as far as it is known.
    public func load(book id: String, heard: Double?) async {
        guard ofBooks[id] == nil else { return }
        bookErrors[id] = nil
        do {
            ofBooks[id] = try await source.days(of: id, heard: heard)
        } catch is CancellationError {
            // Another book, or none.
        } catch {
            bookErrors[id] = error as? ABSError ?? .server(0)
        }
    }

    public func isLoading(_ month: CalendarMonth) -> Bool { loading[month] != nil }
    public func error(of month: CalendarMonth) -> ABSError? { errors[month] }

    /// A month that is there is not asked for again. One that was given up halfway or failed is.
    public func load(_ month: CalendarMonth) async {
        guard months[month] == nil else { return }
        asked += 1
        let number = asked
        loading[month] = number
        errors[month] = nil
        defer { if loading[month] == number { loading[month] = nil } }
        do {
            months[month] = try await source.books(of: month)
        } catch is CancellationError {
            // The page went on to another month: nothing to say.
        } catch where loading[month] == number {
            errors[month] = error as? ABSError ?? .server(0)
        } catch {
            // The one asked for since tells.
        }
    }
}
