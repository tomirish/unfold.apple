import AVFoundation
import MediaToolbox
import UnfoldKit

/// Puts Voice Boost into the sound of one track. The player's speed, volume and mute come after it.
///
/// The callbacks run on the player's own threads, so nothing here belongs to the main actor.
enum VoiceBoostTap {
    /// Nil once the player has no sound to give, or for samples Voice Boost does not know.
    private struct Storage: ~Copyable {
        var boost: VoiceBoost?
    }

    /// The track has to be named: a tap on the mix of all tracks comes after the volume, and would work
    /// against the sleep timer's fade.
    static func mix(for track: AVAssetTrack) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: nil,
            init: { _, _, storage in
                let mine = UnsafeMutablePointer<Storage>.allocate(capacity: 1)
                mine.initialize(to: Storage())
                storage.pointee = UnsafeMutableRawPointer(mine)
            },
            finalize: { tap in
                let mine = VoiceBoostTap.storage(of: tap)
                mine.deinitialize(count: 1)
                mine.deallocate()
            },
            prepare: { tap, _, format in VoiceBoostTap.storage(of: tap).pointee.boost = VoiceBoost(format: format.pointee) },
            unprepare: { tap in VoiceBoostTap.storage(of: tap).pointee.boost = nil },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                VoiceBoostTap.storage(of: tap).pointee.boost?.process(buffers, frames: framesOut.pointee)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr
        else { return nil }
        let input = AVMutableAudioMixInputParameters(track: track)
        input.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return mix
    }

    private static func storage(of tap: MTAudioProcessingTap) -> UnsafeMutablePointer<Storage> {
        MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: Storage.self)
    }
}
