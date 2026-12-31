/// How lengths and time left read on screen: "16 h 10 min", "45 min", "3 h 12 min left". A time keeps to one line:
/// the spaces in it don't break.
public enum DurationText {
    public static func length(_ seconds: Double) -> String {
        let (h, m) = parts(seconds)
        return h == 0 ? "\(m)\u{a0}min" : m == 0 ? "\(h)\u{a0}h" : "\(h)\u{a0}h\u{a0}\(m)\u{a0}min"
    }

    /// Whole hours and minutes. Any listening at all is at least a minute.
    public static func parts(_ seconds: Double) -> (hours: Int, minutes: Int) {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return minutes == 0 && seconds > 0 ? (0, 1) : (minutes / 60, minutes % 60)
    }

    /// A plain time as a person would name it: "2 h", "90 min", "45 min".
    static func plain(_ seconds: Double) -> String {
        let (h, m) = parts(seconds)
        return h > 0 && m == 0 ? "\(h)\u{a0}h" : "\(h * 60 + m)\u{a0}min"
    }

    /// For tight places: "4 h 31 m", "42 min".
    public static func short(_ seconds: Double) -> String {
        let (h, m) = parts(seconds)
        return h > 0 && m > 0 ? "\(h)\u{a0}h\u{a0}\(m)\u{a0}m" : plain(seconds)
    }

    /// Over a bar: "50 m", "1 h 30", "2 h".
    public static func brief(_ seconds: Double) -> String {
        let (h, m) = parts(seconds)
        return h == 0 ? "\(m)\u{a0}m" : m == 0 ? "\(h)\u{a0}h" : "\(h)\u{a0}h\u{a0}\(m)"
    }

    /// For VoiceOver: "18 hours, 4 minutes".
    public static func spoken(_ seconds: Double) -> String {
        let (h, m) = parts(seconds)
        let hours = h == 1 ? "1 hour" : "\(h) hours", minutes = m == 1 ? "1 minute" : "\(m) minutes"
        return h == 0 ? minutes : m == 0 ? hours : "\(hours), \(minutes)"
    }

    /// How long the listener still takes to the end, at the speed the book is heard at. A book not begun has
    /// its length, which no speed changes.
    public static func left(duration: Double, progress: MediaProgress?, speed: Double) -> String {
        guard let progress, progress.isFinished || progress.isBegun else { return length(duration) }
        return progress.isFinished ? "Finished" : left(duration: duration, place: progress.currentTime, speed: speed)
    }

    /// The same of a book in a player or a widget, at its place. "0 min left" says nothing: at its very end it is finished.
    public static func left(duration: Double, place: Double, speed: Double) -> String {
        guard place > 0 else { return length(duration) }
        return place < duration ? length((duration - place) / speed) + " left" : "Finished"
    }

    /// The line every player has, in the car too: "91% · 1 h 18 min left", the length alone at the very beginning, and
    /// the percent alone at the very end.
    public static func heardAndLeft(duration: Double, place: Double, speed: Double) -> String {
        let left = left(duration: duration, place: place, speed: speed)
        guard place > 0 else { return left }
        return place < duration ? "\(Int(place / duration * 100))% · \(left)" : "100%"
    }

    /// For a book's own page: "16 h 10 min · 3 h 12 min left", and the length once for a book not begun.
    public static func lengthAndLeft(duration: Double, progress: MediaProgress?, speed: Double) -> String {
        let length = length(duration), left = left(duration: duration, progress: progress, speed: speed)
        return left == length ? length : "\(length) · \(left)"
    }

    /// A clock reading for the scrubber: "12:58:03", or "4:05" under an hour.
    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }
}
