import Foundation
import KanagawaCore
import Observation

@MainActor
@Observable
final class ScrobbleStore {
    private static let configDefaultsKey = "kanagawa.scrobbleConfig"
    private static let maxPendingListens = 200

    var config: ScrobbleConfig {
        didSet {
            persistConfig()
        }
    }

    var listenBrainzToken: String {
        didSet {
            let value = listenBrainzToken
            Task { [tokenStore] in
                try? await tokenStore.saveToken(value)
            }
        }
    }

    private(set) var pendingCount = 0
    private(set) var lastScrobbledSummary: String?
    private(set) var lastErrorMessage: String?
    private(set) var isTestingConnection = false

    private let backend: any MusicBackend
    private let client: ListenBrainzClient
    private let tokenStore: ScrobbleTokenStore
    private let pendingFileURL: URL

    @ObservationIgnored private var tracker = ScrobbleSessionTracker()
    @ObservationIgnored private var pendingListens: [PendingListen] = []
    @ObservationIgnored private var isFlushingPending = false

    init(
        backend: any MusicBackend,
        client: ListenBrainzClient = ListenBrainzClient(),
        tokenStore: ScrobbleTokenStore = ScrobbleTokenStore(),
        pendingFileURL: URL? = nil
    ) {
        self.backend = backend
        self.client = client
        self.tokenStore = tokenStore

        if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(ScrobbleConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = ScrobbleConfig()
        }

        if let pendingFileURL {
            self.pendingFileURL = pendingFileURL
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.pendingFileURL = caches
                .appendingPathComponent("KanagawaScrobble", isDirectory: true)
                .appendingPathComponent("pending.json")
        }

        self.listenBrainzToken = ""
        loadPendingListens()

        Task { [weak self] in
            guard let self else { return }
            if let loaded = await self.tokenStore.loadToken() {
                self.listenBrainzToken = loaded
            }
        }
    }

    @discardableResult
    func testListenBrainzConnection() async -> Result<String?, Error> {
        isTestingConnection = true
        lastErrorMessage = nil
        defer { isTestingConnection = false }

        do {
            let username = try await client.validateToken(
                listenBrainzToken,
                endpoint: config.listenBrainzEndpoint
            )
            config.listenBrainzUsername = username
            AppLogStore.shared.log(
                "ListenBrainz connection verified user=\(username ?? "unknown")",
                level: .info,
                category: "Scrobble"
            )
            return .success(username)
        } catch {
            lastErrorMessage = error.localizedDescription
            AppLogStore.shared.log(
                "ListenBrainz validation failed: \(error.localizedDescription)",
                level: .warning,
                category: "Scrobble"
            )
            return .failure(error)
        }
    }

    func retryPendingListens() async {
        await flushPendingIfNeeded()
    }

    func handleTrackStarted(
        _ track: Track,
        duration: TimeInterval?,
        streamContentKind: TrackContentKind? = nil,
        isrc: String? = nil
    ) {
        let resolvedDuration = duration ?? track.duration
        _ = tracker.start(trackID: track.id, duration: resolvedDuration)

        guard config.listenBrainzEnabled else { return }
        let kind = streamContentKind ?? track.contentKind
        guard config.allowsListenBrainzScrobble(contentKind: kind, isAudioTrack: track.isAudioTrack) else {
            AppLogStore.shared.log(
                "Skipped ListenBrainz playing_now kind=\(kind?.rawValue ?? "video/ugc") track=\(track.id)",
                level: .debug,
                category: "Scrobble"
            )
            return
        }
        let token = listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }

        let endpoint = config.listenBrainzEndpoint
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.submitPlayingNow(
                    track: track,
                    duration: resolvedDuration,
                    isrc: isrc,
                    token: token,
                    endpoint: endpoint
                )
            } catch {
                AppLogStore.shared.log(
                    "ListenBrainz playing_now failed track=\(track.id): \(error.localizedDescription)",
                    level: .warning,
                    category: "Scrobble"
                )
            }
            await self.flushPendingIfNeeded()
        }
    }

    func handleProgress(
        track: Track,
        position: TimeInterval,
        duration: TimeInterval?,
        isPlaying: Bool,
        streamContentKind: TrackContentKind? = nil,
        isrc: String? = nil
    ) {
        let resolvedDuration = duration ?? track.duration
        guard let scrobble = tracker.update(
            trackID: track.id,
            position: position,
            duration: resolvedDuration,
            isPlaying: isPlaying
        ) else {
            return
        }
        dispatchScrobble(
            track: track,
            duration: resolvedDuration,
            listenedAt: scrobble.listenedAt,
            watchedSeconds: scrobble.watchedSeconds,
            streamContentKind: streamContentKind,
            isrc: isrc
        )
    }

    func handleTrackFinished(
        _ track: Track,
        duration: TimeInterval?,
        streamContentKind: TrackContentKind? = nil,
        isrc: String? = nil
    ) {
        let resolvedDuration = duration ?? track.duration
        guard let scrobble = tracker.finish(trackID: track.id, duration: resolvedDuration) else {
            return
        }
        dispatchScrobble(
            track: track,
            duration: resolvedDuration,
            listenedAt: scrobble.listenedAt,
            watchedSeconds: scrobble.watchedSeconds,
            streamContentKind: streamContentKind,
            isrc: isrc
        )
    }

    func handleStopped() {
        tracker.reset()
    }

    private func dispatchScrobble(
        track: Track,
        duration: TimeInterval?,
        listenedAt: Int,
        watchedSeconds: Int,
        streamContentKind: TrackContentKind?,
        isrc: String?
    ) {
        if config.youtubeHistoryEnabled {
            Task { [backend] in
                try? await backend.reportPlayback(
                    videoID: track.id,
                    watchedSeconds: watchedSeconds,
                    playlistID: nil
                )
            }
        }

        guard config.listenBrainzEnabled else { return }
        let kind = streamContentKind ?? track.contentKind
        guard config.allowsListenBrainzScrobble(contentKind: kind, isAudioTrack: track.isAudioTrack) else {
            AppLogStore.shared.log(
                "Skipped ListenBrainz listen kind=\(kind?.rawValue ?? "video/ugc") track=\(track.id)",
                level: .debug,
                category: "Scrobble"
            )
            return
        }
        let token = listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }

        let listen = PendingListen(
            trackID: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: duration,
            listenedAt: listenedAt,
            isrc: isrc
        )
        let endpoint = config.listenBrainzEndpoint

        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.submitListen(listen, token: token, endpoint: endpoint)
                self.lastScrobbledSummary = "\(listen.artist) — \(listen.title)"
                self.lastErrorMessage = nil
                AppLogStore.shared.log(
                    "Scrobbled listen track=\(listen.trackID) title=\"\(listen.title)\"",
                    level: .info,
                    category: "Scrobble"
                )
                await self.flushPendingIfNeeded()
            } catch ListenBrainzError.unauthorized {
                self.lastErrorMessage = ListenBrainzError.unauthorized.localizedDescription
                AppLogStore.shared.log(
                    "ListenBrainz scrobble unauthorized track=\(listen.trackID)",
                    level: .error,
                    category: "Scrobble"
                )
            } catch {
                self.enqueuePending(listen)
                self.lastErrorMessage = error.localizedDescription
                AppLogStore.shared.log(
                    "Queued listen offline track=\(listen.trackID): \(error.localizedDescription)",
                    level: .warning,
                    category: "Scrobble"
                )
            }
        }
    }

    private func flushPendingIfNeeded() async {
        guard config.listenBrainzEnabled, !isFlushingPending, !pendingListens.isEmpty else { return }
        let token = listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }

        isFlushingPending = true
        defer { isFlushingPending = false }

        let batch = pendingListens
        do {
            try await client.submitBatch(batch, token: token, endpoint: config.listenBrainzEndpoint)
            pendingListens.removeFirst(min(batch.count, pendingListens.count))
            persistPendingListens()
            lastErrorMessage = nil
            AppLogStore.shared.log(
                "Flushed \(batch.count) queued ListenBrainz listen(s)",
                level: .info,
                category: "Scrobble"
            )
        } catch {
            lastErrorMessage = error.localizedDescription
            AppLogStore.shared.log(
                "Failed to flush \(batch.count) queued listen(s): \(error.localizedDescription)",
                level: .warning,
                category: "Scrobble"
            )
        }
    }

    private func enqueuePending(_ listen: PendingListen) {
        pendingListens.append(listen)
        if pendingListens.count > Self.maxPendingListens {
            pendingListens.removeFirst(pendingListens.count - Self.maxPendingListens)
        }
        persistPendingListens()
    }

    private func loadPendingListens() {
        guard let data = try? Data(contentsOf: pendingFileURL),
              let decoded = try? JSONDecoder().decode([PendingListen].self, from: data) else {
            pendingListens = []
            pendingCount = 0
            return
        }
        pendingListens = decoded
        pendingCount = decoded.count
    }

    private func persistPendingListens() {
        pendingCount = pendingListens.count
        let dir = pendingFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if pendingListens.isEmpty {
            try? FileManager.default.removeItem(at: pendingFileURL)
            return
        }
        if let data = try? JSONEncoder().encode(pendingListens) {
            try? data.write(to: pendingFileURL, options: .atomic)
        }
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }
}
