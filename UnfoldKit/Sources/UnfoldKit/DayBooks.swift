import Foundation
import Observation

/// The books of single days. The times are known already; which books they were is fetched a month at a time,
/// when somebody looks.
@MainActor
@Observable
public final class DayBooks {
    private var months: [CalendarMonth: [CalendarDay: [DayBook]]] = [:]
    private var errors: [CalendarMonth: ABSError] = [:]
    /// The number of the asking that is under way.
    private var loading: [CalendarMonth: Int] = [:]
    private var asked = 0
    private let source: MonthBooks

    public init(source: MonthBooks) { self.source = source }

    /// The one heard longest first. Nil until the server has told, and empty when it knows of none.
    public func books(of day: CalendarDay) -> [DayBook]? { months[day.month].map { $0[day] ?? [] } }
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
