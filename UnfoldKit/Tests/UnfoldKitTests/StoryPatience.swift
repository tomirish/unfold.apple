import Foundation
@testable import UnfoldKit

/// Patience in a test, with no clock in it: an answer is given up when the fake server says that it is
/// slow, and never because the Mac running the test is.
struct StoryPatience: Patience {
    private struct Limit: Sendable {
        let runOut: @Sendable () -> Void
    }
    /// Who is waiting for the call this runs in, from the outside in.
    @TaskLocal private static var waiting: [Limit] = []

    /// For the server, in the middle of a call: whoever waits for it stops waiting now.
    static func runOut() {
        for limit in waiting { limit.runOut() }
    }

    func wait<T: Sendable>(for work: @escaping @Sendable () async throws -> T) async throws -> T {
        let (answers, answer) = AsyncThrowingStream<T, any Error>.makeStream()
        let limit = Limit { answer.finish(throwing: ABSError.offline) }
        let working = Self.$waiting.withValue(Self.waiting + [limit]) {
            Task {
                do {
                    answer.yield(try await work())
                } catch {
                    answer.finish(throwing: error)
                }
            }
        }
        defer { working.cancel() }
        for try await value in answers { return value }
        throw CancellationError()
    }
}
