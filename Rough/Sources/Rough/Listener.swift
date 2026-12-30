import Foundation

/// What went wrong, when, and what led up to it.
struct Fault {
    let kind: String, detail: String, seed: Int, at: Double, story: [String]
}

/// The numbers a run is judged by. The reasons are in docs/rough-run.md.
enum Limits {
    /// Seconds of peace after the last tap before the player's state is judged: the longest a call
    /// waits for the server, a few times over.
    static let calm = 90.0
    /// Silence with a good connection, while the button says Pause.
    static let silence = 60.0
    /// The place may be this far off after a pause, and after Unfold was closed by the system. The
    /// look is once a second and may miss one, and a second at the highest speed is 3 seconds of book.
    static let place = 7.0, placeAfterClosing = 17.0
    /// The furthest Play goes back after a stop.
    static let rewind = 30.0
    /// The main actor kept for this long in one go, in seconds of this Mac's processor time.
    static let mainBlock = 0.1
    /// Calls to the server in an hour of listening: one place every 15 seconds makes 240.
    static let callsPlaying = 400.0
    /// Rounds of work in one second of being paused: the clock's own tick and nothing else.
    static let roundsPaused = 12.0
}

/// One person with a phone, for some hours: long listening, bursts of taps, tunnels, calls, the
/// system closing Unfold, the server starting again. It knows what the person asked for last, and
/// checks every second that the player does that.
@MainActor
final class Listener {
    private let seed: Int
    private var dice: Dice
    private var tapping: Dice
    private let time = VirtualTime.shared
    private let server: MadeUpServer
    private let store: DownloadStore
    private let secrets: InMemorySecretStore
    private let defaults: UserDefaults
    private var app: App
    private var bookmarks: BookmarksModel?

    private(set) var faults: [Fault] = []
    private var story: [String] = []
    /// The hours are over, and what follows is the run's own tidying up.
    private var isComingHome = false

    // What the person asked for.
    private var wantsSound = false
    private var wantedBook: String?
    private var lastTouch = 0.0
    private var lastUpset = 0.0
    /// Taps that move the place, counted.
    private var moves = 0

    // What was seen last.
    private var seenSession: String?
    private var seenPlace = 0.0
    private var seenAt = 0.0
    private struct Left { var place: Double, moves: Int, wasClosed = false }
    private var left: [String: Left] = [:]
    /// Books another device has moved since they were last open here.
    private var movedElsewhere: Set<String> = []
    private var silentSince: Double?
    private var seenFailure: String?

    // Sums.
    private(set) var heard = 0.0
    private(set) var actions = 0
    private(set) var booksEnded = 0
    private(set) var secondsPlaying = 0.0, callsPlaying = 0
    private(set) var secondsPaused = 0.0, callsPaused = 0, redrawsPaused: [String: Int] = [:], writesPaused = 0, roundsPaused = 0
    private(set) var reasons: [String: Int] = [:]
    private(set) var signIns = 0
    /// Books whose place got to the server a day late, after three refusals.
    private(set) var delayed = 0
    private var last = (asked: 0, redraws: [String: Int](), rounds: 0, paths: [String: Int]())
    private(set) var pathsPaused: [String: Int] = [:]

    var asked: Int { server.asked }
    var heardByServer: Double { server.heardInAll }

    init(seed: Int, root: URL) {
        self.seed = seed
        dice = Dice(seed)
        tapping = Dice(seed &+ 500)
        server = MadeUpServer(seed: seed)
        store = DownloadStore(root: root.appending(path: "seed-\(seed)"))
        secrets = InMemorySecretStore(server.signIn())
        defaults = UserDefaults(suiteName: "unfold-rough-\(seed)")!
        defaults.removePersistentDomain(forName: "unfold-rough-\(seed)")
        app = App(server: server, store: store, secrets: secrets, defaults: defaults, seed: seed)
        defaults.set(dice.pick(DownloadsAhead.allCases).rawValue, forKey: AheadDownloads.aheadKey)
        app.onSecond = { [unowned self] in look() }
        app.onEnd = { [unowned self] in bookEnded(next: $0) }
        time.onLongest = { [unowned self] took in
            if took > Limits.mainBlock {
                fault("main thread blocked", "\(Int(took * 1000)) ms of work in one go")
            }
        }
    }

    // MARK: The hours

    func listen(hours: Double) async {
        let end = time.seconds + hours * 3600
        let sky = Task { await weather() }
        try? await Task.sleep(for: .seconds(5))
        while time.seconds < end {
            switch dice.roll(20) {
            case 0...6:
                if !app.player.isPlaying { tapPlay() }
                await pass(dice.between(60, 5400))
            case 7...11:
                for _ in 0..<(5 + dice.roll(50)) {
                    tap()
                    await pass(dice.chance(30) ? 0.001 : dice.between(0.02, 1.5))
                }
                await pass(dice.between(20, 400))
            case 12, 13:
                pause()
                await pass(dice.chance(85) ? dice.between(5, 1800) : dice.between(3600, 18_000))
            case 14:
                note("the system closes Unfold")
                await reopen()
            case 15:
                note("the server starts again")
                lastUpset = time.seconds
                server.restart()
            case 16, 17:
                await interruption()
            case 18:
                note("Unfold comes to the front")
                lastUpset = time.seconds
                let app = self.app
                Task { await app.cameToFront() }
            default:
                guard dice.chance(40) else { break }
                await otherDevice()
            }
            if app.signInNeeded, dice.chance(60) {
                note("signs in again")
                signIns += 1
                let app = self.app
                Task { await app.signInAgain() }
            }
        }
        sky.cancel()
        await comeHome()
        app.close()
    }

    /// The connection is good again, Unfold is closed properly, and everything must be on the server.
    private func comeHome() async {
        isComingHome = true
        server.weather = .good
        lastUpset = time.seconds
        if app.signInNeeded { await app.signInAgain() }
        pause()
        await pass(120)
        let app = self.app
        await app.player.stop()
        for _ in 0..<3 {
            await app.cameToFront()
            await pass(60)
            // The server may only say no now, to a sign-in that got lost on a bad connection.
            if app.signInNeeded {
                signIns += 1
                await app.signInAgain()
            }
        }
        // What the server said no to three times is tried once a day.
        delayed = Set(store.listening.records().filter(\.isRefused).map(\.bookID)).count
        if delayed > 0 {
            await pass(90_000)
            await app.cameToFront()
            await pass(60)
        }
        for (book, left) in left.sorted(by: { $0.key < $1.key }) where !movedElsewhere.contains(book) {
            let row = server.rows[book]
            let length = server.book(book).duration
            let isThere = row.map { abs($0.time - left.place) <= (left.wasClosed ? Limits.placeAfterClosing * 3 : Limits.place) } ?? (left.place < (left.wasClosed ? Limits.placeAfterClosing * 3 : 1))
            // A finished book opens at its start, and stays finished until something of it is heard.
            let isStillFinished = row?.isFinished == true && left.place < 1
            if !isThere, !isStillFinished, length - left.place > 15 {
                fault("a place lost", "\(book): left at \(Int(left.place)), the server has \(row.map { "\(Int($0.time))" } ?? "nothing")")
            }
        }
        let waiting = store.listening.records()
        if !waiting.isEmpty { fault("a place lost", "\(waiting.count) plays never reached the server") }
        if server.heardInAll < heard * 0.98 - 120 {
            fault("listening lost", "heard \(Int(heard)) s, the server counts \(Int(server.heardInAll))")
        }
        let held = app.offline.leftovers
        if held > 0 { fault("memory grows", "\(held) plays still held after the last one was closed") }
    }

    private func pass(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func weather() async {
        var dice = Dice(seed &+ 90)
        while !Task.isCancelled {
            await pass(dice.between(30, 2400))
            if Task.isCancelled { return }
            let next: Weather = dice.chance(45) ? .good : dice.pick(Weather.allCases)
            guard next != server.weather else { continue }
            let was = server.weather
            server.weather = next
            lastUpset = time.seconds
            note("connection \(next)")
            let app = self.app
            if was == .gone { Task { await app.serverMayBeBack() } }
        }
    }

    private func reopen() async {
        let old = app
        old.close()
        lastUpset = time.seconds
        wantsSound = false
        wantedBook = nil
        silentSince = nil
        if let book = old.player.session?.libraryItemId { left[book]?.wasClosed = true }
        seenSession = nil
        app = App(server: server, store: store, secrets: secrets, defaults: defaults, seed: seed &+ Int(time.seconds))
        last.redraws = [:]
        app.onSecond = { [unowned self] in look() }
        app.onEnd = { [unowned self] in bookEnded(next: $0) }
        await pass(dice.between(1, 30))
    }

    private func interruption() async {
        let isForGood = dice.chance(30)
        lastTouch = time.seconds
        guard app.engine.interrupt(forGood: isForGood) else { return }
        note(isForGood ? "headphones pulled out" : "a call comes in")
        wantsSound = false
        await pass(dice.between(0.01, 300))
        lastTouch = time.seconds
        if app.engine.interruptionEnds() {
            note("the call ends")
            wantsSound = true
        }
    }

    private func otherDevice() async {
        guard let book = app.player.session?.libraryItemId ?? left.keys.sorted().first else { return }
        note("another device moves \(book)")
        lastUpset = time.seconds
        movedElsewhere.insert(book)
        server.moveElsewhere(book, to: dice.between(0, server.book(book).duration))
    }

    // MARK: Taps, as the screens send them: each its own task, nobody waiting

    private func act(_ what: String, _ work: @escaping @MainActor (App) async -> Void) {
        actions += 1
        lastTouch = time.seconds
        note(what)
        let app = self.app
        Task {
            // The tap may end the play or move the place, and the last look was up to a second ago.
            remember(app)
            await work(app)
            remember(app)
        }
    }

    private func remember(_ app: App) {
        if app === self.app { lookAtPlace(app.player, time.seconds, false) }
    }

    private func tapPlay() {
        if let book = app.player.session?.libraryItemId {
            wantsSound = true
            wantedBook = book
            act("play") { await $0.player.resume() }
        } else {
            open(aBook())
        }
    }

    private func pause() {
        wantsSound = false
        act("pause") { await $0.player.pause() }
    }

    private func open(_ book: String) {
        wantsSound = true
        wantedBook = book
        act("opens \(book)") { await $0.player.play(book) }
    }

    /// Mostly one of a few books, as people do, so places get come back to.
    private func aBook() -> String { "book-\(tapping.chance(80) ? tapping.roll(8) * 5 : tapping.roll(600))" }

    private func tap() {
        let player = app.player
        // With no book loaded the screens show no player controls.
        let choice = player.session == nil ? tapping.pick([0, 0, 24, 25, 26, 27, 28, 30]) : tapping.roll(41)
        switch choice {
        case 0...2: open(aBook())
        case 3...6:
            wantsSound = !player.isPlaying
            if wantsSound { wantedBook = player.session?.libraryItemId }
            act("play or pause") { await $0.player.toggle() }
        case 7: tapPlay()
        case 8: pause()
        case 9...12:
            moves += 1
            if tapping.chance(50) { act("skip back") { $0.player.skipBack() } } else { act("skip forward") { $0.player.skipForward() } }
        case 13, 14:
            moves += 1
            // Not the last minutes: that a book ends is a tap of its own.
            let to = tapping.between(0, max(0, player.duration - 7200))
            if tapping.chance(30) {
                act("drags the Lock Screen's bar") { [length = player.duration] in $0.feed.slide(to: to.truncatingRemainder(dividingBy: max(1, length / 20))) }
            } else {
                act("scrub to \(Int(to))") { $0.player.seek(to: to) }
            }
        case 15, 16:
            moves += 1
            act("next chapter") { $0.player.nextChapter() }
        case 17:
            moves += 1
            act("previous chapter") { $0.player.previousChapter() }
        case 18:
            let speed = tapping.pick(BookSpeeds.choices)
            act("speed \(speed)") { $0.player.setSpeed(speed) }
        case 19:
            let minutes = Double(5 + tapping.roll(55))
            act("sleep in \(Int(minutes)) minutes") { $0.player.setSleep(.remaining(minutes * 60)) }
        case 20: act("sleep at the end of the chapter") { $0.player.sleepAtEndOfChapter() }
        case 21:
            act("no sleep timer") { [unowned self] in
                $0.player.setSleep(.off)
                // Switched off by a tap, it has not run out.
                sleepWasSet = false
            }
        case 22:
            moves += 1
            act("go back") { $0.player.goBack() }
        case 23:
            guard let book = player.session?.libraryItemId else { break }
            let place = player.elapsed
            act("bookmark") { app in
                let model = BookmarksModel(bookID: book, api: app.client)
                await model.load()
                await model.add(at: place, title: "Here")
                if let first = model.bookmarks.first { await model.rename(first, to: "There") }
                if model.bookmarks.count > 5 { await model.delete(model.bookmarks[0]) }
            }
        case 24:
            let words = tapping.pick(["", "", "made", "author 8", "99"])
            let filter = tapping.pick(ProgressFilter.allCases), sort = tapping.pick(BookSort.allCases)
            act("search, filter and sort") {
                $0.library.search = words
                $0.library.filter = filter
                $0.library.sort = sort
                _ = $0.library.shown.count
            }
        case 25 where tapping.chance(40):
            let length = tapping.pick(PlaybackSettings.skips), speed = tapping.pick(BookSpeeds.choices), isOn = tapping.chance(50)
            act("other settings") {
                $0.player.settings.skipBack = length
                $0.player.settings.skipForward = length
                $0.player.settings.newBookSpeed = speed
                $0.player.settings.isBarLocked = isOn
            }
        case 25: act("pulls to refresh") { await $0.library.load() }
        case 26:
            let index = tapping.roll(2)
            act("other library") { if $0.library.libraries.count > index { await $0.library.choose($0.library.libraries[index]) } }
        case 27:
            let book = aBook()
            act("downloads \(book)") { app in
                if app.downloads.isDownloaded(book) { return }
                if let whole = try? await app.client.book(book) { await app.downloads.download(whole, client: app.client) }
            }
        case 28:
            let book = aBook()
            // Taking away the files under a book that is playing is a different story.
            guard book != player.session?.libraryItemId, book != wantedBook else { break }
            act("removes the download of \(book)") { app in
                if app.downloads.isDownloaded(book) { app.downloads.delete(book) } else { await app.downloads.cancel(book) }
            }
        case 30:
            let book = aBook()
            act("adds \(book) to Up Next") { await $0.upNext.add([book]) }
        case 31:
            let picks = app.upNext.picked.map(\.id)
            guard let book = picks.last else { break }
            act("moves \(book) to the front, or off") { [tidies = tapping.chance(50)] in
                if tidies { await $0.upNext.remove([book]) } else { await $0.upNext.move(from: [$0.upNext.picked.count - 1], to: 0) }
            }
        case 32, 33:
            guard player.duration > 0 else { break }
            moves += 1
            let to = player.duration - tapping.between(1, 40)
            act("scrub to the last seconds") { $0.player.seek(to: to) }
        case 34: act("sleep in a minute") { $0.player.sleep(inMinutes: 1) }
        case 35: act("sleep some chapters ahead") { $0.player.sleep(atEndOf: 3) }
        case 36: act("five more minutes") { $0.player.addSleepTime() }
        case 37: act("shakes the phone") { $0.shake.shake() }
        case 38:
            guard let lines = player.history?.lines, !lines.isEmpty else { break }
            let line = tapping.pick(lines)
            moves += 1
            act("back to \(Int(line.from)) in the history") { $0.player.go(to: line) }
        case 39: finish()
        case 40:
            guard let book = player.session?.libraryItemId else { break }
            wantsSound = false
            act("takes \(book) off Continue Listening") { app in
                _ = await app.library.removeFromContinueListening(book, player: app.player, client: app.client)
            }
        default:
            wantsSound = false
            act("stops the book") { await $0.player.stop() }
        }
    }

    /// The player asks what follows only when a book is over.
    private func bookEnded(next: String?) {
        booksEnded += 1
        lastUpset = time.seconds
        note("the book ends, next \(next ?? "nothing")")
        if next == nil { wantsSound = false } else { wantedBook = next }
    }

    /// Marks the book as finished, and often thinks better of it while Undo is still there.
    private func finish() {
        let isUndone = tapping.chance(60), wait = tapping.between(0.05, 8)
        wantsSound = false
        moves += 1
        act("marks as finished") { [unowned self] app in
            await app.finish.markFinished()
            // Played again, a finished book starts at its beginning.
            if let marked = app.finish.marked { left[marked.bookID]?.moves = -1 }
            await pass(wait)
            guard isUndone, app === self.app, let marked = app.finish.marked else { return app.finish.forget() }
            lastTouch = time.seconds
            moves += 1
            note("undoes that")
            if app.player.session?.libraryItemId != marked.bookID { left[marked.bookID] = Left(place: marked.place, moves: moves) }
            await app.finish.undo()
        }
    }

    // MARK: Looking, once a second

    private func look() {
        let player = app.player, now = time.seconds
        let isCalm = now - lastTouch > Limits.calm && now - lastUpset > Limits.calm
        if app.isDownloading { lastUpset = now }
        lookAtPlace(player, now, isCalm)
        if app.engine.isSounding {
            heard += 1
            if !player.isPlaying, isCalm { fault("sound while paused", "") }
        }
        let left = player.isPlaying ? player.secondsToSleep ?? .infinity : .infinity
        if app.engine.volume < 1, left > SleepRules.fade { fault("soft with no reason", "volume \(app.engine.volume)") }
        if app.shake.isOn, left > SleepRules.shakeTime { fault("watching for shakes too early", "") }
        if player.failure != seenFailure {
            seenFailure = player.failure
            if let reason = seenFailure { reasons[reason, default: 0] += 1 }
        }
        lookAtWish(player, now, isCalm)
        // The sleep timer, a call or the book's end: the place goes out once more then.
        if wasPlaying, !player.isPlaying { lastUpset = now }
        wasPlaying = player.isPlaying
        count(player, now, isCalm)
    }

    private func lookAtPlace(_ player: Player, _ now: Double, _ isCalm: Bool) {
        if let followed {
            let row = server.rows[followed]
            let isHere = player.session?.libraryItemId == followed
            let line = "\(player.session?.id ?? "") server \(row.map { "\(Int($0.time))\($0.isFinished ? " finished" : "")" } ?? "nothing")"
            if line != lastLine || (isHere && abs(player.elapsed - seenPlace) > 5) {
                print("\(clock(now)) \(line)\(isHere ? ", here \(Int(player.elapsed))" : "")")
                lastLine = line
            }
        }
        defer {
            seenSession = player.session?.id
            seenPlace = player.elapsed
            seenAt = now
        }
        guard let session = player.session else { return }
        let book = session.libraryItemId
        if session.id != seenSession, let left = left[book], left.moves == moves, !movedElsewhere.contains(book),
           server.book(book).duration - left.place > 15 {
            let slack = left.wasClosed ? Limits.placeAfterClosing * 3 : Limits.place + 3
            // Play goes back a little after a stop, and forward never.
            if player.elapsed - left.place > slack || left.place - player.elapsed > slack + Limits.rewind {
                fault("a place lost", "\(book): left at \(Int(left.place)), opened at \(Int(player.elapsed))")
            }
        } else if session.id == seenSession, isCalm, !movedElsewhere.contains(book) {
            let step = player.elapsed - seenPlace
            // One look may miss a second of sound, and the next one sees two.
            if step < -0.5 || step > (now - seenAt + 1) * player.speed + 1 {
                fault("the place jumped", "\(book): \(Int(seenPlace)) to \(Int(player.elapsed)) with nobody touching it")
            }
        }
        if player.movedFrom != nil || (session.id != seenSession && isCalm) { movedElsewhere.remove(book) }
        left[book] = Left(place: player.elapsed, moves: moves)
    }

    private func lookAtWish(_ player: Player, _ now: Double, _ isCalm: Bool) {
        if player.isPlaying, player.isWaiting, server.weather == .good {
            silentSince = silentSince ?? now
        } else {
            silentSince = nil
        }
        // The book asked for could not be had, and the one before it stays as it was.
        if let failed = player.failed, failed.bookID == wantedBook, let loaded = player.session?.libraryItemId, loaded != failed.bookID {
            wantedBook = loaded
            wantsSound = player.isPlaying
        }
        // Reasons to stop that the person can see.
        // Asleep, the book stays loaded. With none, it was over, and another may have been asked for since.
        let hasRunOut = sleepWasSet && player.sleep == .off && !player.isPlaying && player.session != nil
        let hasFailed = player.failed.map { $0.bookID == player.session?.libraryItemId || player.session == nil } ?? false
        if wantsSound, (hasFailed && now - lastTouch > 2) || hasRunOut {
            wantsSound = false
        }
        sleepWasSet = player.sleep != .off
        guard isCalm else { return }
        if let since = silentSince, now - since > Limits.silence {
            silentSince = now
            fault("silent with a good connection", "\(Int(now - since)) s, and the button says Pause")
        }
        if wantsSound, !player.isPlaying {
            wantsSound = false
            fault("stopped with no reason shown", "session \(player.session?.libraryItemId ?? "none")")
        } else if !wantsSound, player.isPlaying {
            wantsSound = true
            fault("plays though nobody asked", player.session?.libraryItemId ?? "")
        } else if player.isPlaying, let wantedBook, player.session?.libraryItemId != wantedBook {
            fault("plays the wrong book", "asked for \(wantedBook), plays \(player.session?.libraryItemId ?? "none")")
            self.wantedBook = player.session?.libraryItemId
        }
    }
    private var sleepWasSet = false, wasPlaying = false

    private func count(_ player: Player, _ now: Double, _ isCalm: Bool) {
        let asked = server.asked - last.asked, rounds = time.rounds - last.rounds
        if player.isPlaying {
            secondsPlaying += 1
            callsPlaying += asked
        }
        // Both looks in peace, so what a tap or a new connection sets off is not in it.
        let isPaused = !player.isPlaying && isCalm && !isComingHome
        if isPaused, wasPaused {
            if asked > 0 {
                if followed != nil { print("\(clock(now)) PAUSED \(Int(now - lastTouch)) s after a tap, \(Int(now - lastUpset)) s after a change, \(server.weather): \(server.askedByPath.filter { $0.value > last.paths[$0.key, default: 0] }.keys.sorted())") }
                for (path, count) in server.askedByPath where count > last.paths[path, default: 0] {
                    pathsPaused[path, default: 0] += count - last.paths[path, default: 0]
                }
            }
            if Int(now) % 10 == 0 {
                let written = lastWrite()
                if let before = writtenBefore, written != before { writesPaused += 1 }
                writtenBefore = written
            }
            secondsPaused += 1
            callsPaused += asked
            roundsPaused += rounds
            for (what, count) in app.redraws { redrawsPaused[what, default: 0] += count - last.redraws[what, default: 0] }
        }
        if !isPaused { writtenBefore = nil }
        wasPaused = isPaused
        last = (server.asked, app.redraws, time.rounds, server.askedByPath)
    }
    private var wasPaused = false
    private var writtenBefore: Int?

    /// When anything was last written down about listening.
    private func lastWrite() -> Int {
        var info = stat()
        stat(store.listening.folder.path(percentEncoded: false), &info)
        return info.st_mtimespec.tv_sec * 1_000_000_000 + info.st_mtimespec.tv_nsec
    }

    // MARK: Telling

    /// A book to tell everything about, as it happens.
    var followed: String? { didSet { server.isTalkative = followed != nil } }
    private var lastLine = ""

    private func note(_ what: String) {
        if followed != nil { print("\(clock(time.seconds))   \(what) (\(app.player.session?.libraryItemId ?? "no book"))") }
        story.append("\(clock(time.seconds)) \(what)\(app.player.session.map { " [\($0.libraryItemId) \(Int(app.player.elapsed)) \(app.player.isPlaying ? "playing" : "paused")]" } ?? "")")
        if story.count > 40 { story.removeFirst(story.count - 40) }
    }

    func fault(_ kind: String, _ detail: String) {
        faults.append(Fault(kind: kind, detail: detail, seed: seed, at: time.seconds, story: story))
    }

    func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

extension OfflinePlayback {
    /// Plays, closings and calls held in memory. For a look from outside with nothing going on.
    nonisolated var leftovers: Int {
        Mirror(reflecting: self).children.filter { ["plays", "closings", "running"].contains($0.label) }
            .reduce(0) { $0 + Mirror(reflecting: $1.value).children.count }
    }
}
