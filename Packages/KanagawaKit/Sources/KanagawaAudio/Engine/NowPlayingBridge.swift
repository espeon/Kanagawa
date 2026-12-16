import AVFAudio
import Foundation
import KanagawaCore
import MediaPlayer

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
public final class NowPlayingBridge {
    public struct Callbacks {
        public var onPlay: () -> Void
        public var onPause: () -> Void
        public var onTogglePlayPause: () -> Void
        public var onNext: () -> Void
        public var onPrevious: () -> Void
        public var onSeek: (TimeInterval) -> Void
        public var onInterruptionBegan: () -> Void
        public var onInterruptionEnded: (_ shouldResume: Bool) -> Void
        public var onRouteUnavailable: () -> Void

        public init(
            onPlay: @escaping () -> Void = {},
            onPause: @escaping () -> Void = {},
            onTogglePlayPause: @escaping () -> Void = {},
            onNext: @escaping () -> Void = {},
            onPrevious: @escaping () -> Void = {},
            onSeek: @escaping (TimeInterval) -> Void = { _ in },
            onInterruptionBegan: @escaping () -> Void = {},
            onInterruptionEnded: @escaping (Bool) -> Void = { _ in },
            onRouteUnavailable: @escaping () -> Void = {}
        ) {
            self.onPlay = onPlay
            self.onPause = onPause
            self.onTogglePlayPause = onTogglePlayPause
            self.onNext = onNext
            self.onPrevious = onPrevious
            self.onSeek = onSeek
            self.onInterruptionBegan = onInterruptionBegan
            self.onInterruptionEnded = onInterruptionEnded
            self.onRouteUnavailable = onRouteUnavailable
        }
    }

    private var callbacks: Callbacks
    private var observerTasks: [Task<Void, Never>] = []
    private var cachedArtworkTrackID: String?
    private var cachedArtwork: MPMediaItemArtwork?
    private var artworkFetchTask: Task<Void, Never>?

    public init(callbacks: Callbacks = Callbacks()) {
        self.callbacks = callbacks
    }

    public func updateCallbacks(_ callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    public func activate() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        observeAudioSessionNotifications()
        #endif
        registerRemoteCommands()
    }

    public func deactivate() {
        observerTasks.forEach { $0.cancel() }
        observerTasks.removeAll()
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    public func updateNowPlaying(
        track: Track?,
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        subtitleOverride: String? = nil
    ) {
        guard let track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        let cleanSubtitle = subtitleOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedArtist: String = if let cleanSubtitle, !cleanSubtitle.isEmpty {
            cleanSubtitle
        } else {
            track.artist
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: displayedArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let cleanSubtitle, !cleanSubtitle.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = "\(track.artist) · Kanagawa DJ"
        } else if let album = track.album {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if cachedArtworkTrackID == track.id, let cachedArtwork {
            info[MPMediaItemPropertyArtwork] = cachedArtwork
        } else if cachedArtworkTrackID != track.id {
            cachedArtworkTrackID = track.id
            cachedArtwork = nil
            fetchArtworkIfNeeded(for: track)
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        Self.bindCommand(center.playCommand) { [weak self] _ in
            Task { @MainActor in self?.callbacks.onPlay() }
            return .success
        }

        Self.bindCommand(center.pauseCommand) { [weak self] _ in
            Task { @MainActor in self?.callbacks.onPause() }
            return .success
        }

        Self.bindCommand(center.togglePlayPauseCommand) { [weak self] _ in
            Task { @MainActor in self?.callbacks.onTogglePlayPause() }
            return .success
        }

        Self.bindCommand(center.nextTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.callbacks.onNext() }
            return .success
        }

        Self.bindCommand(center.previousTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.callbacks.onPrevious() }
            return .success
        }

        Self.bindCommand(center.changePlaybackPositionCommand) { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = posEvent.positionTime
            Task { @MainActor in self?.callbacks.onSeek(target) }
            return .success
        }
    }

    nonisolated private static func bindCommand(
        _ command: MPRemoteCommand,
        handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
        command.isEnabled = true
        command.addTarget { event in
            handler(event)
        }
    }

    private func fetchArtworkIfNeeded(for track: Track) {
        artworkFetchTask?.cancel()
        guard let url = track.artworkURL else { return }

        artworkFetchTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            guard !Task.isCancelled else { return }
            #if os(iOS)
            guard let image = UIImage(data: data) else { return }
            let artwork = Self.makeArtwork(from: image)
            #elseif os(macOS)
            guard let image = NSImage(data: data) else { return }
            let artwork = Self.makeArtwork(from: image)
            #endif
            #if os(iOS) || os(macOS)
            guard let self, self.cachedArtworkTrackID == track.id else { return }
            self.cachedArtwork = artwork
            if var current = MPNowPlayingInfoCenter.default().nowPlayingInfo {
                current[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = current
            }
            #endif
        }
    }

    #if os(iOS)
    nonisolated private static func makeArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    #elseif os(macOS)
    nonisolated private static func makeArtwork(from image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    #endif

    #if os(iOS)
    private func observeAudioSessionNotifications() {
        observerTasks.forEach { $0.cancel() }
        observerTasks.removeAll()

        let interruptionTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                guard let userInfo = notification.userInfo,
                      let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                    continue
                }
                switch type {
                case .began:
                    self?.callbacks.onInterruptionBegan()
                case .ended:
                    let rawOptions = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                    self?.callbacks.onInterruptionEnded(options.contains(.shouldResume))
                @unknown default:
                    break
                }
            }
        }

        let routeTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                guard let userInfo = notification.userInfo,
                      let rawReason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
                    continue
                }
                if reason == .oldDeviceUnavailable {
                    self?.callbacks.onRouteUnavailable()
                }
            }
        }

        observerTasks = [interruptionTask, routeTask]
    }
    #endif
}
