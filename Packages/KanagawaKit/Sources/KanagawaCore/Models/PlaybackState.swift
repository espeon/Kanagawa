import Foundation

public enum PlaybackState: Equatable, Sendable {
    case idle
    case resolving(track: Track)
    case buffering(track: Track, position: TimeInterval)
    case playing(track: Track, position: TimeInterval, duration: TimeInterval)
    case paused(track: Track, position: TimeInterval, duration: TimeInterval)
    case interrupted(track: Track, position: TimeInterval, duration: TimeInterval)
    case failed(track: Track?, message: String)

    public var currentTrack: Track? {
        switch self {
        case .idle:
            nil
        case let .resolving(track),
             let .buffering(track, _),
             let .playing(track, _, _),
             let .paused(track, _, _),
             let .interrupted(track, _, _):
            track
        case let .failed(track, _):
            track
        }
    }

    public var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    public var position: TimeInterval {
        switch self {
        case .idle, .resolving, .failed:
            0
        case let .buffering(_, position),
             let .playing(_, position, _),
             let .paused(_, position, _),
             let .interrupted(_, position, _):
            position
        }
    }

    public var duration: TimeInterval {
        switch self {
        case let .playing(_, _, duration),
             let .paused(_, _, duration),
             let .interrupted(_, _, duration):
            return duration
        case let .buffering(track, _),
             let .resolving(track):
            return track.duration ?? 0
        case let .failed(track, _):
            return track?.duration ?? 0
        case .idle:
            return 0
        }
    }
}
