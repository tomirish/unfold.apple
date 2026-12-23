/// A place in one track: which track (0-based, in play order) and how far into it.
public struct TrackPosition: Equatable, Sendable {
    public var track: Int
    public var offset: Double

    public init(track: Int, offset: Double) {
        self.track = track
        self.offset = offset
    }
}

/// A book's tracks laid end to end, so a time in the book finds its track and back.
public struct BookTimeline: Sendable, Equatable {
    public let tracks: [AudioTrack]

    public init(tracks: [AudioTrack]) {
        self.tracks = tracks
    }

    public var duration: Double { tracks.reduce(0) { $0 + $1.duration } }

    public func locate(_ bookTime: Double) -> TrackPosition {
        guard !tracks.isEmpty else { return TrackPosition(track: 0, offset: 0) }
        let time = min(max(0, bookTime), duration)
        var start = 0.0
        for (i, track) in tracks.enumerated() {
            if time < start + track.duration || i == tracks.count - 1 {
                return TrackPosition(track: i, offset: min(time - start, track.duration))
            }
            start += track.duration
        }
        return TrackPosition(track: tracks.count - 1, offset: tracks[tracks.count - 1].duration)
    }

    public func bookTime(of position: TrackPosition) -> Double {
        let before = tracks.prefix(max(0, min(position.track, tracks.count))).reduce(0) { $0 + $1.duration }
        return before + position.offset
    }
}
