import CoreAudio
import Foundation
import Testing
@testable import UnfoldKit

/// Voice Boost's sound, on made-up samples.
struct VoiceBoostTests {
    private func format(rate: Double = 44100, channels: Int = 1, sideBySide: Bool = false, bits: UInt32 = 32,
                        flags: AudioFormatFlags = kAudioFormatFlagIsFloat) -> AudioStreamBasicDescription {
        let bytes = bits / 8 * UInt32(sideBySide ? channels : 1)
        return AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags | (sideBySide ? 0 : kAudioFormatFlagIsNonInterleaved),
            mBytesPerPacket: bytes, mFramesPerPacket: 1, mBytesPerFrame: bytes, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: bits, mReserved: 0)
    }

    /// Something like speech: a voice's tone with its overtones, four syllables a second.
    private func speech(peak: Float, seconds: Double = 3, rate: Double = 44100) -> [Float] {
        let shape = (0..<Int(seconds * rate)).map { index -> Float in
            let time = Double(index) / rate
            let tone = (1...12).reduce(0) { $0 + sin(2 * .pi * 130 * Double($1) * time) / Double($1) }
            return Float(tone * pow(sin(.pi * 4 * time), 2))
        }
        let most = shape.map(abs).max() ?? 1
        return shape.map { $0 / most * peak }
    }

    /// Through Voice Boost in pieces, as the player asks for them. One array a buffer.
    private func boosted(_ buffers: [[Float]], _ format: AudioStreamBasicDescription, piece: Int = 1024) throws -> [[Float]] {
        guard var boost = VoiceBoost(format: format) else { throw CocoaError(.featureUnsupported) }
        var buffers = buffers
        let wide = Int(format.mChannelsPerFrame) / buffers.count
        let list = AudioBufferList.allocate(maximumBuffers: buffers.count)
        defer { free(list.unsafeMutablePointer) }
        for start in stride(from: 0, to: buffers[0].count / wide, by: piece) {
            let frames = min(piece, buffers[0].count / wide - start)
            let room = buffers.map { buffer in
                let room = UnsafeMutableBufferPointer<Float>.allocate(capacity: frames * wide)
                _ = room.initialize(from: buffer[(start * wide)..<((start + frames) * wide)])
                return room
            }
            for (index, samples) in room.enumerated() {
                list[index] = AudioBuffer(mNumberChannels: UInt32(wide), mDataByteSize: UInt32(samples.count * 4), mData: samples.baseAddress)
            }
            boost.process(list.unsafeMutablePointer, frames: frames)
            for (index, samples) in room.enumerated() {
                buffers[index].replaceSubrange((start * wide)..<((start + frames) * wide), with: samples)
                samples.deallocate()
            }
        }
        return buffers
    }

    private func decibels(_ samples: [Float]) -> Double {
        10 * log10(samples.reduce(0) { $0 + Double($1 * $1) } / Double(samples.count))
    }

    @Test(arguments: [22050.0, 44100, 48000]) func quietSpeechIsMuchLouderAndLoudSpeechHardly(rate: Double) throws {
        func gain(_ peak: Float) throws -> Double {
            let before = speech(peak: peak, rate: rate)
            return decibels(try boosted([before], format(rate: rate))[0]) - decibels(before)
        }
        let quiet = try gain(0.1), loud = try gain(0.6)
        #expect(quiet > 6 && quiet < 10, "\(quiet)")
        #expect(loud > -2 && loud < 2, "\(loud)")
    }

    /// Speech that begins at full scale out of a pause, and samples beyond it, which a decoder can give.
    @Test func noSampleIsOverTheCeiling() throws {
        let hard = [Float](repeating: 0, count: 44100) + speech(peak: 1) + speech(peak: 1.6) + speech(peak: 0.05) + speech(peak: 1)
        let most = try boosted([hard], format())[0].map(abs).max() ?? 0
        #expect(most > 0.5 && most <= 0.8901, "\(most)")
    }

    @Test func silenceStaysSilenceAndARoomIsNotLifted() throws {
        #expect(try boosted([[Float](repeating: 0, count: 44100)], format())[0].allSatisfy { $0 == 0 })
        let room = speech(peak: 0.001)
        #expect(decibels(try boosted([room], format())[0]) - decibels(room) < 1)
    }

    @Test func bothChannelsGetTheSameGainHoweverTheyLie() throws {
        let left = speech(peak: 0.2), right = left.map { $0 / 2 }
        let apart = try boosted([left, right], format(channels: 2))
        #expect(zip(apart[0], apart[1]).allSatisfy { abs($0 / 2 - $1) < 1e-4 })
        let together = try boosted([zip(left, right).flatMap { [$0, $1] }], format(channels: 2, sideBySide: true))[0]
        #expect(stride(from: 0, to: together.count, by: 2).allSatisfy { together[$0] == apart[0][$0 / 2] && together[$0 + 1] == apart[1][$0 / 2] })
    }

    @Test func theSizeOfThePiecesChangesNothing() throws {
        let sound = speech(peak: 0.2, seconds: 1)
        #expect(try boosted([sound], format(), piece: 4096) == boosted([sound], format(), piece: 37))
    }

    @Test func oneBadSampleDoesNotSilenceTheRest() throws {
        var sound = speech(peak: 0.1)
        sound[500] = .nan
        sound[900] = .infinity
        let after = try boosted([sound], format())[0]
        #expect(after.allSatisfy(\.isFinite) && decibels(Array(after.suffix(44100))) > decibels(Array(sound.suffix(44100))) + 6)
    }

    @Test func samplesItDoesNotKnowAreLeftAlone() {
        for unknown in [format(bits: 16, flags: kAudioFormatFlagIsSignedInteger), format(bits: 64)] {
            if case .some = VoiceBoost(format: unknown) { Issue.record("\(unknown)") }
        }
    }
}
