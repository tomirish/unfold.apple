import Foundation

/// A world where time passes only when nothing is left to do, so hours take seconds and the same
/// seed gives the same run however busy the Mac is.
///
/// Three things make it so. `Task.sleep` below stands in for Swift's own in everything compiled into
/// this module, UnfoldKit included. Work for the shared thread pool comes here through the Swift
/// runtime's `swift_task_enqueueGlobal_hook`. Work for the main actor sits in the main queue, which
/// `run` empties by hand. So everything runs on one thread, in one order.
final class VirtualTime: @unchecked Sendable {
    static let shared = VirtualTime()

    private struct Sleeper {
        let until: Double
        let order: Int
        let wake: CheckedContinuation<Void, any Error>
    }

    /// Everything here is touched on the main thread only.
    private(set) var seconds = 0.0
    private var jobs: [UnownedJob] = []
    private var nextJob = 0
    private var sleepers: [Int: Sleeper] = [:]
    private var queue: [(until: Double, order: Int)] = []
    private var orders = 0
    /// Rounds of work done since the start: how busy the code is, whatever the Mac's speed.
    private(set) var rounds = 0
    private var roundsNow = 0
    /// The longest the main actor was kept, in seconds of processor time.
    private(set) var longestMain = 0.0
    /// Told when a round kept the main actor longer than any before.
    var onLongest: ((Double) -> Void)?

    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    var date: Date { Self.start.addingTimeInterval(seconds) }

    /// Sends the thread pool's work here. Once per process, before the first task.
    func takeOver() {
        typealias Original = @convention(thin) (UnownedJob) -> Void
        typealias Hook = @convention(thin) (UnownedJob, Original) -> Void
        guard let address = dlsym(dlopen(nil, RTLD_LAZY), "swift_task_enqueueGlobal_hook") else {
            fatalError("This Swift runtime has no swift_task_enqueueGlobal_hook")
        }
        address.assumingMemoryBound(to: Hook?.self).pointee = { job, _ in VirtualTime.shared.add(job) }
    }

    private func add(_ job: UnownedJob) {
        precondition(Thread.isMainThread, "work arrived from another thread, so the order is not repeatable")
        jobs.append(job)
    }

    // MARK: Sleeping

    func sleep(_ duration: Double) async throws {
        try Task.checkCancellation()
        orders += 1
        let order = orders, until = seconds + max(0, duration)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                sleepers[order] = Sleeper(until: until, order: order, wake: wake)
                push((until, order))
            }
        } onCancel: {
            self.sleepers.removeValue(forKey: order)?.wake.resume(throwing: CancellationError())
        }
    }

    /// Those asleep now: what is waiting for time to pass.
    var asleep: Int { sleepers.count }

    // MARK: Running

    enum Outcome: Equatable {
        case done, stuck
        /// Work went on and on with no time passing: the phone would run hot and answer nothing.
        case spinning
    }

    /// Runs until `isDone`. Stuck: nothing left to do and nobody asleep, with it not done.
    func run(until isDone: () -> Bool) -> Outcome {
        while !isDone() {
            if work() {
                roundsNow += 1
                if roundsNow > 200_000 { return .spinning }
                continue
            }
            roundsNow = 0
            guard let next = pop() else { return .stuck }
            guard let sleeper = sleepers.removeValue(forKey: next.order) else { continue }
            seconds = max(seconds, next.until)
            sleeper.wake.resume()
        }
        return .done
    }

    /// The main queue emptied, then one job of the pool. False when there was neither.
    private func work() -> Bool {
        let began = Self.processorTime()
        let hadMain = CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource
        if hadMain {
            rounds += 1
            let took = Self.processorTime() - began
            if took > longestMain {
                longestMain = took
                onLongest?(took)
            }
        }
        guard nextJob < jobs.count else {
            jobs.removeAll(keepingCapacity: true)
            nextJob = 0
            return hadMain
        }
        let job = jobs[nextJob]
        nextJob += 1
        rounds += 1
        job.runSynchronously(on: MainActor.sharedUnownedExecutor)
        return true
    }

    func forgetLongest() { longestMain = 0 }

    static func processorTime() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    // MARK: The sleepers in the order they wake: a heap

    private func isBefore(_ a: Int, _ b: Int) -> Bool {
        (queue[a].until, queue[a].order) < (queue[b].until, queue[b].order)
    }

    private func push(_ entry: (until: Double, order: Int)) {
        queue.append(entry)
        var i = queue.count - 1
        while i > 0, isBefore(i, (i - 1) / 2) {
            queue.swapAt(i, (i - 1) / 2)
            i = (i - 1) / 2
        }
    }

    private func pop() -> (until: Double, order: Int)? {
        guard let first = queue.first else { return nil }
        let last = queue.removeLast()
        guard !queue.isEmpty else { return first }
        queue[0] = last
        var i = 0
        while true {
            var least = i
            for child in [2 * i + 1, 2 * i + 2] where child < queue.count && isBefore(child, least) { least = child }
            if least == i { return first }
            queue.swapAt(i, least)
            i = least
        }
    }
}

extension Task where Success == Never, Failure == Never {
    /// Preferred over Swift's own by everything in this module.
    public static func sleep(for duration: Duration) async throws {
        let (seconds, atto) = duration.components
        try await VirtualTime.shared.sleep(Double(seconds) + Double(atto) / 1e18)
    }
}
