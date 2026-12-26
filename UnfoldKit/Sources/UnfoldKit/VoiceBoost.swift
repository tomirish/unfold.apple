import CoreAudio
import Foundation

/// Voice Boost's sound: rumble cut, a little more presence, quiet speech lifted and loud speech held, and
/// no sample over the ceiling. It works in place and delays nothing, so it can come and go in mid-word.
///
/// `process` runs on the audio thread: all memory is taken in `init`, and there it neither allocates,
/// locks, nor touches an object.
public struct VoiceBoost: ~Copyable {
    /// Quiet speech gets this much. Above the knee each 2 dB more come out as 1, so loud speech stays about as it is.
    private static let lift: Float = 10, knee: Float = -28, slope: Float = 0.5
    /// Below speech there is only the room: the lift fades away between these, so pauses are not lifted.
    private static let room: Float = -58, speech: Float = -44
    private static let ceiling: Float = 0.89  // -1 dB
    /// The gain is worked out anew after this many frames, and glides there.
    private static let stride = 16

    private let channels: Int
    private let rumble: Biquad, presence: Biquad
    /// Four numbers a channel: what the two filters remember.
    private let memory: UnsafeMutablePointer<Float>
    private let starts: UnsafeMutablePointer<UnsafeMutablePointer<Float>>

    private let rise: Float, fall: Float, glide: Float, recover: Float
    private var energy: Float = 0
    private var target: Float = 1
    private var gain: Float = 1
    private var limit: Float = 1
    private var untilNext = 0

    /// Nil for samples it does not know: anything but 32-bit floats. The sound then stays as it is.
    public init?(format: AudioStreamBasicDescription) {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0, format.mBitsPerChannel == 32,
              format.mChannelsPerFrame > 0, format.mSampleRate >= 8000 else { return nil }
        let rate = format.mSampleRate
        channels = Int(format.mChannelsPerFrame)
        rumble = .highPass(at: 75, rate: rate)
        presence = .peak(at: 3000, decibels: 2.5, width: 0.8, rate: rate)
        memory = .allocate(capacity: channels * 4)
        memory.initialize(repeating: 0, count: channels * 4)
        starts = .allocate(capacity: channels)
        func share(_ seconds: Double) -> Float { Float(1 - exp(-1 / (seconds * rate))) }
        rise = share(0.005)
        fall = share(0.2)
        glide = share(0.004)
        recover = share(0.08)
    }

    deinit {
        memory.deallocate()
        starts.deallocate()
    }

    /// `list` holds one buffer a channel, or one with the channels side by side.
    public mutating func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        var found = 0, step = 1
        // Not as an UnsafeMutableAudioBufferListPointer: going through that asks the runtime for types, which can lock.
        let buffers = withUnsafeMutablePointer(to: &list.pointee.mBuffers) { $0 }
        for index in 0..<Int(list.pointee.mNumberBuffers) {
            let buffer = buffers[index]
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            step = Int(buffer.mNumberChannels)
            guard found + step <= channels, Int(buffer.mDataByteSize) >= frames * step * 4 else { return }
            for channel in 0..<step { (starts + found + channel).initialize(to: data + channel) }
            found += step
        }
        for frame in 0..<frames {
            let at = frame * step
            var loudest: Float = 0
            for channel in 0..<found {
                let kept = memory + channel * 4
                let sample = starts[channel][at]
                let heard = presence.next(rumble.next(sample.isFinite ? sample : 0, kept), kept + 2)
                starts[channel][at] = heard
                loudest = max(loudest, abs(heard))
            }
            let power = loudest * loudest
            energy += (power - energy) * (power > energy ? rise : fall)
            if untilNext == 0 {
                untilNext = Self.stride
                target = Self.gain(for: energy)
            }
            untilNext -= 1
            gain += (target - gain) * glide
            limit += (1 - limit) * recover
            let peak = loudest * gain
            if peak * limit > Self.ceiling { limit = Self.ceiling / peak }
            for channel in 0..<found { starts[channel][at] *= gain * limit }
        }
        // What dies away in the filters never gets to numbers so small that they are slow to work with.
        for index in 0..<(channels * 4) where abs(memory[index]) < 1e-15 { memory[index] = 0 }
        if energy < 1e-15 { energy = 0 }
    }

    private static func gain(for energy: Float) -> Float {
        let level = 10 * log10(max(energy, 1e-10))
        let decibels = lift - max(0, level - knee) * slope
        return pow(10, decibels * min(1, max(0, (level - room) / (speech - room))) / 20)
    }
}

/// A filter of the second order, as in the Audio EQ Cookbook.
private struct Biquad {
    let b0: Float, b1: Float, b2: Float, a1: Float, a2: Float

    private init(_ b0: Double, _ b1: Double, _ b2: Double, over a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = Float(b0 / a0)
        self.b1 = Float(b1 / a0)
        self.b2 = Float(b2 / a0)
        self.a1 = Float(a1 / a0)
        self.a2 = Float(a2 / a0)
    }

    static func highPass(at frequency: Double, rate: Double) -> Biquad {
        let turn = 2 * Double.pi * frequency / rate, alpha = sin(turn) / 2.0.squareRoot(), c = cos(turn)
        return Biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, over: 1 + alpha, -2 * c, 1 - alpha)
    }

    static func peak(at frequency: Double, decibels: Double, width: Double, rate: Double) -> Biquad {
        let turn = 2 * Double.pi * frequency / rate, alpha = sin(turn) / (2 * width), c = cos(turn)
        let a = pow(10, decibels / 40)
        return Biquad(1 + alpha * a, -2 * c, 1 - alpha * a, over: 1 + alpha / a, -2 * c, 1 - alpha / a)
    }

    @inline(__always)
    func next(_ sample: Float, _ kept: UnsafeMutablePointer<Float>) -> Float {
        let out = b0 * sample + kept[0]
        kept[0] = b1 * sample - a1 * out + kept[1]
        kept[1] = b2 * sample - a2 * out
        return out
    }
}
