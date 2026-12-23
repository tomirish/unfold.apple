import Foundation

/// What the sleep timer offers and how it behaves. `Player` runs it.
public enum SleepRules {
    /// The lengths offered, in minutes, and what the listener may choose instead.
    public static let minutes = [5, 10, 15, 30, 45, 60], ownMinutes = 1...720
    /// What Add 5 Minutes and a shake add, in seconds.
    public static let extra = 300.0
    /// The sound gets softer over the last seconds, and a shake counts in the last two minutes: the
    /// turning over in bed before that must not keep the book going all night.
    static let fade = 30.0, shakeTime = 120.0

    /// How loud the sound is with so much left of a fade. People hear a doubling as one step, so an
    /// even slope would sound like nothing at first and then like a drop.
    static func volume(_ left: Double, of fade: Double) -> Double {
        guard fade > 0, left > 0 else { return 0 }
        let share = min(1, left / fade)
        return share * share
    }

    /// How far to go back at the next Play: the longer of the rewind for having been away and the one
    /// after sleep, never both.
    static func rewind(away: Double, afterSleep: Double) -> Double { max(away, afterSleep) }
}

/// The end of a chapter ahead, for the timer to stop at.
public struct ChapterEnd: Equatable, Sendable, Identifiable {
    /// 1 for the chapter playing, 2 for the one after it.
    public let count: Int
    public let title: String
    /// Until then, at the speed now.
    public let secondsLeft: Double

    public var id: Int { count }
}

extension SleepTimer {
    /// The listener, or another device, moved the place to this chapter. Beyond the one it was to
    /// stop after, it stops after this one: a jump must not stop the book.
    func moved(to chapter: Int?) -> SleepTimer {
        guard case .endOfChapter(let armed) = self, let chapter, chapter > armed else { return self }
        return .endOfChapter(chapter)
    }

    /// In another book the end of a chapter is the end of the one playing there.
    func inAnotherBook(at chapter: Int?) -> SleepTimer {
        guard case .endOfChapter = self else { return self }
        return .endOfChapter(chapter ?? 0)
    }

    /// Where the chapter it stops after ends, when another one follows.
    func end(in chapters: [Chapter]) -> Double? {
        guard case .endOfChapter(let armed) = self, chapters.indices.contains(armed + 1) else { return nil }
        return chapters[armed + 1].start
    }
}

extension Player {
    /// Seconds of listening until the sleep timer stops the book, at the speed now. Nil when it is off.
    public var secondsToSleep: Double? {
        switch sleep {
        case .off: nil
        case .remaining(let left): left
        case .endOfChapter: timeLeft(from: elapsed, to: sleep.end(in: chapters) ?? duration)
        }
    }

    /// The ends of this chapter and the next ones, as far as the book has them.
    public func chapterEnds(_ most: Int = 3) -> [ChapterEnd] {
        guard let current = chapterIndex else { return [] }
        return chapters[current...].prefix(most).enumerated().map { ahead, chapter in
            let end = SleepTimer.endOfChapter(current + ahead).end(in: chapters) ?? duration
            return ChapterEnd(count: ahead + 1, title: chapter.title, secondsLeft: timeLeft(from: elapsed, to: end))
        }
    }

    /// Stops at the end of this chapter (1), of the next one (2), and so on, or with the book.
    public func sleep(atEndOf count: Int) {
        guard let current = chapterIndex else { return }
        setSleep(.endOfChapter(min(current + max(1, count), chapters.count) - 1))
    }

    /// Stops after this many minutes of listening, a length of the listener's own.
    public func sleep(inMinutes minutes: Int) {
        let range = SleepRules.ownMinutes
        setSleep(.remaining(Double(min(max(minutes, range.lowerBound), range.upperBound) * 60)))
    }

    /// Five more minutes on a timer that runs. At the end of a chapter it goes on counting time from then.
    public func addSleepTime() {
        if let left = secondsToSleep { setSleep(.remaining(left + SleepRules.extra)) }
    }
}
