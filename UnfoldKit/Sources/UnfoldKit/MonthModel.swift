import Foundation
import Observation

/// One month as a calendar. Its times are known already; the covers are fetched as it is opened.
@MainActor
@Observable
public final class MonthModel {
    public private(set) var month: MonthTotal
    public private(set) var covers: [CalendarDay: DayCover] = [:]
    public private(set) var error: ABSError?
    public private(set) var isLoading = false
    public let today: CalendarDay

    private let summary: ListeningSummary
    private let source: MonthCovers

    public init(month: CalendarMonth, summary: ListeningSummary, source: MonthCovers) {
        self.month = summary.total(of: month)
        self.today = summary.today
        self.summary = summary
        self.source = source
    }

    /// From the first month with listening to this one.
    public func canStep(by months: Int) -> Bool {
        let target = month.month.adding(months)
        return target <= today.month && target >= (summary.since ?? today).month
    }

    public func step(by months: Int) {
        guard canStep(by: months) else { return }
        month = summary.total(of: month.month.adding(months))
        covers = [:]
        error = nil
    }

    public func load() async {
        let asked = month.month
        isLoading = true
        do {
            let found = try await source.covers(of: asked)
            guard asked == month.month else { return }
            covers = found
            error = nil
        } catch is CancellationError {
            // The screen went away, or on to another month: nothing to say.
            guard asked == month.month else { return }
        } catch {
            guard asked == month.month else { return }
            self.error = error as? ABSError ?? .server(0)
        }
        isLoading = false
    }
}
