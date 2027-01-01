import AVFoundation
import UnfoldKit

/// Plays a book's tracks back to back with AVQueuePlayer, one item per track. It names a place only
/// when audio that has loaded is there, and it says when the system stops the sound.
@MainActor
final class AVQueueAudioEngine: AudioEngine {
    var onEvent: ((AudioEngineEvent) -> Void)?

    private var player = AVQueuePlayer()
    private var urls: [URL] = []
    private var items: [AVPlayerItem] = []
    private var firstTrack = 0
    /// The track whose turn it is. The queue drops an item that fails and moves on by itself, so
    /// its own current item is not proof.
    private var track = 0
    private var hasFailed = false
    private var itemObservers: [NSObjectProtocol] = []
    private var statusObservers: [NSKeyValueObservation] = []
    private var playerObserver: NSKeyValueObservation?
    private var rate: Float = 1
    private var isBoosted = false
    /// The way to another volume, twenty small steps a second.
    private var ramp: Task<Void, Never>?

    /// Unfold wants sound, whatever the system is doing.
    private var wantsSound = false
    /// The sound stopped without Unfold asking, for a reason not known yet.
    private var wasStopped = false
    /// An interruption stopped the sound, so its end may bring it back.
    private var isInterrupted = false

    /// Where a seek under way is going; until it lands the audio's own time is the old one.
    private var goal: Double?
    private var seeks = 0

    init() {
        setUp()
        #if os(iOS) || os(tvOS)
        observeSession(AVAudioSession.sharedInstance())
        #endif
    }

    /// Makes the player and the session what Unfold needs.
    private func setUp() {
        #if DEBUG && targetEnvironment(simulator)
        // A simulator plays through the speakers of the Mac it is on, so tests are silent. The audio still
        // plays and its time runs. Launched with `-sound YES` it is heard.
        player.isMuted = !UserDefaults.standard.bool(forKey: "sound")
        #endif
        playerObserver = player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.checkForStop() }
        }
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
        #endif
    }

    // MARK: AudioEngine

    func load(_ tracks: [URL], at position: TrackPosition) {
        pause()
        urls = tracks
        enqueue(from: position)
    }

    func play() {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        wantsSound = true
        wasStopped = false
        isInterrupted = false
        player.defaultRate = rate
        player.play()
    }

    func pause() {
        wantsSound = false
        wasStopped = false
        isInterrupted = false
        player.pause()
    }

    func setRate(_ value: Double) {
        rate = Float(value)
        player.defaultRate = rate
        if player.rate > 0 { player.rate = rate }
    }

    func setVoiceBoost(_ isOn: Bool) {
        guard isOn != isBoosted else { return }
        isBoosted = isOn
        items.dropFirst(track - firstTrack).forEach(boost)
    }

    /// Puts Voice Boost into an item that is to play, or takes it out: then nothing is in the way of its sound.
    /// In the one that plays, the system builds its sound anew: it is silent for a moment, and goes on where it was.
    private func boost(_ item: AVPlayerItem) {
        guard isBoosted else {
            item.audioMix = nil
            return
        }
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first, isBoosted, item.audioMix == nil else { return }
            item.audioMix = VoiceBoostTap.mix(for: track)
        }
    }

    var isBoosting: Bool { player.currentItem?.audioMix != nil }
    var volume: Double { Double(player.volume) }
    var isMuted: Bool { player.isMuted }
    #if os(macOS)
    /// What AirPlay sends elsewhere.
    var speaker: AVPlayer { player }
    #endif

    func setVolume(_ volume: Double, over seconds: Double) {
        ramp?.cancel()
        let from = player.volume, to = Float(volume), steps = Int(seconds * 20)
        guard steps > 0 else {
            player.volume = to
            return
        }
        ramp = Task { [player] in
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                player.volume = from + (to - from) * Float(step) / Float(steps)
            }
        }
    }

    var state: AudioEngineState {
        guard wantsSound else { return .paused }
        return player.timeControlStatus == .playing ? .playing : .waiting
    }

    var position: TrackPosition? {
        guard !hasFailed, goal == nil, let item = item(track), item === player.currentItem, item.status == .readyToPlay
        else { return nil }
        let seconds = item.currentTime().seconds
        return seconds.isFinite ? TrackPosition(track: track, offset: seconds) : nil
    }

    func seek(to target: TrackPosition) {
        if target.track == track, !hasFailed, let item = item(track) {
            move(item, to: target.offset)
            return
        }
        let wasWanted = wantsSound
        enqueue(from: target)
        if wasWanted { play() }
    }

    // MARK: The queue

    private func item(_ track: Int) -> AVPlayerItem? {
        items.indices.contains(track - firstTrack) ? items[track - firstTrack] : nil
    }

    private func enqueue(from start: TrackPosition) {
        player.removeAllItems()
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers = []
        statusObservers = []
        hasFailed = false
        goal = nil
        firstTrack = min(max(0, start.track), max(0, urls.count - 1))
        track = firstTrack
        items = []
        for _ in 0..<Self.mostQueued { queueNext() }
        if start.offset > 0, let first = items.first { move(first, to: start.offset) }
    }

    /// How many tracks wait in the queue, the one playing included. Making all 300 items of a book in
    /// 300 files kept the main thread for a second or more, at every start and every jump to
    /// another file.
    private static let mostQueued = 5

    private func queueNext() {
        let index = firstTrack + items.count
        guard urls.indices.contains(index) else { return }
        let item = AVPlayerItem(asset: Self.asset(for: urls[index]))
        item.audioTimePitchAlgorithm = .timeDomain
        if isBoosted { boost(item) }
        items.append(item)
        let id = ObjectIdentifier(item)
        statusObservers.append(item.observe(\.status) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.statusChanged(index, id) }
        })
        itemObservers.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended(index, id) }
        })
        itemObservers.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.failed(index, id) }
        })
        player.insert(item, after: nil)
    }

    /// An event of an item that has since been replaced is nobody's.
    private func isCurrent(_ index: Int, _ id: ObjectIdentifier) -> Bool {
        item(index).map(ObjectIdentifier.init) == id
    }

    private func statusChanged(_ index: Int, _ id: ObjectIdentifier) {
        guard isCurrent(index, id), let item = item(index) else { return }
        switch item.status {
        case .failed: failed(index, id)
        case .readyToPlay: if index == track, let goal { move(item, to: goal) }
        default: break
        }
    }

    private func ended(_ index: Int, _ id: ObjectIdentifier) {
        guard isCurrent(index, id), !hasFailed else { return }
        track = index + 1
        queueNext()
        onEvent?(.trackEnded(index))
        if let next = item(track), next.status == .failed { failed(track, ObjectIdentifier(next)) }
    }

    /// A later track that fails to load early waits for its turn, so the one playing is heard out.
    private func failed(_ index: Int, _ id: ObjectIdentifier) {
        guard isCurrent(index, id), index <= track, !hasFailed else { return }
        hasFailed = true
        onEvent?(Self.isFormat(item(index)?.error) ? .cannotPlay(index) : .failed(index))
    }

    /// Whether what went wrong is the kind of file, which trying again cannot help.
    static func isFormat(_ error: (any Error)?) -> Bool {
        guard let error = error as? AVError else { return false }
        return error.code == .fileFormatNotRecognized || error.code == .decoderNotFound
    }

    /// Times in a variable-rate MP3 are a guess unless they are worked out from the whole file. A
    /// file on this device takes a moment; a stream would have to be fetched in full before its
    /// first sound, so there the guess, and the table most files carry, have to do. The guess is
    /// also better for a file that was cut short: with exact times the player goes on in silence
    /// for as long as the file says it lasts.
    static func asset(for url: URL) -> AVURLAsset {
        AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: url.isFileURL && !isCutShort(url)])
    }

    /// Whether an MP3 is smaller than its own first frame says. Encoders put the number of frames
    /// and of bytes there, after the word Xing or Info; AVFoundation takes both on trust.
    private static func isCutShort(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd(), (try? file.seek(toOffset: 0)) != nil,
              let start = try? file.read(upToCount: 10), start.count == 10 else { return false }
        // The title and the cover come before the audio.
        let tags = start.starts(with: Data("ID3".utf8)) ? 10 + start.suffix(4).reduce(UInt64(0)) { $0 << 7 | UInt64($1) } : 0
        guard (try? file.seek(toOffset: tags)) != nil, let frame = try? file.read(upToCount: 256),
              let word = frame.range(of: Data("Xing".utf8)) ?? frame.range(of: Data("Info".utf8)) else { return false }
        let numbers = Array(frame[word.upperBound...].prefix(12))
        guard numbers.count == 12, numbers[3] & 3 == 3 else { return false }
        return numbers.suffix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } > size
    }

    private func move(_ item: AVPlayerItem, to seconds: Double) {
        goal = seconds
        seeks += 1
        let mine = seeks
        item.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { @Sendable [weak self] landed in
            Task { @MainActor in
                // One asked for before the item loaded may not land; it is asked for again then.
                guard let self, self.seeks == mine, landed else { return }
                self.goal = nil
            }
        }
    }

    // MARK: Sound that stops by itself

    /// The end of the queue also stops the player, but leaves no item behind.
    private func checkForStop() {
        guard wantsSound, player.timeControlStatus == .paused, player.currentItem != nil, !hasFailed else { return }
        stopped()
        wasStopped = true
    }

    private func stopped() {
        wantsSound = false
        player.pause()
        onEvent?(.stopped)
    }

    #if os(iOS) || os(tvOS)
    private func observeSession(_ session: AVAudioSession) {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                switch type {
                case .began: self?.interruptionBegan()
                case .ended: self?.interruptionEnded(mayResume: options.contains(.shouldResume))
                default: break
                }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { self?.outputWentAway() }
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.audioWasReset() }
        }
    }

    /// The player may have been seen stopping before the notification that says why.
    private func interruptionBegan() {
        guard wantsSound || wasStopped else { return }
        if wantsSound { stopped() }
        wasStopped = false
        isInterrupted = true
    }

    private func interruptionEnded(mayResume: Bool) {
        guard isInterrupted else { return }
        isInterrupted = false
        if mayResume { onEvent?(.mayResume) }
    }

    /// The system's audio broke down and started anew: the player and all it had are dead. Nothing plays again until
    /// the listener asks for it.
    private func audioWasReset() {
        ramp?.cancel()
        pause()
        player = AVQueuePlayer()
        setUp()
        urls = []
        enqueue(from: TrackPosition(track: 0, offset: 0))
        onEvent?(.reset)
    }

    /// Headphones pulled out: the book must not carry on through the speaker, nor start by itself.
    private func outputWentAway() {
        if wantsSound { stopped() }
        wasStopped = false
        isInterrupted = false
    }
    #endif
}
