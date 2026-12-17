import Foundation
import KanagawaCore

#if compiler(>=6.4) && canImport(NowPlaying) && canImport(AVFAudio)
import AVFAudio
import NowPlaying
#if canImport(_NowPlaying_AppIntents)
import _NowPlaying_AppIntents
#endif

@available(iOS 27.0, macOS 27.0, *)
@available(iOSApplicationExtension, unavailable)
@Observable
@MainActor
final class KanagawaMediaSessionRepresentable: @MainActor MediaSessionRepresentable {
    nonisolated let id: String = "vg.nat.Kanagawa.session"
    var content: (any MediaContentRepresentable)?
    var playbackSnapshot: MediaPlaybackSnapshot?
    var commands: [MediaCommand] = []
}

@available(iOS 27.0, macOS 27.0, *)
@available(iOSApplicationExtension, unavailable)
@MainActor
final class NowPlayingSession27Bridge {
    private let representable = KanagawaMediaSessionRepresentable()
    private var session: MediaSession<KanagawaMediaSessionRepresentable>?
    private var cachedArtworkTrackID: String?
    private var cachedArtwork: Artwork?
    private weak var playbackStore: PlaybackStore?
    private weak var libraryStore: LibraryStore?

    func attach(playbackStore: PlaybackStore, libraryStore: LibraryStore?) {
        self.playbackStore = playbackStore
        self.libraryStore = libraryStore
        guard session == nil else { return }

        let created = MediaSession(representable)
        self.session = created
        Task { [weak self] in
            try? await created.requestToBecomeApplicationPrimary()
            #if os(iOS)
            try? await created.requestToBecomeSystemPrimary()
            #endif
            _ = self
        }
    }

    func update(
        track: Track?,
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        subtitleOverride: String?,
        repeatMode: RepeatMode
    ) {
        guard let track else {
            representable.content = nil
            representable.playbackSnapshot = MediaPlaybackSnapshot(state: .stopped)
            representable.commands = []
            return
        }

        let artwork: Artwork?
        if cachedArtworkTrackID == track.id {
            artwork = cachedArtwork
        } else {
            cachedArtworkTrackID = track.id
            if let artworkURL = track.artworkURL {
                let artworkID = "art-\(track.id)"
                let newArtwork = Artwork(id: artworkID) { _ in
                    let (data, _) = try await URLSession.shared.data(from: artworkURL)
                    return try ArtworkRepresentation(data: data)
                }
                cachedArtwork = newArtwork
                artwork = newArtwork
            } else {
                cachedArtwork = nil
                artwork = nil
            }
        }

        let cleanSubtitle = subtitleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (cleanSubtitle?.isEmpty == false ? cleanSubtitle : nil) ?? track.artist
        let album = (cleanSubtitle?.isEmpty == false ? "\(track.artist) · Kanagawa DJ" : nil) ?? track.album ?? ""
        let resolvedDuration: MediaDuration? = (duration.isFinite && duration > 0) ? .finite(duration) : nil

        representable.content = MusicContent(
            id: track.id,
            songTitle: track.title,
            artistName: artist,
            albumName: album,
            type: .audio,
            duration: resolvedDuration,
            artwork: artwork
        )

        representable.playbackSnapshot = MediaPlaybackSnapshot(
            state: isPlaying ? .playing(rate: 1.0) : .paused,
            defaultPlaybackRate: 1.0,
            elapsedTime: position,
            timestamp: Date()
        )

        let mappedRepeat: MediaCommand.RepeatMode = switch repeatMode {
        case .off: .off
        case .one: .one
        case .all: .all
        }
        let isSaved = libraryStore?.isTrackSaved(track.id) ?? false
        let currentTrack = track

        representable.commands = [
            .play { [weak self] in
                await MainActor.run { self?.playbackStore?.resume() }
            },
            .pause { [weak self] in
                await MainActor.run { self?.playbackStore?.pause() }
            },
            .togglePlayPause { [weak self] in
                await MainActor.run { self?.playbackStore?.togglePlayPause() }
            },
            .next { [weak self] in
                await MainActor.run { self?.playbackStore?.nextTrack() }
            },
            .previous { [weak self] in
                await MainActor.run { self?.playbackStore?.previousTrack() }
            },
            .seekToPosition { [weak self] targetTime in
                await MainActor.run { self?.playbackStore?.seek(to: targetTime) }
            },
            .changeRepeatMode(current: mappedRepeat, supported: MediaCommand.RepeatMode.allCases) { [weak self] newMode in
                await MainActor.run {
                    guard let store = self?.playbackStore else { return }
                    let desired: RepeatMode = switch newMode {
                    case .off: .off
                    case .one: .one
                    case .all: .all
                    @unknown default: .off
                    }
                    while store.queueState.repeatMode != desired {
                        store.cycleRepeatMode()
                    }
                }
            },
            .feedback(
                title: isSaved ? "Remove from Library" : "Love Track",
                shortTitle: isSaved ? "Loved" : "Love",
                status: isSaved ? .positive : .neutral
            ) { [weak self] _ in
                await MainActor.run {
                    self?.libraryStore?.toggleSaveTrack(currentTrack)
                }
            }
        ]
    }
}
#endif
