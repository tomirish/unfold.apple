import AVFoundation
import Testing
@testable import Unfold
@testable import UnfoldKit

/// Voice Boost in AVFoundation's hands: the tap on a track, and the engine that puts it there.
@MainActor
@Suite(.serialized)
struct VoiceBoostTapTests {
    /// A quiet made-up tone in a file of its own.
    private func file(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Unfold tone \(UUID().uuidString).caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 44100)))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            for index in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][index] = 0.05 * sin(Float(index) * 0.06) }
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// The loudest sample from the second half on, as a player with this mix would hear it.
    private func peak(of asset: AVURLAsset, with mix: AVAudioMix?) async throws -> Float {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        output.audioMix = mix
        reader.add(output)
        #expect(reader.startReading())
        var all: [Float] = []
        while let next = output.copyNextSampleBuffer() {
            guard let block = next.dataBuffer else { continue }
            var samples = [Float](repeating: 0, count: block.dataLength / 4)
            _ = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: block.dataLength, destination: $0.baseAddress!) }
            all += samples
        }
        #expect(reader.status == .completed)
        return all.suffix(all.count / 2).map(abs).max() ?? 0
    }

    @Test func theTapMakesAQuietTrackLouder() async throws {
        let url = try file(seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let plain = try await peak(of: asset, with: nil)
        let boosted = try await peak(of: asset, with: try #require(VoiceBoostTap.mix(for: track)))
        #expect(abs(plain - 0.05) < 0.001, "\(plain)")
        #expect(boosted > plain * 2 && boosted < plain * 3.5, "\(boosted)")
    }

    private func wait(_ what: String, until isSo: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !isSo(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(isSo(), "\(what)")
    }

    /// The book neither stops nor moves, and with the switch off there is no tap.
    @Test func switchedWhilePlayingTheBookGoesOnWhereItWas() async throws {
        let urls = [try file(seconds: 8), try file(seconds: 5)]
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        let engine = AVQueueAudioEngine()
        var events: [AudioEngineEvent] = []
        engine.onEvent = { events.append($0) }
        engine.load(urls, at: TrackPosition(track: 0, offset: 0))
        engine.play()
        func offset() -> Double { engine.position?.offset ?? 0 }
        try await wait("the sound") { offset() > 0.3 }
        #expect(!engine.isBoosting)
        for isOn in [true, false, true] {
            let before = offset()
            engine.setVoiceBoost(isOn)
            try await wait("the switch") { engine.isBoosting == isOn }
            #expect(offset() >= before && offset() < before + 0.5 && engine.state == .playing)
            try await wait("going on") { offset() > before + 0.3 }
        }
        // A jump, the end of the track, and the next track, which has it from its start.
        engine.seek(to: TrackPosition(track: 0, offset: 7.5))
        try await wait("the next track") { engine.position?.track == 1 && offset() > 0.3 }
        #expect(engine.isBoosting && engine.state == .playing && events == [.trackEnded(0)])
        engine.pause()
        engine.setVoiceBoost(false)
        #expect(!engine.isBoosting)
    }
}
