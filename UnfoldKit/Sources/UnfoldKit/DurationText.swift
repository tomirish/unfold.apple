/// How lengths and time left read on screen: "16 h 10 min", "45 min", "3 h 12 min left".
public enum DurationText {
    public static func length(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(minutes == 0 && seconds > 0 ? 1 : m) min" }
        return "\(h) h \(m) min"
    }

    public static func left(duration: Double, progress: MediaProgress?) -> String {
        guard let progress else { return length(duration) }
        if progress.isFinished { return "Finished" }
        return length(max(0, duration - progress.currentTime)) + " left"
    }

    /// A clock reading for the scrubber: "12:58:03", or "4:05" under an hour.
    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }
}
