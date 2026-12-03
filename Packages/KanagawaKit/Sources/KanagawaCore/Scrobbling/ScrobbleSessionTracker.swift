import Foundation

public struct ScrobbleSessionTracker: Sendable {
    public private(set) var activeTrackID: String?
    public private(set) var startedAt: Date?
    public private(set) var lastPosition: TimeInterval = 0
    public private(set) var accumulatedSeconds: TimeInterval = 0
    public private(set) var hasSentPlayingNow = false
    public private(set) var hasScrobbled = false

    public init() {}

    @discardableResult
    public mutating func start(trackID: String, duration: TimeInterval?, now: Date = Date()) -> Bool {
        activeTrackID = trackID
        startedAt = now
        lastPosition = 0
        accumulatedSeconds = 0
        hasScrobbled = false
        hasSentPlayingNow = true
        return true
    }

    public mutating func update(
        trackID: String,
        position: TimeInterval,
        duration: TimeInterval?,
        isPlaying: Bool
    ) -> (listenedAt: Int, watchedSeconds: Int)? {
        guard activeTrackID == trackID else {
            return nil
        }

        if isPlaying, position > lastPosition {
            let delta = position - lastPosition
            if delta <= 5.0 {
                accumulatedSeconds += delta
            }
        }
        lastPosition = max(0, position)

        let threshold = Self.scrobbleThreshold(for: duration)
        guard !hasScrobbled, accumulatedSeconds >= threshold else {
            return nil
        }

        hasScrobbled = true
        let timestamp = Int((startedAt ?? Date()).timeIntervalSince1970)
        return (timestamp, max(1, Int(accumulatedSeconds.rounded())))
    }

    public mutating func finish(
        trackID: String,
        duration: TimeInterval?
    ) -> (listenedAt: Int, watchedSeconds: Int)? {
        guard activeTrackID == trackID, !hasScrobbled else {
            return nil
        }
        guard accumulatedSeconds >= 10 else {
            return nil
        }
        hasScrobbled = true
        let timestamp = Int((startedAt ?? Date()).timeIntervalSince1970)
        return (timestamp, max(1, Int(accumulatedSeconds.rounded())))
    }

    public mutating func reset() {
        activeTrackID = nil
        startedAt = nil
        lastPosition = 0
        accumulatedSeconds = 0
        hasSentPlayingNow = false
        hasScrobbled = false
    }

    public static func scrobbleThreshold(for duration: TimeInterval?) -> TimeInterval {
        if let duration, duration > 0 {
            return min(max(duration * 0.5, 10), 240)
        }
        return 30
    }
}
