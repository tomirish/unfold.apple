import AVFoundation
import UnfoldKit

/// Plays a book's tracks back to back with AVQueuePlayer, one item per track.
@MainActor
final class AVQueueAudioEngine: AudioEngine {
    var onEvent: ((AudioEngineEvent) -> Void)?

    private let player = AVQueuePlayer()
    private var urls: [URL] = []
    private var items: [AVPlayerItem] = []
    private var firstTrack = 0
    private var observers: [NSObjectProtocol] = []
    private var rate: Float = 1

    init() {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
        #endif
    }

    func load(_ tracks: [URL], at position: TrackPosition) {
        urls = tracks
        enqueue(from: position)
    }

    func play() {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        player.defaultRate = rate
        player.play()
    }

    func setRate(_ value: Double) {
        rate = Float(value)
        player.defaultRate = rate
        if player.rate > 0 { player.rate = rate }
    }

    func pause() {
        player.pause()
    }

    var position: TrackPosition {
        guard let current = player.currentItem, let i = items.firstIndex(of: current) else {
            return TrackPosition(track: max(0, urls.count - 1), offset: 0)
        }
        let seconds = current.currentTime().seconds
        return TrackPosition(track: firstTrack + i, offset: seconds.isFinite ? seconds : 0)
    }

    func seek(to target: TrackPosition) {
        let time = CMTime(seconds: target.offset, preferredTimescale: 600)
        if target.track == position.track, let current = player.currentItem {
            current.seek(to: time, completionHandler: nil)
            return
        }
        let wasPlaying = player.rate > 0
        enqueue(from: target)
        if wasPlaying { player.play() }
    }

    private func enqueue(from start: TrackPosition) {
        player.removeAllItems()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        firstTrack = min(max(0, start.track), max(0, urls.count - 1))
        items = urls.dropFirst(firstTrack).map {
            let item = AVPlayerItem(url: $0)
            item.audioTimePitchAlgorithm = .timeDomain
            return item
        }
        for (offset, item) in items.enumerated() {
            let index = firstTrack + offset
            player.insert(item, after: nil)
            observers.append(NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onEvent?(.trackEnded(index)) }
            })
            observers.append(NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onEvent?(.failed(index)) }
            })
        }
        if start.offset > 0 {
            player.currentItem?.seek(to: CMTime(seconds: start.offset, preferredTimescale: 600), completionHandler: nil)
        }
    }
}
