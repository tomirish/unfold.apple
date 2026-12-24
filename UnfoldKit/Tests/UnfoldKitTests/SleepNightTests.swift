import Foundation
import Testing
@testable import UnfoldKit

/// The rule alone: the clock on the phone, the hours, and what holds it back.
struct SleepNightRuleTests {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let settings = SleepSettings(defaults: UserDefaults(suiteName: "unfold-night-\(UUID().uuidString)")!)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, in zone: TimeZone? = nil) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone ?? newYork
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func starts(_ hours: NightHours, at now: Date, in zone: TimeZone? = nil, timer: SleepTimer = .off, inCar: Bool = false,
                        turnedOffAt: Date? = nil) -> Bool {
        hours.startTimer(at: now, in: zone ?? newYork, timer: timer, isInCar: inCar, turnedOffAt: turnedOffAt)
    }

    @Test func everyMinuteOfADay() {
        let midnight = date(2026, 6, 10, 0)
        for (hours, expected) in [(NightHours(from: 1320, until: 360), { $0 >= 1320 || $0 < 360 }), (NightHours(from: 780, until: 900), { $0 >= 780 && $0 < 900 }),
                                  (NightHours(from: 0, until: 360), { $0 < 360 }), (NightHours(from: 1320, until: 0), { $0 >= 1320 }),
                                  // The same time twice is all the way round.
                                  (NightHours(from: 1320, until: 1320), { _ in true })] as [(NightHours, (Int) -> Bool)] {
            for minute in 0..<1440 {
                #expect(starts(hours, at: midnight.addingTimeInterval(Double(minute) * 60 + 59)) == expected(minute), "\(hours) at \(minute)")
            }
        }
    }

    /// The clock on the phone decides, through the hour that is missing and the one that comes twice.
    @Test(arguments: [(3, 8, 1380), (11, 1, 1500)]) func theDaysTheClockChanges(month: Int, day: Int, length: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let midnight = date(2026, month, day, 0)
        #expect(calendar.date(byAdding: .day, value: 1, to: midnight) == midnight.addingTimeInterval(Double(length) * 60))
        for hours in [NightHours(from: 1320, until: 360), NightHours(from: 150, until: 420), NightHours(from: 75, until: 105)] {
            for minute in 0..<length {
                let now = midnight.addingTimeInterval(Double(minute) * 60)
                let clock = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
                #expect(starts(hours, at: now) == hours.contains(clock))
            }
        }
        // Turned off the evening before, it stays off all that night and is back the next.
        let hours = NightHours(from: 1320, until: 360), off = date(2026, month, day, 0).addingTimeInterval(-3600)
        for minute in 0..<length {
            let now = midnight.addingTimeInterval(Double(minute) * 60)
            #expect(starts(hours, at: now, turnedOffAt: off) == (calendar.component(.hour, from: now) >= 22))
        }
    }

    @Test func aTimerThatRunsAndTheCarHoldItBack() {
        let hours = NightHours(from: 1320, until: 360), now = date(2026, 6, 10, 23)
        #expect(starts(hours, at: now))
        #expect(!starts(hours, at: now, timer: .remaining(5)) && !starts(hours, at: now, timer: .endOfChapter(0)))
        #expect(!starts(hours, at: now, inCar: true))
    }

    @Test func turnedOffItIsOffUntilTheNextFrom() {
        let hours = NightHours(from: 1320, until: 360), off = date(2026, 6, 10, 23)
        #expect(!starts(hours, at: date(2026, 6, 10, 23, 1), turnedOffAt: off))
        #expect(!starts(hours, at: date(2026, 6, 11, 5, 59), turnedOffAt: off))
        #expect(starts(hours, at: date(2026, 6, 11, 22), turnedOffAt: off))
        // After midnight it is still the same night.
        #expect(!starts(hours, at: date(2026, 6, 11, 3), turnedOffAt: date(2026, 6, 11, 1)))
        #expect(starts(hours, at: date(2026, 6, 11, 22), turnedOffAt: date(2026, 6, 11, 1)))
        // In the evening, before From, it was another timer that was turned off.
        #expect(starts(hours, at: date(2026, 6, 10, 22), turnedOffAt: date(2026, 6, 10, 21, 59)))
        // All the way round, a night is a day long.
        let always = NightHours(from: 1320, until: 1320)
        #expect(!starts(always, at: date(2026, 6, 11, 21, 59), turnedOffAt: off) && starts(always, at: date(2026, 6, 11, 22), turnedOffAt: off))
        // A clock set wrong does not keep it off for good.
        #expect(starts(hours, at: date(2026, 6, 10, 23), turnedOffAt: date(2030, 1, 1, 23)))
    }

    /// Turned off at one in the night in Tokyo; the evening in Los Angeles, on the day before, is another night.
    @Test func inAnotherTimeZoneItGoesByTheClockThere() {
        let hours = NightHours(from: 1320, until: 360)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!, losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let off = date(2026, 6, 11, 1, in: tokyo), evening = date(2026, 6, 10, 22, in: losAngeles)
        #expect(!starts(hours, at: evening, in: tokyo) && starts(hours, at: evening, in: losAngeles))
        #expect(starts(hours, at: evening, in: losAngeles, turnedOffAt: off))
    }

    @Test func theSettingsAreOffAtFirstAndKept() {
        #expect(!settings.isNightOn && settings.night == NightHours(from: 1320, until: 360) && settings.nightMinutes == 30 && settings.turnedOffAt == nil)
        settings.isNightOn = true
        settings.night = NightHours(from: 1395, until: 0)
        settings.nightMinutes = 0
        settings.turnedOffAt = Date(timeIntervalSince1970: 5)
        #expect(settings.isNightOn && settings.night == NightHours(from: 1395, until: 0) && settings.nightMinutes == 0)
        #expect(settings.turnedOffAt == Date(timeIntervalSince1970: 5))
        #expect(SleepSettings.nightLengths == [5, 10, 15, 30, 45, 60, 0])
    }
}

/// The player at night, on a clock the test moves.
@MainActor
struct SleepNightTests {
    let rig = PlayerRig()

    init() { rig.sleep.isNightOn = true }

    /// On to the next time the phone's clock shows this.
    private func goTo(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, on clock: TestClock? = nil) {
        let clock = clock ?? rig.clock
        let next = Calendar.current.nextDate(after: clock.date, matching: DateComponents(hour: hour, minute: minute, second: second), matchingPolicy: .nextTime)!
        clock.advance(next.timeIntervalSince(clock.date))
    }

    private func playing(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, at place: Double = 0) async -> Player {
        goTo(hour, minute, second)
        rig.api.startAt = place
        let player = rig.player()
        await player.play("book")
        return player
    }

    @Test func playAtNightStartsIt() async {
        let player = await playing(22, 40)
        #expect(player.sleep == .remaining(1800))
        #expect(player.nightStart?.at == rig.clock.date && player.nightStart?.minutes == 30 && player.nightStart?.from == 1320)
        await rig.listen(player, 10)
        #expect(player.sleep == .remaining(1790) && player.nightStart != nil)
    }

    @Test func notByDayAndNotWhenOff() async {
        #expect(await playing(21, 0).sleep == .off)
        rig.sleep.isNightOn = false
        #expect(await playing(23, 0).sleep == .off)
    }

    @Test func itStartsWhenTheClockReachesFromWhileABookPlays() async {
        let player = await playing(21, 59, 50)
        await rig.listen(player, 9)
        #expect(player.sleep == .off)
        await rig.listen(player, 1)
        #expect(player.sleep == .remaining(1800))
        await rig.listen(player, 1799)
        #expect(player.isPlaying)
        await rig.listen(player, 1)
        #expect(!player.isPlaying && player.sleep == .off && player.nightStart == nil)
    }

    /// Nothing happens at From while the book is paused; the next Play starts it.
    @Test func pausedNothingStarts() async {
        let player = await playing(21, 59, 50)
        await player.pause()
        await rig.listen(player, 60)
        #expect(player.sleep == .off && !rig.shake.isOn)
        await player.resume()
        #expect(player.sleep == .remaining(1800))
    }

    @Test func aThousandNights() async {
        rig.sleep.nightMinutes = 5
        rig.sleep.rewind = 0
        var dice = Dice(23)
        let player = rig.player(syncEvery: 1_000_000)
        goTo(12)
        for night in 0..<1000 {
            let hour = 22 + dice.roll(8)
            goTo(hour % 24, dice.roll(60), dice.roll(60))
            if night == 0 { await player.play("book") } else { await player.resume() }
            let start = rig.clock.seconds
            #expect(player.sleep == .remaining(300))
            while player.isPlaying, rig.clock.seconds - start < 400 {
                rig.clock.advance(1)
                await player.tick()
            }
            #expect(rig.clock.seconds - start == 300)
            goTo(12)
        }
    }

    @Test func turnedOffItStaysOffForTheNight() async {
        let player = await playing(22, 40)
        player.setSleep(.off)
        #expect(player.nightStart == nil)
        await rig.listen(player, 5)
        await player.pause()
        await player.resume()
        await player.play("other")
        #expect(player.sleep == .off)
        goTo(5, 59)
        await player.pause()
        await player.resume()
        #expect(player.sleep == .off)
        goTo(22)
        await rig.listen(player, 1)
        #expect(player.sleep == .remaining(1800))
    }

    @Test func turnedOffItStaysOffWhenUnfoldIsOpenedAgain() async {
        let clock = TestClock(), server = FakeServer(clock)
        server.addBook("book", tracks: [72000])
        let phone = Phone(server, clock)
        phone.sleep.isNightOn = true
        goTo(23, on: clock)
        await phone.player.play("book")
        #expect(phone.player.sleep == .remaining(1800))
        phone.player.setSleep(.off)
        await phone.relaunch()
        await phone.player.play("book")
        #expect(phone.player.sleep == .off)
        await phone.player.pause()
        goTo(22, on: clock)
        await phone.player.resume()
        #expect(phone.player.sleep == .remaining(1800))
    }

    /// Still in bed: the timer ran out, or the book was closed, and neither is turning it off.
    @Test func afterItStoppedTheBookPlayStartsItAgain() async {
        let player = await playing(22, 40)
        await rig.listen(player, 1800)
        #expect(!player.isPlaying && player.sleep == .off)
        await player.resume()
        #expect(player.sleep == .remaining(1800))
        await player.stop()
        await player.play("book")
        #expect(player.sleep == .remaining(1800) && rig.sleep.turnedOffAt == nil)
    }

    /// Nothing follows the book: the timer ends with it, and nobody turned it off.
    @Test func theEndOfTheLastBookIsNoTurningOff() async {
        let player = await playing(22, 40, at: 178)
        rig.engine.place = TrackPosition(track: 2, offset: 70)
        await player.handle(.trackEnded(2))
        #expect(player.session == nil && player.sleep == .off && player.nightStart == nil && rig.sleep.turnedOffAt == nil)
        await player.play("another")
        #expect(player.sleep == .remaining(1800))
    }

    @Test func aTimerOfYourOwnIsNeverReplaced() async {
        let player = await playing(21, 50)
        player.setSleep(.remaining(3600))
        await rig.listen(player, 900)
        #expect(player.sleep == .remaining(2700) && player.nightStart == nil)
        await player.pause()
        await player.resume()
        #expect(player.sleep == .remaining(2700))
        // One chosen while the other runs takes its place, and one with more time is the listener's.
        player.setSleep(.off)
        goTo(22)
        await rig.listen(player, 1)
        #expect(player.nightStart != nil)
        player.sleep(inMinutes: 45)
        #expect(player.sleep == .remaining(2700) && player.nightStart == nil)
    }

    @Test func fiveMoreMinutesMakeItTheListeners() async {
        let player = await playing(22, 40)
        player.addSleepTime()
        #expect(player.sleep == .remaining(2100) && player.nightStart == nil)
    }

    @Test func neverInTheCar() async {
        goTo(22, 40)
        let player = rig.player()
        player.isInCar = true
        await player.play("book")
        await rig.listen(player, 5)
        #expect(player.sleep == .off)
        // Out of the car with the book still playing.
        player.isInCar = false
        await rig.listen(player, 1)
        #expect(player.sleep == .remaining(1800))
        // Into the car: the one that started by itself must not stop the book there. That is no turning off.
        player.isInCar = true
        #expect(player.sleep == .off && player.nightStart == nil && rig.sleep.turnedOffAt == nil)
        player.sleep(inMinutes: 15)
        player.isInCar = false
        player.isInCar = true
        await rig.listen(player, 1)
        #expect(player.sleep == .remaining(899))
    }

    /// The next book of a series goes on with what is left; after the end of a chapter it has a new one.
    @Test func theNextBookOfASeries() async {
        rig.api.bookTracks = [AudioTrack(index: 1, duration: 180)]
        let player = await playing(22, 40, at: 170)
        player.nextBook = { _ in "next" }
        await rig.listen(player, 10)
        rig.engine.place.offset = 180
        await player.handle(.trackEnded(0))
        #expect(player.session?.libraryItemId == "next" && player.sleep == .remaining(1790) && player.nightStart != nil)
        goTo(21, 59)
        player.setSleep(.off)
        await rig.listen(player, 1)
        goTo(22)
        rig.engine.place.offset = 180
        await player.handle(.trackEnded(0))
        #expect(player.isPlaying && player.sleep == .remaining(1800))
    }

    @Test func atTheEndOfTheChapter() async {
        rig.sleep.nightMinutes = 0
        let player = await playing(22, 40, at: 48)
        #expect(player.sleep == .endOfChapter(0) && player.nightStart?.minutes == 0)
        _ = rig.engine.advance(3, lengths: FakePlaybackAPI.tracks.map(\.duration))
        await rig.listen(player, 1)
        #expect(!player.isPlaying && player.elapsed == 50)
        // Play goes back 30 seconds, into the chapter before. The one to hear is the one it stopped at.
        await player.resume()
        #expect(player.elapsed == 20 && player.sleep == .endOfChapter(1))
        await player.stop()
        player.setSleep(.remaining(1))
        rig.api.startAt = 50
        await player.play("book")
        await rig.listen(player, 1)
        await player.stop()
        await player.play("book")
        #expect(player.elapsed == 20 && player.sleep == .endOfChapter(1))
    }

    /// Paused by hand, what is left of it is for this night alone: in the morning it must not stop the book.
    @Test func whatIsLeftOfItIsForThisNight() async {
        let player = await playing(22, 40)
        await rig.listen(player, 600)
        await player.pause()
        await player.resume()
        #expect(player.sleep == .remaining(1200))
        await player.pause()
        goTo(8)
        await player.resume()
        #expect(player.sleep == .off && rig.sleep.turnedOffAt == nil)
        goTo(23)
        await rig.listen(player, 1)
        await player.pause()
        goTo(23)
        await player.resume()
        #expect(player.sleep == .remaining(1800))
        // One of the listener's own waits as long as it takes.
        player.sleep(inMinutes: 10)
        await player.pause()
        goTo(8)
        await player.resume()
        #expect(player.sleep == .remaining(600))
    }

    /// After Until it runs out all the same, over a call too.
    @Test func startedBeforeUntilItRunsOut() async {
        let player = await playing(5, 50)
        await rig.listen(player, 900)
        rig.engine.playing = false
        await player.handle(.stopped)
        await player.handle(.mayResume)
        #expect(player.isPlaying && player.sleep == .remaining(900))
        await rig.listen(player, 900)
        #expect(!player.isPlaying)
        await player.resume()
        #expect(player.sleep == .off)
    }
}
