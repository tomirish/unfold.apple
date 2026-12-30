import AVFoundation
import Foundation
import Synchronization
import UIKit
import UnfoldKit

// Only in the rough run's app. Names declared here win over the same names from UnfoldKit and
// AVFoundation, so Unfold's own code reaches the stand-in server on this Mac with nothing in it
// changed: the calls, the streams, the player and the Keychain are the real ones.

enum Local {
    static let port = Int(ProcessInfo.processInfo.environment["ROUGH_PORT"] ?? "") ?? 8770

    /// Every address there is, so a mistyped one never leaves this Mac.
    static func address(_ url: URL) -> URL {
        guard !url.isFileURL, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = "http"
        parts.host = "127.0.0.1"
        parts.port = port
        return parts.url!
    }

    static func tell(_ query: String) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/__ctl?\(query)") else { return }
        URLSession.shared.dataTask(with: url).resume()
    }

    /// Two downloaded books, one in 300 files, before Unfold looks for any. They are the server's
    /// books 45 and 46.
    static func addDownloads() {
        guard let store = try? DownloadStore.standard() else { return }
        for (id, count, seconds) in [("book-45", 300, 30.0), ("book-46", 3, 1800.0)] where store.book(id) == nil {
            let folder = store.folder(for: id)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let audio = silence(seconds: seconds)
            var files: [[String: Any]] = [], chapters: [[String: Any]] = []
            for i in 0..<count {
                let name = "track-\(i + 1).mp3"
                try? audio.write(to: folder.appending(path: name))
                files.append(["name": name, "track": ["index": i + 1, "duration": seconds, "mimeType": "audio/mpeg"]])
                chapters.append(["id": i, "start": Double(i) * seconds, "end": Double(i + 1) * seconds, "title": "Part \(i + 1)"])
            }
            let manifest: [String: Any] = ["id": id, "title": "Made-up Book \(id.dropFirst(5))", "author": "Author 1",
                                           "duration": Double(count) * seconds, "files": files, "chapters": chapters, "downloadedAt": 0]
            try? JSONSerialization.data(withJSONObject: manifest).write(to: folder.appending(path: "manifest.json"))
        }
    }

    /// Frames of silent MP3 at 32 kbit/s, the first saying how many there are.
    private static func silence(seconds: Double) -> Data {
        let frame = Data([0xFF, 0xFB, 0x10, 0xC4]) + Data(count: 100)
        let count = Int(seconds * 44100 / 1152)
        func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        var first = frame
        first.replaceSubrange(21..<37, with: Data("Info".utf8) + number(3) + number(count) + number((count + 1) * frame.count))
        return (0..<count).reduce(into: first) { all, _ in all += frame }
    }
}

struct URLSessionTransport: HTTPTransport {
    private let real = UnfoldKit.URLSessionTransport()

    init() {
        Local.addDownloads()
        Watchdog.start()
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        var local = request
        local.url = request.url.map(Local.address)
        return try await real.send(local)
    }

    func download(_ request: URLRequest, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Int {
        var local = request
        local.url = request.url.map(Local.address)
        return try await real.download(local, to: place, progress: progress)
    }
}

final class AVURLAsset: AVFoundation.AVURLAsset, @unchecked Sendable {
    override init(url: URL, options: [String: Any]? = nil) {
        super.init(url: Local.address(url), options: options)
    }
}

/// Asks the main thread for an answer all the time, from a thread of its own, and tells the
/// stand-in when one took long: how long, how much the main thread worked meanwhile, and how late
/// this thread itself ran, which says that the Mac was busy and not Unfold. When it began and when Unfold
/// left the screen are told by the same clock, so that rough_sim.py can compare them. In the background it asks
/// once a second: every question wakes the app, and there the wake-ups are what is measured.
enum Watchdog {
    nonisolated(unsafe) private static var main: thread_t = 0
    private static let answered = DispatchSemaphore(value: 0)
    private static let isInBackground = Atomic(false)

    static func start() {
        guard main == 0 else { return }
        main = pthread_mach_thread_np(pthread_self())
        precondition(Thread.isMainThread)
        for (name, step) in [(UIApplication.willResignActiveNotification, "leaving"), (UIApplication.didEnterBackgroundNotification, "left"),
                             (UIApplication.willEnterForegroundNotification, "back"), (UIApplication.didBecomeActiveNotification, "active")] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                if step == "left" { isInBackground.store(true, ordering: .relaxed) }
                if step == "back" { isInBackground.store(false, ordering: .relaxed) }
                Local.tell("screen=\(step)&at=\(uptime())")
            }
        }
        let thread = Thread { watch() }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private static func watch() {
        while true {
            let began = uptime(), worked = processorTime()
            var late = 0.0, hasTold = false
            DispatchQueue.main.async { answered.signal() }
            while true {
                let asked = uptime()
                let isAnswered = answered.wait(timeout: .now() + 0.05) == .success
                if isAnswered { break }
                late = max(late, uptime() - asked - 0.05)
                if !hasTold, uptime() - began > 0.4 {
                    hasTold = true
                    Local.tell("stuck=1")
                }
            }
            let took = uptime() - began
            if took > 0.25 {
                Local.tell("hang=\(Int(took * 1000))&worked=\(Int((processorTime() - worked) * 1000))&late=\(Int(late * 1000))&began=\(began)")
            }
            Thread.sleep(forTimeInterval: isInBackground.load(ordering: .relaxed) ? 1 : 0.05)
        }
    }

    private static func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

    /// The main thread's own, in seconds.
    private static func processorTime() -> Double {
        var info = thread_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(main, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }
}
