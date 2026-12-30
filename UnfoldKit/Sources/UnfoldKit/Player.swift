import Foundation
import Observation

/// What the audio engine reports back.
public enum AudioEngineEvent: Equatable, Sendable {
    case trackEnded(Int)
    case failed(Int?)
    /// The audio of this track is there, in a format this device has no way to play.
    case cannotPlay(Int)
    /// Something other than Unfold stopped the sound: a call, or headphones pulled out.
    case stopped
    /// What stopped the sound is over, and it is fine to play on.
    case mayResume
}

/// Whether there is sound. `waiting` is asked to play, with nothing to play yet.
public enum AudioEngineState: Sendable {
    case paused, waiting, playing
}

/// The seam between the player's rules and AVFoundation. Tests use a fake.
@MainActor
public protocol AudioEngine: AnyObject {
    func load(_ tracks: [URL], at position: TrackPosition)
    func play()
    func pause()
    func seek(to position: TrackPosition)
    func setRate(_ rate: Double)
    /// Voice Boost, for what is loaded and what will be. Off, the sound is the file's own.
    func setVoiceBoost(_ isOn: Bool)
    /// Goes evenly from the volume now to this one (0 to 1), at once when `seconds` is 0. It stays so
    /// whatever is loaded, played or paused.
    func setVolume(_ volume: Double, over seconds: Double)
    /// Where the audio is, or nil when no audio that has loaded says so.
    var position: TrackPosition? { get }
    var state: AudioEngineState { get }
    var onEvent: ((AudioEngineEvent) -> Void)? { get set }
}

/// The sleep timer: off, a number of seconds of playing left, or the end of a chapter.
public enum SleepTimer: Equatable, Sendable {
    case off
    case remaining(Double)
    case endOfChapter(Int)
}

/// Each book's speed, kept on this phone (Audiobookshelf keeps one speed per person, not per book).
public struct BookSpeeds: @unchecked Sendable {
    public static let choices: [Double] = [0.8, 1, 1.1, 1.2, 1.25, 1.3, 1.5, 1.75, 2, 2.5, 3]
    private let defaults: UserDefaults
    private let key = "bookSpeeds"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func speed(for bookID: String) -> Double { remembered(for: bookID) ?? 1 }

    /// Nil for a book whose speed was never set.
    func remembered(for bookID: String) -> Double? { defaults.dictionary(forKey: key)?[bookID] as? Double }

    /// Every speed that was set, by book.
    var all: [String: Double] { (defaults.dictionary(forKey: key) ?? [:]).compactMapValues { $0 as? Double } }

    public func set(_ speed: Double, for bookID: String) {
        var all = defaults.dictionary(forKey: key) ?? [:]
        all[bookID] = speed
        defaults.set(all, forKey: key)
    }
}

/// Which books play with Voice Boost, kept on this device as the speeds are.
public struct BookBoosts: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "bookVoiceBoosts"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Nil for a book it was never set for.
    func remembered(for bookID: String) -> Bool? { defaults.dictionary(forKey: key)?[bookID] as? Bool }

    func set(_ isOn: Bool, for bookID: String) {
        var all = defaults.dictionary(forKey: key) ?? [:]
        all[bookID] = isOn
        defaults.set(all, forKey: key)
    }
}

/// Listening: one book at a time, its place kept on the server.
///
/// The app calls `tick()` about once a second while it runs. Time listened counts time with sound,
/// not distance moved, so a skip adds nothing and neither does silence. The place is only ever one
/// the audio itself reported, or one the listener chose. Every `syncEvery` seconds of listening, and at once on
/// pause, seek, stop and the end of the book, `OfflinePlayback` writes it down and then sends it.
/// Sending happens beside the clock, never in its way.
@MainActor
@Observable
public final class Player {
    public private(set) var session: PlaybackSession?
    /// Playing, or about to once the audio arrives: whether the button offers Pause.
    public private(set) var isPlaying = false { didSet { followSleep() } }
    /// Playing was asked for and there is no sound yet. None of this counts as listening.
    public private(set) var isWaiting = false
    public private(set) var elapsed: Double = 0 { didSet { followSleep() } }
    /// The book that did not play, which need not be the one loaded.
    public private(set) var failed: PlayFailure?
    public private(set) var speed: Double = 1
    public private(set) var hasVoiceBoost = false
    public private(set) var sleep = SleepTimer.off {
        didSet {
            if sleep == .off, nightStart != nil { nightStart = nil }
            followSleep()
        }
    }
    /// The timer that runs started by itself, as it was night.
    public private(set) var nightStart: NightStart?
    /// CarPlay is connected. No timer starts by itself there, and one that did must not stop the book.
    @ObservationIgnored public var isInCar = false {
        didSet { if isInCar, nightStart != nil { sleep = .off } }
    }
    /// The last place heard has not reached the server; it is safe on this device.
    public private(set) var isPlaceOnDeviceOnly = false
    /// Where this device was before it went to the place another one had got to; `goBack` returns.
    /// Offered until a minute has been heard there.
    public private(set) var movedFrom: Double?
    private var sinceMoved: Double = 0
    /// The book heard to its end, until another one plays: there is no session then, only this.
    public private(set) var finished: PlaybackSession?
    /// Told each place once it is written down, so the library is up to date with no call to the server.
    @ObservationIgnored public var onPlace: ((MediaProgress) -> Void)?
    /// Told when the listener set a book's speed.
    @ObservationIgnored public var onSpeed: (() -> Void)?
    /// Told each time listening got through to the server.
    @ObservationIgnored public var onSent: (() -> Void)?
    /// Told each book once it is loaded.
    @ObservationIgnored public var onOpen: ((String) -> Void)?
    /// Asked, for a book with no speed or Voice Boost of its own, which book of the series was heard before it.
    @ObservationIgnored public var bookBefore: ((String) -> String?)?
    /// Asked at the end of a book which one plays next, if any, with the sleep timer as it stands.
    @ObservationIgnored public var nextBook: ((SleepTimer) -> String?)?
    /// Told when a book was heard to its end and the server was tried with it.
    @ObservationIgnored public var onEnded: (() -> Void)?
    /// A book ended and the next one is being opened. The lock screen and the car hold on meanwhile.
    public private(set) var isMovingOn = false
    /// Where the time to change books on a locked phone comes from.
    @ObservationIgnored public var background: (any BackgroundTime)?
    /// Told each move of the place, and each sleep.
    @ObservationIgnored public var history: PlaybackHistory?

    public var failure: String? { failed?.reason }

    /// Why this book did not play. Nil when another one failed.
    public func failure(of bookID: String) -> String? { failed?.bookID == bookID ? failed?.reason : nil }

    public var duration: Double { timeline.duration }
    public var chapters: [Chapter] { session?.chapters ?? [] }
    public var chapterIndex: Int? { chapters.index(at: elapsed) }
    public var chapter: Chapter? { chapterIndex.map { chapters[$0] } }

    /// The stretch of the chapter playing, or nil when the slider covers the whole book.
    public var chapterSpan: ClosedRange<Double>? { chapters.span(at: elapsed, in: duration) }

    /// Time left in the book at the current speed, as the screens show it.
    public var remainingAtSpeed: Double { timeLeft(from: elapsed, to: duration) }

    /// How long the listener takes from one place to another, at the current speed.
    public func timeLeft(from place: Double, to end: Double) -> Double { max(0, end - place) / speed }

    private let api: OfflinePlayback
    private let engine: any AudioEngine
    let device: DeviceInfo
    private let syncEvery: Double
    private let speeds: BookSpeeds
    private let boosts: BookBoosts
    public let settings: PlaybackSettings
    private let sleepSettings: SleepSettings
    private let sleepWatch: SleepWatch
    private let uptime: @MainActor () -> Double
    private let now: @MainActor () -> Date
    private var timeline = BookTimeline(tracks: [])
    /// Seconds heard, and whether the place moved, since `api` last wrote it down.
    private var heard: Double = 0
    private var moved = false
    private var sinceSave: Double = 0
    private var lastTick: Double = 0
    /// The audio failed: this play needs a new session before it can go on.
    private var isBroken = false
    /// One new session was already tried for a failure, `sinceReopened` seconds of playing ago.
    private var reopened = false
    private var sinceReopened: Double = 0
    /// Counts what the listener asks for, so an answer that comes after a later tap is dropped.
    private var turn = 0
    /// The same for the book to play next, while another one is still loaded and the server is asked for it.
    private var wish = 0
    /// How many plays are being opened now.
    private var beingOpened = 0
    /// The turn of the last play opened.
    private var opening = 0
    /// The question to the server where the book has got to. Nothing is sent while it is open.
    private var asking: Task<Void, Never>?
    private var isAsking: Bool { asking != nil }
    /// What the listener did to the place while the server was asked. It is done again to the place
    /// that comes back.
    private var steps: [Step] = []
    /// The answer to a question asked while paused is still to come, and `steps` wait for it.
    private var stepsWait = false
    private struct Step {
        /// A place chosen outright, whatever the place was.
        var isChoice = false
        /// The place on screen after it.
        let to: Double
        let change: (Double) -> Double
    }
    /// The listener chose a place outright since this device lost track of the server's.
    private var choseHere = false
    private var pausedAt: Date?
    /// Where and when the sound stopped, for going back a little with the next Play. Gone once it plays.
    private var stop: HeardStop?
    /// Where the last Play went back to: the next one goes back no further.
    private var wentBackTo: Double?
    /// Where the book was before this Play went back.
    private var wentBackFrom: Double?
    private var silentSince: Date?
    private var wasSilentLong = false
    private var syncing: Task<Void, Never>?
    private var syncAgain = false
    /// Time in the background was asked for, and not given back yet.
    private var holdsTime = false
    /// The ends of books being worked through.
    private var endings = 0
    /// The changes of book so far. One whose time ran out has nothing more to say.
    private var changes = 0
    /// The book that follows the one that ended, while `isMovingOn`.
    private var following: String?
    /// What the engine was given for each track: the server's streams, or the files on this device.
    private var audio: [URL] = []

    /// `uptime` is a clock, in seconds, that stands still while the device is asleep.
    public init(api: OfflinePlayback, engine: any AudioEngine, device: DeviceInfo, syncEvery: Double = 15,
                speeds: BookSpeeds = BookSpeeds(), boosts: BookBoosts = BookBoosts(), settings: PlaybackSettings = PlaybackSettings(),
                sleepSettings: SleepSettings = SleepSettings(), shake: (any ShakeSensor)? = nil,
                uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
                now: @escaping @MainActor () -> Date = { Date() }) {
        self.api = api
        self.engine = engine
        self.device = device
        self.syncEvery = syncEvery
        self.speeds = speeds
        self.boosts = boosts
        self.settings = settings
        self.sleepSettings = sleepSettings
        sleepWatch = SleepWatch(engine: engine, shake: shake, settings: sleepSettings)
        self.uptime = uptime
        self.now = now
        engine.onEvent = { [weak self] event in
            guard let self else { return }
            Task { await self.handle(event) }
        }
        sleepWatch.onShake = { [weak self] in self?.addSleepTime() }
    }

    /// Plays a book from where its session says, closing any other book first. The other one stays, and
    /// plays on, when this one can't be had: opening a play ends the one before on the server, so it is
    /// only asked for the book until then.
    public func play(_ bookID: String) async {
        wish += 1
        let mine = wish
        if let session, session.libraryItemId != bookID {
            failed = nil
            let refusal = await api.refusal(of: bookID)
            guard mine == wish else { return }
            if let refusal {
                failed = PlayFailure(bookID: bookID, error: refusal)
                return
            }
        }
        await play(bookID, isPressed: true)
    }

    private func play(_ bookID: String, isPressed: Bool) async {
        if session?.libraryItemId == bookID {
            await resume()
            return
        }
        await end()
        failed = nil
        reopened = false
        await open(bookID, isPressed: isPressed)
    }

    /// Goes on with the book. After more than `longPause` the server is asked first, in case another
    /// device has moved the book on; with no answer it plays from here.
    public func resume() async {
        wish += 1
        await goOn(isPressed: true)
    }

    /// `isPressed` when the listener asked for it, and not the system after a call, nor the book before.
    private func goOn(isPressed: Bool) async {
        guard let current = session, !isPlaying else { return }
        failed = nil
        isPlaying = true
        isWaiting = true
        if isBroken {
            // Moves made long ago are written down already. Another device may have gone on since, and
            // they are not to be made again on top of that.
            if hasBeenAWhile { steps = [] }
            await open(current.libraryItemId, replacing: current, isPressed: isPressed)
            return
        }
        if hasBeenAWhile {
            turn += 1
            let mine = turn
            startAsking(current)
            await asking?.value
            guard mine == turn else { return }
        }
        if isPressed {
            let back = goingBack(from: elapsed)
            if back < elapsed {
                move(to: back, because: .rewind)
                moved = true
                engine.seek(to: timeline.locate(back))
            }
        }
        beginPlaying(isPressed: isPressed)
    }

    /// Where to play on from after a stop: a little earlier, to find the thread. The longer one counts of
    /// the rewind for having been away and the one after sleep. Not when the place has changed since, by
    /// the listener's hand or by another device. The server hears of it with the next place written down.
    private func goingBack(from place: Double) -> Double {
        guard let session else { return place }
        let afterSleep = sleepSettings.takeRewind(of: session.libraryItemId, from: place)
        var away = 0.0
        if settings.rewinds, let stop, abs(stop.place - place) < 1 {
            away = PlaybackSettings.rewind(after: now().timeIntervalSince(stop.at))
        }
        let seconds = SleepRules.rewind(away: away, afterSleep: afterSleep)
        guard seconds > 0 else { return place }
        wentBackFrom = place
        let earliest = wentBackTo.flatMap { $0 <= place ? $0 : nil } ?? 0
        let back = max(earliest, place - seconds)
        wentBackTo = back
        return back
    }

    private static let longPause: TimeInterval = 60
    private var hasBeenAWhile: Bool { pausedAt.map { now().timeIntervalSince($0) > Self.longPause } ?? false }

    /// Asks where the book has got to elsewhere, and goes there. The listener's own steps meanwhile
    /// start from there.
    private func startAsking(_ current: PlaybackSession) {
        guard asking == nil else { return }
        choseHere = steps.contains(where: \.isChoice)
        asking = Task {
            let answer = await api.check(current)
            // Another play has begun, or this one ended.
            guard !Task.isCancelled else { return }
            if case .moved(let move) = answer { await go(to: move) }
            if case .nothingNew = answer { pausedAt = pausedAt.map { _ in now() } }
            if case .unanswered = answer { stepsWait = !isPlaying }
            asking = nil
            await save()
            send()
        }
    }

    private func stopAsking() {
        asking?.cancel()
        asking = nil
        steps = []
        stepsWait = false
        movedFrom = nil
    }

    private func go(to move: OfflinePlayback.Move) async {
        guard let session else { return }
        let here = elapsed, heardHere = heard
        heard = 0
        self.move(to: clamped(steps.reduce(move.place) { $1.change($0) }), because: .otherDevice)
        moved = !steps.isEmpty
        engine.seek(to: timeline.locate(elapsed))
        if !choseHere {
            movedFrom = here
            sinceMoved = 0
        }
        pausedAt = pausedAt.map { _ in now() }
        steps = []
        stepsWait = false
        // Heard before the move, so written down before it: it is no claim to the new place.
        if heardHere > 0 { await api.record(session, at: here, heard: heardHere, wentBackTo: wentBackTo) }
        await api.land(session, move)
        let there = move.server
        onPlace?(MediaProgress(libraryItemId: session.libraryItemId, currentTime: there.time, duration: session.duration,
                               isFinished: there.isFinished, lastUpdate: there.updatedAt))
    }

    /// Back to where this device was before it followed another one.
    public func goBack() {
        if let movedFrom { seek(to: movedFrom) }
    }

    /// Opens a play and starts it, unless the listener has asked for something else meanwhile.
    /// `old` is a play of the same book whose audio failed: its place is kept until this works.
    private func open(_ bookID: String, replacing old: PlaybackSession? = nil, isPressed: Bool) async {
        isWaiting = old != nil
        turn += 1
        let mine = turn
        opening = mine
        beingOpened += 1
        defer { beingOpened -= 1 }
        if old == nil { steps = [] }
        stepsWait = false
        do {
            let opened = try await api.openSession(for: bookID, device: device)
            guard mine == turn else {
                // Paused meanwhile: ready for the next Play. With another one on its way the steps are
                // for that one, and the server has closed this.
                if let old, session?.id == old.id, opening == mine {
                    load(opened, isPressed: false)
                    await api.release(old)
                } else {
                    await api.discard(opened)
                }
                return
            }
            guard !opened.audioTracks.isEmpty else {
                await api.discard(opened)
                isPlaying = false
                isWaiting = false
                failed = PlayFailure(bookID: bookID, reason: "This book has no audio.")
                return
            }
            load(opened, isPressed: isPressed)
            beginPlaying(isPressed: isPressed)
            if let old { await api.release(old) }
            send()
        } catch {
            guard mine == turn else { return }
            noteStop()
            isPlaying = false
            isWaiting = false
            if error is CancellationError { return }
            failed = PlayFailure(bookID: bookID, error: error)
        }
    }

    private func beginPlaying(isPressed: Bool) {
        takeFiles()
        engine.play()
        pausedAt = nil
        stop = nil
        silentSince = nil
        if !isAsking { steps = [] }
        stepsWait = false
        lastTick = uptime()
        isPlaying = true
        isWaiting = engine.state == .waiting
        // Paused, what was left of a timer that started by itself was for that night.
        if isPressed, let nightStart, nightStart.night != sleepSettings.night.night(at: now(), in: .autoupdatingCurrent) { sleep = .off }
        startSleepAtNight(from: wentBackFrom ?? elapsed)
        wentBackFrom = nil
    }

    public func pause() async {
        // Between two books there is no sound to stop, only a next one to call off.
        if isMovingOn, session == nil { turn += 1 }
        await halt()
        await settled()
    }

    /// Waits for the sending under way.
    func settled() async {
        await asking?.value
        await syncing?.value
    }

    public func toggle() async {
        if isPlaying { await pause() } else { await resume() }
    }

    public func skip(by seconds: Double) {
        step { $0 + seconds }
    }

    /// The skip buttons, everywhere: as far as the settings say.
    public func skipBack() { skip(by: -Double(settings.skipBack)) }
    public func skipForward() { skip(by: Double(settings.skipForward)) }

    public func seek(to bookTime: Double) {
        choseHere = true
        step(isChoice: true) { _ in bookTime }
    }

    /// Goes to where the slider was let go. Over a chapter it stays in that chapter: its very end is
    /// already the next one, and close to the book's end the book would count as finished. A slider
    /// flicked to its end tells of it twice: less than a second away is no move. A locked bar stays.
    public func slide(to place: Double, in chapter: ClosedRange<Double>?) {
        guard !settings.isBarLocked else { return }
        var target = place
        if let chapter {
            let gap = chapter.upperBound >= duration ? KnownPlace.nearEnd + 1 : 1
            target = max(chapter.lowerBound, min(place, chapter.upperBound - gap))
        }
        if abs(target - elapsed) >= 1 { seek(to: target) }
    }

    /// Moves the place, here at once. After a long pause the server is asked first where the book
    /// has got to, and the move is made from there.
    private func step(isChoice: Bool = false, _ change: @escaping (Double) -> Double) {
        guard let session else { return }
        move(to: clamped(change(elapsed)))
        moved = true
        movedFrom = nil
        if !isBroken { engine.seek(to: timeline.locate(elapsed)) }
        steps.append(Step(isChoice: isChoice, to: elapsed, change: change))
        if isAsking { return }
        if isBroken {
            Task { await keep() }
        } else if hasBeenAWhile, !isPlaying {
            startAsking(session)
        } else {
            Task { await save() }
        }
    }

    /// A play whose audio failed makes the move again on the place its next session brings. Until then
    /// it is written down here, and not sent: the server may be opening that session now.
    private func keep() async {
        guard let session, isBroken else { return }
        if hasBeenAWhile {
            // Another device may have moved the book meanwhile, and then its place counts.
            pausedAt = now()
            await api.doubt(session)
        }
        await save(sending: false)
    }

    /// The place moves, and not by playing on: the listener moved it, or `kind` says what did.
    private func move(to place: Double, because kind: HistoryLine.Kind? = nil) {
        if let book = session?.libraryItemId {
            if let kind {
                history?.note(kind, in: book, from: elapsed, to: place)
            } else {
                history?.moved(in: book, from: elapsed, to: place)
            }
        }
        sleep = sleep.moved(to: chapters.index(at: place))
        elapsed = place
    }

    private func clamped(_ time: Double) -> Double { min(max(0, time), timeline.duration) }

    /// Sets this book's speed and remembers it for next time.
    public func setSpeed(_ value: Double) {
        defer { onSpeed?() }
        let clamped = min(max(value, 0.5), 3)
        speed = clamped
        engine.setRate(clamped)
        if let id = session?.libraryItemId { speeds.set(clamped, for: id) }
    }

    /// Turns Voice Boost on or off for this book and remembers it for next time.
    public func setVoiceBoost(_ isOn: Bool) {
        hasVoiceBoost = isOn
        engine.setVoiceBoost(isOn)
        if let id = session?.libraryItemId { boosts.set(isOn, for: id) }
    }

    private func followSleep() { sleepWatch.follow(secondsToSleep, isPlaying: isPlaying) }

    /// The listener sets the timer, or turns it off: then none starts by itself for the rest of the night.
    public func setSleep(_ timer: SleepTimer) {
        nightStart = nil
        if timer == .off { sleepSettings.turnedOffAt = now() }
        sleep = timer
    }

    /// Starts the timer at night. `place` tells which chapter it is to stop after: Play may have gone
    /// back from there into the one before.
    private func startSleepAtNight(from place: Double) {
        let hours = sleepSettings.night, minutes = sleepSettings.nightMinutes
        guard sleepSettings.isNightOn, let night = hours.night(at: now(), in: .autoupdatingCurrent),
              hours.startTimer(at: now(), in: .autoupdatingCurrent, timer: sleep, isInCar: isInCar, turnedOffAt: sleepSettings.turnedOffAt)
        else { return }
        sleep = minutes == 0 ? .endOfChapter(chapters.index(at: place) ?? 0) : .remaining(Double(minutes * 60))
        nightStart = NightStart(at: now(), minutes: minutes, from: hours.from, night: night)
    }

    /// Sleep at the end of the chapter playing now (or after the book, with no chapters).
    public func sleepAtEndOfChapter() {
        setSleep(.endOfChapter(chapterIndex ?? 0))
    }

    public func nextChapter() {
        let chapters = self.chapters
        step { time in
            guard let i = chapters.index(at: time), i + 1 < chapters.count else { return time }
            return chapters[i + 1].start
        }
    }

    /// Back to the start of this chapter, or to the one before when already near its start.
    public func previousChapter() {
        let chapters = self.chapters
        step { time in
            guard let i = chapters.index(at: time) else { return time }
            return time - chapters[i].start > 3 || i == 0 ? chapters[i].start : chapters[i - 1].start
        }
    }

    /// Ends the play, and waits for the server to have what was heard, or to fail to.
    public func stop() async {
        await end()
        finished = nil
        await api.closed()
    }

    /// Ends the play, with the server told behind it. Answers with the play that was going on.
    func leave() async -> PlaybackSession? {
        let left = session
        await end()
        return left
    }

    /// Call about once a second. The time since the last call is measured here, so a late call
    /// still counts what was played.
    public func tick() async {
        let seconds = listen()
        giveTimeBack()
        if wasSilentLong, let session {
            // As good as a long pause, but the sound is back already.
            wasSilentLong = false
            choseHere = false
            await api.doubt(session)
            send()
        }
        if isPlaceOnDeviceOnly, !isPlaying, let session { isPlaceOnDeviceOnly = await api.holdsNews(of: session) }
        guard seconds > 0 else { return }
        sinceSave += seconds
        if sinceSave >= syncEvery { await save() }
        switch sleep {
        case .off:
            startSleepAtNight(from: elapsed)
        case .remaining(let left):
            if left - seconds <= 0 {
                await halt(asleep: true)
            } else {
                sleep = .remaining(left - seconds)
            }
        case .endOfChapter(let armed):
            if let now = chapterIndex, now > armed { await halt(asleep: true) }
        }
    }

    public func handle(_ event: AudioEngineEvent) async {
        guard let open = session else { return }
        switch event {
        case .trackEnded(let index):
            if index < timeline.tracks.count - 1 {
                elapsed = timeline.bookTime(of: TrackPosition(track: index + 1, offset: 0))
                if takeFiles(), isPlaying { engine.play() }
            } else if isNearTheEnd {
                askForTime()
                let next = nextBook?(sleep)
                if next == nil { sleep = .off }
                elapsed = timeline.duration
                moved = true
                if let next { await moveOn(to: next) } else { await end(reachedEnd: true) }
                await api.closed()
                onEnded?()
                endings -= 1
                giveTimeBack()
            } else {
                // The place stays, and playing again opens the file anew.
                engine.pause()
                steps = []
                isBroken = true
                noteStop()
                isPlaying = false
                isWaiting = false
                failed = PlayFailure(bookID: open.libraryItemId, reason: "The audio file ends early: part of this book is missing. Your place is kept.")
                await save()
            }
        case .failed, .cannotPlay:
            guard !isBroken else { return }
            engine.pause()
            steps = []
            isBroken = true
            await save()
            guard isPlaying else { return }
            guard !reopened, !isFormat(event) else {
                noteStop()
                isPlaying = false
                isWaiting = false
                failed = PlayFailure(bookID: open.libraryItemId, reason: reason(for: event))
                return
            }
            reopened = true
            sinceReopened = 0
            await self.open(open.libraryItemId, replacing: open, isPressed: false)
        case .stopped:
            guard isPlaying, !isBroken else { return }
            await halt(silent: true)
        case .mayResume:
            await goOn(isPressed: false)
        }
    }

    /// Ends a book heard out and plays the next, unless the listener did something in between.
    private func moveOn(to next: String) async {
        isMovingOn = true
        following = next
        changes += 1
        let mine = changes
        let ending = turn + 1
        await end(reachedEnd: true)
        if turn == ending { await play(next, isPressed: false) }
        guard mine == changes else { return }
        isMovingOn = false
        // Nothing follows. A book the listener chose meanwhile, and that is still being opened, keeps the timer.
        if session == nil, beingOpened == 0 { sleep = .off }
    }

    /// The audio ran out about where the book does. A file cut short ends sooner, and at once when the
    /// place is past the cut. The times of a stream can be a guess, so a twentieth of the file is near.
    private var isNearTheEnd: Bool {
        guard let last = timeline.tracks.last else { return true }
        return timeline.duration - elapsed <= min(max(30, last.duration / 20), last.duration / 2)
    }

    private func isFormat(_ event: AudioEngineEvent) -> Bool {
        if case .cannotPlay = event { true } else { false }
    }

    /// Names the file type when that is what is wrong, or likely so: the server's own word for it is
    /// not one Unfold asked for.
    private func reason(for event: AudioEngineEvent) -> String {
        let track: AudioTrack? = switch event {
        case .failed(let index?), .cannotPlay(let index): timeline.tracks.indices.contains(index) ? timeline.tracks[index] : nil
        default: nil
        }
        let isUnusual = track?.mimeType.map { !PlayRequest.supportedMimeTypes.contains($0) } ?? false
        guard isFormat(event) || isUnusual else { return PlayFailure.cannotPlay }
        let name = track?.typeName.map { " (\($0))" } ?? ""
        return "This device can't play this book's type of audio file\(name). MP3 and M4B files play."
    }

    #if DEBUG
    /// For previews: a server and no downloads.
    public convenience init(api: ABSClient, engine: any AudioEngine, device: DeviceInfo) {
        let nowhere = DownloadStore(root: FileManager.default.temporaryDirectory.appending(path: "Preview"))
        self.init(api: OfflinePlayback(remote: api, local: api, store: nowhere), engine: engine, device: device)
    }
    #endif

    private func load(_ opened: PlaybackSession, isPressed: Bool) {
        let isOpenAlready = session != nil
        if !isOpenAlready {
            stop = api.lastStop(in: opened.libraryItemId)
            wentBackTo = stop?.wentBackTo
        }
        session = opened
        finished = nil
        isBroken = false
        heard = 0
        sinceSave = 0
        isPlaceOnDeviceOnly = false
        timeline = BookTimeline(tracks: opened.audioTracks)
        // The steps up to this place are in it already.
        let known = steps.lastIndex { abs($0.to - opened.currentTime) <= 1 }.map { $0 + 1 } ?? 0
        let steps = steps[known...]
        let place = clamped(steps.reduce(opened.currentTime) { $1.change($0) })
        if isOpenAlready {
            move(to: place, because: .otherDevice)
        } else {
            elapsed = place
            sleep = sleep.inAnotherBook(at: chapterIndex)
        }
        moved = !steps.isEmpty
        choseHere = steps.contains(where: \.isChoice)
        if isPressed {
            let back = goingBack(from: elapsed)
            moved = moved || back < elapsed
            move(to: back, because: .rewind)
        }
        stopAsking()
        if speeds.remembered(for: opened.libraryItemId) == nil {
            // The series' speed first. A book with a place was heard at 1 if nothing else is written down for it.
            if let taken = bookBefore?(opened.libraryItemId).flatMap(speeds.remembered) {
                speeds.set(taken, for: opened.libraryItemId)
            } else if settings.newBookSpeed != 1, opened.currentTime == 0, !api.hasBeenStarted(opened.libraryItemId) {
                speeds.set(settings.newBookSpeed, for: opened.libraryItemId)
            }
        }
        speed = speeds.speed(for: opened.libraryItemId)
        if boosts.remembered(for: opened.libraryItemId) == nil,
           let taken = bookBefore?(opened.libraryItemId).flatMap(boosts.remembered) {
            boosts.set(taken, for: opened.libraryItemId)
        }
        hasVoiceBoost = boosts.remembered(for: opened.libraryItemId) ?? false
        loadAudio()
        onOpen?(opened.libraryItemId)
    }

    private func loadAudio() {
        guard let session else { return }
        audio = api.trackURLs(of: session)
        engine.setVoiceBoost(hasVoiceBoost)
        engine.load(audio, at: timeline.locate(elapsed))
        engine.setRate(speed)
    }

    /// Takes in what was played since the last look, and answers with its seconds.
    @discardableResult
    private func listen() -> Double {
        let time = uptime()
        let seconds = time - lastTick
        lastTick = time
        let waiting = isPlaying && engine.state != .playing
        if waiting, !isBroken, !isAsking { silentSince = silentSince ?? now() }
        if waiting != isWaiting { isWaiting = waiting }
        guard isPlaying, session != nil, engine.state == .playing, let position = engine.position, seconds > 0 else { return 0 }
        if let since = silentSince {
            silentSince = nil
            wasSilentLong = now().timeIntervalSince(since) > Self.longPause
        }
        elapsed = timeline.bookTime(of: position)
        heard += seconds
        sinceReopened += seconds
        if sinceReopened >= 60 { reopened = false }
        sinceMoved += seconds
        if movedFrom != nil, sinceMoved >= 60 { movedFrom = nil }
        return seconds
    }

    private func noteStop() {
        pausedAt = pausedAt ?? now()
        if session != nil { stop = stop ?? HeardStop(place: elapsed, at: now(), wentBackTo: wentBackTo) }
    }

    /// Stops the sound, unless it already went silent, and writes the place down. Sending it goes
    /// on by itself.
    private func halt(silent: Bool = false, asleep: Bool = false) async {
        guard session != nil else { return }
        turn += 1
        wish += 1
        listen()
        if !silent { engine.pause() }
        isPlaying = false
        isWaiting = false
        // First, as it may put the place right.
        if asleep { fallAsleep() }
        noteStop()
        await save()
    }

    /// The sleep timer has run out and the sound is off. The clock that saw it may be a second late,
    /// so the end of a chapter is put right.
    private func fallAsleep() {
        guard let session else { return }
        if let end = sleep.end(in: chapters), end < elapsed {
            elapsed = end
            moved = true
            engine.seek(to: timeline.locate(end))
        }
        history?.note(.slept, in: session.libraryItemId, from: elapsed, to: elapsed)
        sleep = .off
        sleepSettings.fellAsleep(in: session.libraryItemId, at: elapsed)
    }

    /// A move that the server was not asked about yet must not pass for one made just now.
    private func end(reachedEnd: Bool = false) async {
        turn += 1
        if !reachedEnd { wish += 1 }
        guard let open = session else { return }
        if !reachedEnd { listen() }
        engine.pause()
        isPlaying = false
        isWaiting = false
        let news = takeNews()
        let isUnasked = isAsking || (moved && hasBeenAWhile)
        stopAsking()
        session = nil
        stop = nil
        wentBackTo = nil
        if isUnasked { await api.doubt(open) }
        if reachedEnd { finished = open }
        if let news {
            await api.record(open, at: news.place, heard: news.heard, reachedEnd: reachedEnd)
            tell(news.place, in: open, reachedEnd: reachedEnd)
        }
        await api.close(open)
    }

    /// Hands what was heard over to be written down and sent. The seconds are handed over once and
    /// counted from zero again here.
    private func save(sending: Bool = true) async {
        sinceSave = 0
        if !isAsking, !isBroken, !stepsWait { steps = [] }
        guard !isAsking, let open = session, let news = takeNews() else { return }
        await api.record(open, at: news.place, heard: news.heard, wentBackTo: wentBackTo)
        tell(news.place, in: open)
        if sending { send() }
    }

    private func tell(_ place: Double, in book: PlaybackSession, reachedEnd: Bool = false) {
        onPlace?(MediaProgress(libraryItemId: book.libraryItemId, currentTime: place, duration: book.duration,
                               isFinished: reachedEnd || (book.duration > 0 && book.duration - place <= KnownPlace.nearEnd),
                               lastUpdate: now().timeIntervalSince1970 * 1000))
    }

    private func takeNews() -> (place: Double, heard: Double)? {
        guard heard > 0 || moved else { return nil }
        defer {
            heard = 0
            moved = false
        }
        return (elapsed, heard)
    }

    /// Sends what is written down, one call at a time, with another round if more came meanwhile.
    private func send() {
        syncAgain = true
        guard syncing == nil else { return }
        syncing = Task {
            while syncAgain, let open = session {
                syncAgain = false
                do {
                    let move = try await api.sync(open)
                    if session?.id == open.id { isPlaceOnDeviceOnly = false }
                    onSent?()
                    if let move, session?.id == open.id, !isAsking {
                        if choseHere { steps = [Step(isChoice: true, to: elapsed) { [elapsed] _ in elapsed }] }
                        await go(to: move)
                        await save()
                        syncAgain = true
                    }
                    let current = await api.current(open)
                    if current.id != open.id { adopt(current, for: open) }
                } catch {
                    if session?.id == open.id { isPlaceOnDeviceOnly = true }
                }
            }
            syncing = nil
        }
    }

    /// The server had lost the session and opened another: the audio and the place stay, but a
    /// stream's addresses belong to the session.
    private func adopt(_ new: PlaybackSession, for old: PlaybackSession) {
        guard session?.id == old.id else { return }
        session = new
        guard isStreaming else { return }
        listen()
        loadAudio()
        if isPlaying { engine.play() }
    }
}

// MARK: - Changing books on a locked phone

extension Player {
    /// The sound is over with the book. The time covers opening the next one up to its first sound,
    /// and telling the server of the finish.
    private func askForTime() {
        endings += 1
        holdsTime = true
        background?.begin { [weak self] in self?.timeRanOut() }
    }

    private func giveTimeBack() {
        guard holdsTime, endings == 0, !isPlaying || engine.state == .playing else { return }
        holdsTime = false
        background?.end()
    }

    /// Unfold is about to be stopped, for hours perhaps. A book still being opened must not begin by
    /// itself when it runs again.
    private func timeRanOut() {
        holdsTime = false
        background?.end()
        guard isMovingOn, session == nil else { return }
        turn += 1
        changes += 1
        isMovingOn = false
        sleep = .off
        failed = following.map { PlayFailure(bookID: $0, reason: "The next book took too long to open.") }
    }
}

// MARK: - From the stream to the file

extension Player {
    private var isStreaming: Bool { audio.contains { !$0.isFileURL } }

    /// The book playing as a stream has come to this device: its files take over at the place the
    /// stream had got to. Asked only where a new sound begins anyway, at Play and at a new track. True
    /// when the engine has them and is to be told to play.
    @discardableResult
    private func takeFiles() -> Bool {
        guard let session, isStreaming, api.hasFiles(of: session) else { return false }
        listen()
        loadAudio()
        return true
    }
}
