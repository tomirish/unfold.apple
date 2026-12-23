import AVFoundation
import Testing
@testable import Unfold
@testable import UnfoldKit

/// Some books come as hundreds of files.
@MainActor
@Suite(.serialized)
struct ManyFilesTests {
    /// Seconds of silence in files AVFoundation can play.
    private func files(_ count: Int, seconds: Double) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 8000)))
        buffer.frameLength = buffer.frameCapacity
        return try (1...count).map {
            let url = folder.appending(path: "track-\($0).wav")
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
            return url
        }
    }

    /// Processor time, so a busy Mac doesn't count.
    private func processorTime(_ work: () -> Void) -> Double {
        let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        work()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e9
    }

    /// It was a second or more on the main thread, with the whole app frozen.
    @Test func aBookOf300FilesOpensAndJumpsAtOnce() throws {
        let files = try files(300, seconds: 1)
        let engine = AVQueueAudioEngine()
        #expect(processorTime { engine.load(files, at: TrackPosition(track: 0, offset: 0)) } < 0.15)
        #expect(processorTime { engine.seek(to: TrackPosition(track: 150, offset: 0)) } < 0.15)
        engine.pause()
    }

    /// Only the next few files are queued, and the rest follow as they are heard.
    @Test func everyFileIsHeardInOrder() async throws {
        let files = try files(12, seconds: 0.4)
        let engine = AVQueueAudioEngine()
        var ended: [Int] = []
        engine.onEvent = { if case .trackEnded(let index) = $0 { ended.append(index) } }
        engine.load(files, at: TrackPosition(track: 0, offset: 0))
        engine.play()
        for _ in 0..<600 where ended.count < files.count { try await Task.sleep(for: .milliseconds(50)) }
        #expect(ended == Array(0..<12))
        engine.pause()
    }
}
