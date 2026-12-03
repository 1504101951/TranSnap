import CoreMedia

enum RecordingPlayback {
    static func range(trim: CMTimeRange?, duration: Double) -> CMTimeRange {
        trim ?? CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 60000))
    }

    static func restartsFromStart(current: Double, range: CMTimeRange, duration: Double) -> Bool {
        let start = range.start.seconds.isFinite ? max(0, range.start.seconds) : 0
        let end = range.end.seconds.isFinite ? max(start, range.end.seconds) : duration
        return current < start - 0.05 || current >= end - 0.05
    }

    static func clampedSeek(_ seconds: Double, duration: Double) -> Double {
        min(max(0, seconds.isFinite ? seconds : 0), max(0, duration))
    }

    static func position(_ seconds: Double) -> Double {
        seconds.isFinite && seconds > 0 ? seconds : 0
    }

    static func trimmedRange(start: CMTime, end: CMTime, duration: CMTime) -> CMTimeRange? {
        start <= .zero && end >= duration ? nil : CMTimeRange(start: start, end: end)
    }
}
