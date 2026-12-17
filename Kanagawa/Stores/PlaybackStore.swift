import Foundation
import KanagawaAudio
import KanagawaCore
import Observation

enum NowPlayingMode: Hashable {
    case artwork
    case lyrics
    case queue
}

@MainActor
@Observable
final class PlaybackStore {
    private(set) var playbackState: PlaybackState = .idle {
        didSet {
            let nextTrack = playbackState.currentTrack
            if currentTrack != nextTrack {
                currentTrack = nextTrack
            }
            let nextIsPlaying = playbackState.isPlaying
            if isPlaying != nextIsPlaying {
                isPlaying = nextIsPlaying
            }
            let nextFailure: String? = if case let .failed(_, message) = playbackState {
                message
            } else {
                nil
            }
            if failureMessage != nextFailure {
                failureMessage = nextFailure
            }
            if playbackState.position > 0 {
                lastKnownPosition = playbackState.position
            }
        }
    }
    private(set) var currentTrack: Track?
    private(set) var isPlaying = false
    private(set) var failureMessage: String?
    private(set) var queueState = QueueState()
    private(set) var activeStream: ResolvedStream?
    private(set) var lyricsResult: LyricsResult?
    private(set) var isLoadingLyrics = false
    private(set) var account: AccountProfile?
    private(set) var availableAccounts: [BrandAccount] = []
    private(set) var isRestoringSession = false
    private(set) var isSwitchingAccount = false
    private(set) var eqConfiguration: EQConfiguration

    var isNowPlayingPresented = false
    var isDJPagePresented = false
    var activeNowPlayingMode: NowPlayingMode = .artwork
    var isAdjustingPlayerControls = false
    @ObservationIgnored private var djLockScreenSubtitle: String?
    @ObservationIgnored private var djSubtitleClearTask: Task<Void, Never>?
    var isDJModeActive = false {
        didSet {
            syncPipelineCrossfadeDuration()
            if isDJModeActive && !oldValue {
                preloadNextIfNeeded()
            }
        }
    }
    var crossfadeMode: CrossfadeMode {
        didSet {
            UserDefaults.standard.set(crossfadeMode.rawValue, forKey: Self.crossfadeModeDefaultsKey)
            syncPipelineCrossfadeDuration()
        }
    }
    var djMixStyle: DJMixStyle {
        didSet {
            UserDefaults.standard.set(djMixStyle.rawValue, forKey: Self.djMixStyleDefaultsKey)
            syncPipelineCrossfadeDuration()
        }
    }
    var crossfadeDurationSeconds: Double {
        didSet {
            let clamped = min(max(crossfadeDurationSeconds, 1.0), 12.0)
            if clamped != crossfadeDurationSeconds {
                crossfadeDurationSeconds = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.crossfadeDurationDefaultsKey)
            syncPipelineCrossfadeDuration()
        }
    }
    var skipCrossfadeForSameAlbum: Bool {
        didSet {
            UserDefaults.standard.set(skipCrossfadeForSameAlbum, forKey: Self.crossfadeSkipSameAlbumDefaultsKey)
            syncPipelineCrossfadeDuration()
        }
    }
    var onTrackStarted: ((Track) -> Void)?
    var onDJTrackStarted: ((Track) -> Void)?
    var onDJProgress: ((Track, TimeInterval, TimeInterval) -> Void)?
    var onDJCrossfadeStarting: ((Track, TimeInterval) -> Void)?
    var onDJTrackSkipped: ((Track, TimeInterval, TimeInterval) -> Void)?
    var onManualPlaybackStarted: (() -> Void)?
    var onNowPlayingUpdated: ((_ track: Track?, _ position: TimeInterval, _ duration: TimeInterval, _ isPlaying: Bool, _ subtitle: String?, _ repeatMode: RepeatMode) -> Void)?
    var localDownloadLookup: ((String) -> LocalDownloadDescriptor?)?
    var scrobbleStore: ScrobbleStore?

    var loudnessNormalizationEnabled = true {
        didSet {
            Task {
                await pipeline.setLoudnessNormalization(enabled: loudnessNormalizationEnabled)
            }
        }
    }

    var volume: Double = 1.0 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume {
                volume = clamped
                return
            }
            if clamped > 0.01 {
                preMuteVolume = clamped
            }
            Task {
                await pipeline.setVolume(Float(clamped))
            }
        }
    }

    @ObservationIgnored private var preMuteVolume: Double = 0.75

    func toggleMute() {
        if volume <= 0.01 {
            volume = preMuteVolume > 0.05 ? preMuteVolume : 0.75
        } else {
            preMuteVolume = volume
            volume = 0
        }
    }

    let backend: any MusicBackend
    private let isPreviewMode: Bool
    private let lyricsService: LyricsService
    private let pipeline: AudioPipeline
    private let nowPlaying: NowPlayingBridge
    private static let eqDefaultsKey = "kanagawa.eqConfiguration"
    private static let persistedPlaybackKey = "kanagawa.persistedPlayback"
    private static let crossfadeEnabledDefaultsKey = "kanagawa.crossfadeEnabled"
    private static let crossfadeModeDefaultsKey = "kanagawa.crossfadeMode"
    private static let djMixStyleDefaultsKey = "kanagawa.djMixStyle"
    private static let crossfadeDurationDefaultsKey = "kanagawa.crossfadeDurationSeconds"
    private static let crossfadeSkipSameAlbumDefaultsKey = "kanagawa.crossfadeSkipSameAlbum"

    private struct PersistedPlaybackSnapshot: Codable {
        let tracks: [Track]
        let currentIndex: Int
        let position: TimeInterval
        let repeatMode: RepeatMode
    }

    private var playTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
    private var preloadedNextStream: ResolvedStream?
    private var lyricsTask: Task<Void, Never>?
    private var radioTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var recordedPlayTrackID: String?
    private var lastPersistedPosition: TimeInterval = -10
    @ObservationIgnored private var pendingScrobbleStart = false
    @ObservationIgnored private var lastKnownPosition: TimeInterval = 0
    @ObservationIgnored private var midStreamRecoveryAttempts = 0
    @ObservationIgnored private var failedClientsForCurrentTrack: Set<String> = []

    init(
        backend: any MusicBackend = SwiftyTubeAdapter(),
        pipeline: AudioPipeline = AudioPipeline(),
        nowPlaying: NowPlayingBridge? = nil,
        isPreview: Bool = false
    ) {
        self.backend = backend
        self.isPreviewMode = isPreview
        self.lyricsService = LyricsService(backend: backend)
        self.pipeline = pipeline
        self.nowPlaying = nowPlaying ?? NowPlayingBridge()
        if let data = UserDefaults.standard.data(forKey: Self.eqDefaultsKey),
           let decoded = try? JSONDecoder().decode(EQConfiguration.self, from: data) {
            self.eqConfiguration = decoded
        } else {
            self.eqConfiguration = .default
        }
        let defaults = UserDefaults.standard
        if let rawMode = defaults.string(forKey: Self.crossfadeModeDefaultsKey),
           let parsedMode = CrossfadeMode(rawValue: rawMode) {
            self.crossfadeMode = parsedMode
        } else if defaults.bool(forKey: Self.crossfadeEnabledDefaultsKey) {
            self.crossfadeMode = .auto
        } else {
            self.crossfadeMode = .off
        }
        if let rawStyle = defaults.string(forKey: Self.djMixStyleDefaultsKey),
           let parsedStyle = DJMixStyle(rawValue: rawStyle) {
            self.djMixStyle = parsedStyle
        } else {
            self.djMixStyle = .bold
        }
        if defaults.object(forKey: Self.crossfadeDurationDefaultsKey) != nil {
            self.crossfadeDurationSeconds = min(max(defaults.double(forKey: Self.crossfadeDurationDefaultsKey), 1.0), 12.0)
        } else {
            self.crossfadeDurationSeconds = 6.0
        }
        if defaults.object(forKey: Self.crossfadeSkipSameAlbumDefaultsKey) != nil {
            self.skipCrossfadeForSameAlbum = defaults.bool(forKey: Self.crossfadeSkipSameAlbumDefaultsKey)
        } else {
            self.skipCrossfadeForSameAlbum = true
        }
        if !isPreview {
            configureNowPlaying()
            startEventConsumer()
            restorePersistedPlayback()
            syncPipelineCrossfadeDuration()
            let savedEQ = eqConfiguration
            Task {
                await pipeline.applyEQ(savedEQ)
                await restoreSession()
            }
        }
    }

    func configurePreview(
        tracks: [Track],
        currentIndex: Int = 0,
        position: TimeInterval = 74,
        isPlaying: Bool = true,
        mode: NowPlayingMode = .artwork,
        lyrics: LyricsResult? = nil,
        repeatMode: RepeatMode = .off
    ) {
        queueState.replaceQueue(with: tracks, startingAt: currentIndex)
        queueState.repeatMode = repeatMode
        activeNowPlayingMode = mode
        lyricsResult = lyrics
        isLoadingLyrics = false
        guard let track = queueState.currentTrack else {
            playbackState = .idle
            return
        }
        let duration = track.duration ?? 210
        let clampedPosition = min(max(position, 0), duration)
        lastKnownPosition = clampedPosition
        playbackState = isPlaying
            ? .playing(track: track, position: clampedPosition, duration: duration)
            : .paused(track: track, position: clampedPosition, duration: duration)
    }

    func restoreSession() async {
        guard !isRestoringSession else { return }
        isRestoringSession = true
        account = await backend.restoreSession()
        if account != nil {
            availableAccounts = await backend.fetchBrandAccounts()
        } else {
            availableAccounts = []
        }
        isRestoringSession = false
    }

    func completeSignIn(
        cookies: [String: String],
        sapisid: String,
        dataSyncId: String? = nil
    ) async throws {
        account = try await backend.applySession(
            cookies: cookies,
            sapisid: sapisid,
            dataSyncId: dataSyncId
        )
        availableAccounts = await backend.fetchBrandAccounts()
    }

    func refreshAvailableAccounts() async {
        guard account != nil else {
            availableAccounts = []
            return
        }
        availableAccounts = await backend.fetchBrandAccounts()
    }

    func switchAccount(to target: BrandAccount) async throws {
        guard !isSwitchingAccount else { return }
        isSwitchingAccount = true
        defer { isSwitchingAccount = false }

        account = try await backend.switchBrandAccount(dataSyncId: target.dataSyncId)
        availableAccounts = await backend.fetchBrandAccounts()
    }

    func signOut() async {
        await backend.signOut()
        account = nil
        availableAccounts = []
    }

    func setEQEnabled(_ enabled: Bool) {
        eqConfiguration.isEnabled = enabled
        persistAndApplyEQ()
    }

    func selectEQPreset(_ preset: EQPreset) {
        eqConfiguration.preset = preset
        if preset != .custom {
            eqConfiguration.bands = preset.defaultBands
        }
        persistAndApplyEQ()
    }

    func setEQBand(index: Int, gainDb: Float) {
        guard eqConfiguration.bands.indices.contains(index) else { return }
        let clamped = min(max(gainDb, -12), 12)
        eqConfiguration.bands[index] = clamped
        eqConfiguration.preset = .custom
        if !eqConfiguration.isEnabled {
            eqConfiguration.isEnabled = true
        }
        persistAndApplyEQ()
    }

    func resetEQ() {
        eqConfiguration = .default
        persistAndApplyEQ()
    }

    private func persistAndApplyEQ() {
        if let data = try? JSONEncoder().encode(eqConfiguration) {
            UserDefaults.standard.set(data, forKey: Self.eqDefaultsKey)
        }
        let snapshot = eqConfiguration
        Task {
            await pipeline.applyEQ(snapshot)
        }
    }

    func play(
        track: Track,
        fromQueue tracks: [Track]? = nil,
        startingAt index: Int = 0,
        startRadio: Bool = true,
        fromDJ: Bool = false
    ) {
        if !fromDJ && isDJModeActive {
            onManualPlaybackStarted?()
        }
        if let tracks, !tracks.isEmpty {
            queueState.replaceQueue(with: tracks, startingAt: index, djOwned: fromDJ)
        } else {
            queueState.replaceQueue(with: [track], startingAt: 0, djOwned: fromDJ)
        }
        startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: startRadio)
    }

    func playRadio(for track: Track) {
        if isDJModeActive {
            onManualPlaybackStarted?()
        }
        queueState.replaceQueue(with: [track], startingAt: 0)
        startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: !track.isVideoOrUGC)
    }

    func enqueueNext(_ track: Track) {
        if queueState.currentTrack == nil {
            play(track: track)
        } else {
            queueState.enqueueNext(track)
            preloadNextIfNeeded()
        }
    }

    func enqueueLast(_ track: Track) {
        if queueState.currentTrack == nil {
            play(track: track)
        } else {
            queueState.append(track)
            preloadNextIfNeeded()
        }
    }

    func enqueueNext(contentsOf tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if queueState.currentTrack == nil {
            play(track: tracks[0], fromQueue: tracks, startingAt: 0)
        } else {
            queueState.enqueueNext(contentsOf: tracks)
            preloadNextIfNeeded()
        }
    }

    func enqueueLast(contentsOf tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if queueState.currentTrack == nil {
            play(track: tracks[0], fromQueue: tracks, startingAt: 0)
        } else {
            queueState.append(contentsOf: tracks)
            preloadNextIfNeeded()
        }
    }

    func insertTracks(_ tracks: [Track], afterTrackID: String?) {
        guard !tracks.isEmpty else { return }
        if queueState.currentTrack == nil {
            play(track: tracks[0], fromQueue: tracks, startingAt: 0)
        } else {
            queueState.insert(tracks, afterTrackID: afterTrackID)
            preloadNextIfNeeded()
        }
    }

    func playCollection(browseID: String, shuffle: Bool = false) async {
        let tracks = await loadCollectionTracks(browseID: browseID)
        guard !tracks.isEmpty else { return }
        let ordered = shuffle ? tracks.shuffled() : tracks
        play(track: ordered[0], fromQueue: ordered, startingAt: 0)
    }

    func enqueueCollectionNext(browseID: String) async {
        let tracks = await loadCollectionTracks(browseID: browseID)
        enqueueNext(contentsOf: tracks)
    }

    func enqueueCollectionLast(browseID: String) async {
        let tracks = await loadCollectionTracks(browseID: browseID)
        enqueueLast(contentsOf: tracks)
    }

    func playArtistTopSongs(browseID: String) async {
        guard let detail = try? await backend.fetchArtist(browseID: browseID),
              !detail.topSongs.isEmpty else { return }
        play(track: detail.topSongs[0], fromQueue: detail.topSongs, startingAt: 0)
    }

    func enqueueArtistNext(browseID: String) async {
        guard let detail = try? await backend.fetchArtist(browseID: browseID) else { return }
        enqueueNext(contentsOf: detail.topSongs)
    }

    func enqueueArtistLast(browseID: String) async {
        guard let detail = try? await backend.fetchArtist(browseID: browseID) else { return }
        enqueueLast(contentsOf: detail.topSongs)
    }

    func loadCollectionTracks(browseID: String) async -> [Track] {
        if let detail = try? await backend.fetchAlbum(browseID: browseID), !detail.tracks.isEmpty {
            return detail.tracks
        }
        if !browseID.hasPrefix("VL"), !browseID.hasPrefix("OLAK"),
           let detail = try? await backend.fetchAlbum(browseID: "VL\(browseID)"), !detail.tracks.isEmpty {
            return detail.tracks
        }
        return []
    }

    func loadArtistTopTracks(browseID: String) async -> [Track] {
        (try? await backend.fetchArtist(browseID: browseID))?.topSongs ?? []
    }

    func togglePlayPause() {
        switch playbackState {
        case .playing:
            pause()
        case .paused, .interrupted:
            resume()
        case .failed:
            if queueState.currentTrack != nil {
                startCurrentQueueTrack(startTime: lastKnownPosition, forceRefresh: true)
            }
        case .idle:
            if queueState.currentTrack != nil {
                startCurrentQueueTrack(startTime: 0, forceRefresh: false)
            }
        case .resolving, .buffering:
            break
        }
    }

    func pause() {
        guard let track = playbackState.currentTrack else { return }
        playbackState = .paused(
            track: track,
            position: playbackState.position,
            duration: playbackState.duration
        )
        guard !isPreviewMode else { return }
        persistPlaybackSnapshot(force: true)
        syncNowPlaying()
        Task { await pipeline.pause() }
    }

    func resume() {
        guard let track = playbackState.currentTrack else { return }
        if isPreviewMode {
            playbackState = .playing(
                track: track,
                position: playbackState.position,
                duration: playbackState.duration
            )
            return
        }
        if activeStream == nil {
            startCurrentQueueTrack(startTime: playbackState.position, forceRefresh: false)
            return
        }
        if let activeStream, activeStream.isExpired() {
            startCurrentQueueTrack(startTime: playbackState.position, forceRefresh: true)
            return
        }
        playbackState = .playing(
            track: track,
            position: playbackState.position,
            duration: playbackState.duration
        )
        syncNowPlaying()
        Task { await pipeline.resume() }
    }

    func seek(to seconds: TimeInterval) {
        guard let track = playbackState.currentTrack else { return }
        let clamped = max(0, seconds)
        if isPreviewMode {
            let duration = playbackState.duration
            let bounded = duration > 0 ? min(clamped, duration) : clamped
            playbackState = playbackState.isPlaying
                ? .playing(track: track, position: bounded, duration: duration)
                : .paused(track: track, position: bounded, duration: duration)
            return
        }
        if activeStream == nil {
            startCurrentQueueTrack(startTime: clamped, forceRefresh: false)
            return
        }
        if let activeStream, activeStream.isExpired() {
            startCurrentQueueTrack(startTime: clamped, forceRefresh: true)
            return
        }
        playbackState = .buffering(track: track, position: clamped)
        persistPlaybackSnapshot(force: true)
        syncNowPlaying()
        Task { await pipeline.seek(to: clamped) }
    }

    func nextTrack() {
        let skippedTrack = queueState.currentTrack
        let skippedPosition = playbackState.position
        let skippedDuration = playbackState.duration
        if isDJModeActive, let skippedTrack {
            onDJTrackSkipped?(skippedTrack, skippedPosition, skippedDuration)
        }
        guard queueState.advanceToNext(manual: true) != nil else {
            stop()
            return
        }
        startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: !isDJModeActive)
    }

    func previousTrack() {
        if playbackState.position > 3 {
            seek(to: 0)
            return
        }
        guard queueState.retreatToPrevious() != nil else { return }
        startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: !isDJModeActive)
    }

    func jumpToQueueItem(at index: Int) {
        guard queueState.jump(to: index) != nil else { return }
        startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: !isDJModeActive)
    }

    func removeQueueItem(at index: Int) {
        let wasCurrent = (queueState.currentIndex == index)
        queueState.remove(at: index)
        if queueState.currentTrack == nil {
            stop()
        } else if wasCurrent {
            startCurrentQueueTrack(startTime: 0, forceRefresh: false)
        } else {
            preloadNextIfNeeded()
        }
    }

    func moveQueueItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        queueState.move(fromOffsets: source, toOffset: destination)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func moveQueueItems(ids sourceIDs: [UUID], beforeTargetID targetID: UUID?) {
        queueState.moveItems(withIDs: sourceIDs, beforeTargetID: targetID)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func shuffleUpNext() {
        queueState.shuffleUpNext()
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func clearUpNext() {
        queueState.clearUpNext()
        persistPlaybackSnapshot(force: true)
    }

    func snapshotUpcomingQueue() -> [QueueItem] {
        queueState.upNext
    }

    func restoreUpcomingQueue(with items: [QueueItem]) {
        queueState.restoreUpcoming(with: items)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func replaceUpcomingQueue(with tracks: [Track], djOwned: Bool = false) {
        if queueState.currentTrack == nil {
            guard let first = tracks.first else { return }
            play(track: first, fromQueue: tracks, startingAt: 0, startRadio: false, fromDJ: djOwned || isDJModeActive)
            return
        }
        queueState.replaceUpcoming(with: tracks, djOwned: djOwned)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func insertNextTracks(_ tracks: [Track], afterTrackID: String? = nil, djOwned: Bool = false) {
        guard !tracks.isEmpty else { return }
        if queueState.currentTrack == nil {
            guard let first = tracks.first else { return }
            play(track: first, fromQueue: tracks, startingAt: 0, startRadio: false, fromDJ: djOwned || isDJModeActive)
            return
        }
        queueState.insert(tracks, afterTrackID: afterTrackID, djOwned: djOwned)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func appendToQueue(_ tracks: [Track], djOwned: Bool = false) {
        guard !tracks.isEmpty else { return }
        if queueState.currentTrack == nil {
            guard let first = tracks.first else { return }
            play(track: first, fromQueue: tracks, startingAt: 0, startRadio: false, fromDJ: djOwned || isDJModeActive)
            return
        }
        queueState.append(contentsOf: tracks, djOwned: djOwned)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func removeQueueTracks(withIDs ids: Set<String>) {
        queueState.removeUpcoming(trackIDs: ids)
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    @discardableResult
    func reorderUpcomingPrefix(with tracks: [Track]) -> Bool {
        guard queueState.reorderUpcomingPrefix(matching: tracks) else {
            return false
        }
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
        return true
    }

    func analyzeStreamFeatures(_ stream: ResolvedStream) async -> TrackAudioFeatures? {
        await pipeline.analyzeStreamFeatures(stream)
    }

    private func syncPipelineCrossfadeDuration() {
        guard !isPreviewMode else { return }
        let effectiveMode: CrossfadeMode = isDJModeActive ? .auto : crossfadeMode
        let effective = DJTransitionPlanner.effectiveCrossfadeDuration(
            mode: effectiveMode,
            configuredDuration: crossfadeDurationSeconds,
            skipSameAlbum: skipCrossfadeForSameAlbum,
            isDJModeActive: isDJModeActive,
            currentTrack: queueState.currentTrack,
            nextTrack: queueState.nextItem?.track
        )
        let allowIntroSkip = effectiveMode == .auto
        let aggression = djMixStyle.aggression
        Task { [pipeline] in
            await pipeline.setCrossfadeMode(effectiveMode)
            await pipeline.setAllowIntroSkip(allowIntroSkip)
            await pipeline.setMixAggression(aggression)
            await pipeline.setCrossfadeDuration(effective)
        }
    }

    func playDJVoice(
        data: Data,
        duckMusic: Bool = true,
        onLevel: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        try await pipeline.playDJVoice(data: data, duckMusic: duckMusic, onLevel: onLevel)
    }

    func stopDJVoice() {
        pipeline.stopDJVoice()
    }

    func setDJListeningDucking(_ ducked: Bool) {
        pipeline.setVoiceDucking(ducked)
    }

    func surfaceDJLockScreenLine(_ line: String?, duration: TimeInterval = 6.5) {
        djSubtitleClearTask?.cancel()
        djSubtitleClearTask = nil
        let trimmed = line?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            djLockScreenSubtitle = nil
            syncNowPlaying()
            return
        }
        djLockScreenSubtitle = trimmed
        syncNowPlaying()
        djSubtitleClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled else { return }
            self.djLockScreenSubtitle = nil
            self.syncNowPlaying()
        }
    }

    func cycleRepeatMode() {
        queueState.repeatMode = queueState.repeatMode.next
        persistPlaybackSnapshot(force: true)
        preloadNextIfNeeded()
    }

    func preAnalyzeDownloadedTrack(_ descriptor: LocalDownloadDescriptor, trackID: String) async {
        let mimeType = descriptor.container == .webmOpus ? "audio/webm" : "audio/mp4"
        let stream = ResolvedStream(
            trackID: trackID,
            url: descriptor.fileURL,
            itag: descriptor.itag,
            container: descriptor.container,
            mimeType: mimeType,
            bitrate: descriptor.bitrate,
            duration: descriptor.duration,
            loudnessDb: descriptor.loudnessDb,
            clientName: "Offline",
            expiresAt: .distantFuture
        )
        let targetDuration: TimeInterval = (crossfadeMode == .auto) ? 60.0 : 18.0
        _ = await pipeline.analyzeStreamFeatures(stream, targetDuration: targetDuration)
    }

    func stop() {
        playTask?.cancel()
        playTask = nil
        lyricsTask?.cancel()
        lyricsTask = nil
        radioTask?.cancel()
        radioTask = nil
        activeStream = nil
        lyricsResult = nil
        isLoadingLyrics = false
        lastKnownPosition = 0
        midStreamRecoveryAttempts = 0
        failedClientsForCurrentTrack.removeAll()
        playbackState = .idle
        isNowPlayingPresented = false
        guard !isPreviewMode else { return }
        UserDefaults.standard.removeObject(forKey: Self.persistedPlaybackKey)
        nowPlaying.updateNowPlaying(track: nil, position: 0, duration: 0, isPlaying: false)
        scrobbleStore?.handleStopped()
        Task { await pipeline.stop() }
    }

    // MARK: - Private

    private func startCurrentQueueTrack(
        startTime: TimeInterval,
        forceRefresh: Bool,
        allowRadio: Bool = true,
        excludingClients: Set<String> = [],
        resetRecoveryState: Bool = true
    ) {
        guard let track = queueState.currentTrack else {
            stop()
            return
        }

        if isPreviewMode {
            let duration = track.duration ?? 210
            let clamped = min(max(startTime, 0), duration)
            lastKnownPosition = clamped
            playbackState = .playing(track: track, position: clamped, duration: duration)
            return
        }

        if resetRecoveryState {
            midStreamRecoveryAttempts = 0
            failedClientsForCurrentTrack.removeAll()
            pendingScrobbleStart = true
        }

        playTask?.cancel()
        preloadTask?.cancel()
        preloadedNextStream = nil
        activeStream = nil
        playbackState = .resolving(track: track)
        persistPlaybackSnapshot(force: true)
        syncNowPlaying()
        if resetRecoveryState || lyricsResult == nil {
            loadLyrics(for: track)
        }
        if allowRadio && !track.isVideoOrUGC {
            loadRadioIfNeeded(for: track)
        } else if resetRecoveryState {
            radioTask?.cancel()
            radioTask = nil
        }

        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                if !forceRefresh, let local = localDownloadLookup?(track.id) {
                    self.activeStream = ResolvedStream(
                        trackID: track.id,
                        url: local.fileURL,
                        itag: local.itag,
                        container: local.container,
                        mimeType: local.container == .webmOpus ? "audio/webm" : "audio/mp4",
                        bitrate: local.bitrate,
                        duration: local.duration,
                        loudnessDb: local.loudnessDb,
                        clientName: "Offline",
                        expiresAt: .distantFuture
                    )
                    self.playbackState = .buffering(track: track, position: startTime)
                    await pipeline.playLocalFile(
                        url: local.fileURL,
                        trackID: track.id,
                        container: local.container,
                        duration: local.duration,
                        loudnessDb: local.loudnessDb,
                        startTime: startTime
                    )
                    self.preloadNextIfNeeded()
                    return
                }

                let stream = try await backend.resolveStream(
                    for: track.id,
                    forceRefresh: forceRefresh,
                    excludingClients: excludingClients
                )
                guard !Task.isCancelled else { return }
                self.activeStream = stream
                self.playbackState = .buffering(track: track, position: startTime)
                await pipeline.play(stream: stream, startTime: startTime)
                self.preloadNextIfNeeded()
            } catch {
                guard !Task.isCancelled else { return }
                self.playbackState = .failed(track: track, message: error.localizedDescription)
                self.syncNowPlaying()
            }
        }
    }

    private func loadLyrics(for track: Track) {
        lyricsTask?.cancel()
        lyricsResult = nil
        isLoadingLyrics = true

        lyricsTask = Task { [weak self] in
            guard let self else { return }
            let fetched = await lyricsService.lyrics(for: track)
            guard !Task.isCancelled, self.queueState.currentTrack?.id == track.id else { return }
            self.lyricsResult = fetched
            self.isLoadingLyrics = false
        }
    }

    private func loadRadioIfNeeded(for track: Track) {
        guard queueState.upNext.isEmpty, !track.isVideoOrUGC else { return }
        radioTask?.cancel()
        radioTask = Task { [weak self] in
            guard let self else { return }
            guard let tracks = try? await backend.fetchUpNext(videoID: track.id, playlistID: track.radioPlaylistID),
                  !Task.isCancelled,
                  self.queueState.currentTrack?.id == track.id,
                  self.queueState.upNext.isEmpty else {
                return
            }
            for item in tracks {
                self.queueState.append(item)
            }
            self.persistPlaybackSnapshot(force: true)
            self.preloadNextIfNeeded()
        }
    }

    private func preloadNextIfNeeded() {
        guard !isPreviewMode else { return }
        syncPipelineCrossfadeDuration()
        preloadTask?.cancel()
        guard let nextTrack = queueState.nextItem?.track else {
            preloadedNextStream = nil
            preloadTask = Task { [pipeline] in
                await pipeline.setNextStreamForCrossfade(nil)
            }
            return
        }
        let targetTrackID = nextTrack.id
        preloadTask = Task { [weak self] in
            guard let self else { return }
            let nextStream: ResolvedStream?
            if let local = self.localDownloadLookup?(targetTrackID) {
                nextStream = ResolvedStream(
                    trackID: targetTrackID,
                    url: local.fileURL,
                    itag: local.itag,
                    container: local.container,
                    mimeType: local.container == .webmOpus ? "audio/webm" : "audio/mp4",
                    bitrate: local.bitrate,
                    duration: local.duration,
                    loudnessDb: local.loudnessDb,
                    clientName: "Offline",
                    expiresAt: .distantFuture
                )
            } else {
                nextStream = try? await self.backend.resolveStream(for: targetTrackID, forceRefresh: false)
            }
            guard !Task.isCancelled,
                  self.queueState.nextItem?.track.id == targetTrackID else {
                return
            }
            self.preloadedNextStream = nextStream
            await self.pipeline.setNextStreamForCrossfade(nextStream)
            if let nextStream, nextStream.clientName != "Offline" {
                await self.pipeline.preloadNext(stream: nextStream)
            }
        }
    }

    private func startEventConsumer() {
        eventsTask = Task { [weak self] in
            guard let self else { return }
            for await event in pipeline.events {
                guard !Task.isCancelled else { break }
                self.handlePipelineEvent(event)
            }
        }
    }

    private func handlePipelineEvent(_ event: AudioPipelineEvent) {
        guard let track = queueState.currentTrack else { return }

        switch event {
        case let .buffering(trackID, position):
            guard trackID == track.id else { return }
            playbackState = .buffering(track: track, position: position)
        case let .started(trackID, duration):
            guard trackID == track.id else { return }
            let resolvedDuration = duration > 0 ? duration : (track.duration ?? 0)
            playbackState = .playing(track: track, position: playbackState.position, duration: resolvedDuration)
            if recordedPlayTrackID != track.id {
                recordedPlayTrackID = track.id
                onTrackStarted?(track)
            }
            onDJTrackStarted?(track)
            if pendingScrobbleStart {
                pendingScrobbleStart = false
                let scrobbleISRC = activeStream?.contentKind == .ugc ? nil : lyricsResult?.isrc
                scrobbleStore?.handleTrackStarted(
                    track,
                    duration: resolvedDuration,
                    streamContentKind: activeStream?.contentKind,
                    isrc: scrobbleISRC
                )
            }
            preloadNextIfNeeded()
        case let .progress(trackID, position, duration):
            guard trackID == track.id else { return }
            if case .failed = playbackState { return }
            let resolvedDuration = duration > 0 ? duration : (track.duration ?? 0)
            let playingNow: Bool
            if case .paused = playbackState {
                playbackState = .paused(track: track, position: position, duration: resolvedDuration)
                playingNow = false
            } else {
                playbackState = .playing(track: track, position: position, duration: resolvedDuration)
                playingNow = true
            }
            let scrobbleISRC = activeStream?.contentKind == .ugc ? nil : lyricsResult?.isrc
            scrobbleStore?.handleProgress(
                track: track,
                position: position,
                duration: resolvedDuration,
                isPlaying: playingNow,
                streamContentKind: activeStream?.contentKind,
                isrc: scrobbleISRC
            )
            onDJProgress?(track, position, resolvedDuration)
            if abs(position - lastPersistedPosition) >= 5 {
                persistPlaybackSnapshot(force: false)
            }
        case let .paused(trackID, position):
            guard trackID == track.id else { return }
            playbackState = .paused(track: track, position: position, duration: playbackState.duration)
        case let .crossfadeStarting(fromTrackID, toTrackID, fadeDuration):
            guard track.id == fromTrackID,
                  let nextTrack = queueState.nextItem?.track,
                  nextTrack.id == toTrackID else {
                return
            }
            onDJCrossfadeStarting?(nextTrack, fadeDuration)
        case let .crossfadeTransitioned(fromTrackID, toTrackID, startPosition, duration):
            guard track.id == fromTrackID else { return }
            let scrobbleISRC = activeStream?.contentKind == .ugc ? nil : lyricsResult?.isrc
            scrobbleStore?.handleTrackFinished(
                track,
                duration: playbackState.duration,
                streamContentKind: activeStream?.contentKind,
                isrc: scrobbleISRC
            )
            guard queueState.advanceToNext(manual: false) != nil,
                  let newTrack = queueState.currentTrack,
                  newTrack.id == toTrackID else {
                return
            }
            activeStream = preloadedNextStream?.trackID == toTrackID ? preloadedNextStream : activeStream
            preloadedNextStream = nil
            midStreamRecoveryAttempts = 0
            failedClientsForCurrentTrack.removeAll()
            lastPersistedPosition = startPosition
            pendingScrobbleStart = false

            let resolvedDuration = duration > 0 ? duration : (newTrack.duration ?? 0)
            playbackState = .playing(track: newTrack, position: startPosition, duration: resolvedDuration)

            if recordedPlayTrackID != newTrack.id {
                recordedPlayTrackID = newTrack.id
                onTrackStarted?(newTrack)
            }
            onDJTrackStarted?(newTrack)
            scrobbleStore?.handleTrackStarted(
                newTrack,
                duration: resolvedDuration,
                streamContentKind: activeStream?.contentKind,
                isrc: nil
            )
            loadLyrics(for: newTrack)
            syncNowPlaying()
            persistPlaybackSnapshot(force: true)
            preloadNextIfNeeded()
        case let .trackFinished(trackID):
            guard trackID == track.id else { return }
            let scrobbleISRC = activeStream?.contentKind == .ugc ? nil : lyricsResult?.isrc
            scrobbleStore?.handleTrackFinished(
                track,
                duration: playbackState.duration,
                streamContentKind: activeStream?.contentKind,
                isrc: scrobbleISRC
            )
            if queueState.advanceToNext(manual: false) != nil {
                startCurrentQueueTrack(startTime: 0, forceRefresh: false, allowRadio: !isDJModeActive)
            } else {
                stop()
            }
        case let .streamInterrupted(trackID, position, httpStatus, message):
            guard trackID == track.id else { return }
            if activeStream?.clientName != "Offline", midStreamRecoveryAttempts < 2 {
                midStreamRecoveryAttempts += 1
                if httpStatus == 403, let clientName = activeStream?.clientName {
                    failedClientsForCurrentTrack.insert(clientName)
                }
                let resumePosition = max(position, lastKnownPosition)
                AppLogStore.shared.log(
                    "Auto-recovering track=\(trackID) attempt=\(midStreamRecoveryAttempts) pos=\(String(format: "%.1f", resumePosition))s status=\(httpStatus.map(String.init) ?? "nil") excluded=\(failedClientsForCurrentTrack.sorted().joined(separator: ","))",
                    level: .warning,
                    category: "Playback"
                )
                startCurrentQueueTrack(
                    startTime: resumePosition,
                    forceRefresh: true,
                    excludingClients: failedClientsForCurrentTrack,
                    resetRecoveryState: false
                )
                return
            }
            AppLogStore.shared.log(
                "Stream interrupted permanently track=\(trackID) msg=\(message)",
                level: .error,
                category: "Playback"
            )
            playbackState = .failed(track: track, message: message)
        case let .failed(trackID, message):
            guard trackID == track.id else { return }
            AppLogStore.shared.log(
                "Playback failed track=\(trackID) msg=\(message)",
                level: .error,
                category: "Playback"
            )
            playbackState = .failed(track: track, message: message)
        }
        syncNowPlaying()
    }

    private func configureNowPlaying() {
        nowPlaying.updateCallbacks(
            NowPlayingBridge.Callbacks(
                onPlay: { [weak self] in self?.resume() },
                onPause: { [weak self] in self?.pause() },
                onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
                onNext: { [weak self] in self?.nextTrack() },
                onPrevious: { [weak self] in self?.previousTrack() },
                onSeek: { [weak self] seconds in self?.seek(to: seconds) },
                onInterruptionBegan: { [weak self] in
                    guard let self, let track = self.playbackState.currentTrack else { return }
                    self.playbackState = .interrupted(
                        track: track,
                        position: self.playbackState.position,
                        duration: self.playbackState.duration
                    )
                    self.syncNowPlaying()
                    Task { await self.pipeline.pause() }
                },
                onInterruptionEnded: { [weak self] shouldResume in
                    guard let self else { return }
                    if shouldResume {
                        self.resume()
                    } else if let track = self.playbackState.currentTrack {
                        self.playbackState = .paused(
                            track: track,
                            position: self.playbackState.position,
                            duration: self.playbackState.duration
                        )
                        self.syncNowPlaying()
                    }
                },
                onRouteUnavailable: { [weak self] in
                    self?.pause()
                }
            )
        )
        nowPlaying.activate()
    }

    private func syncNowPlaying() {
        guard !isPreviewMode else { return }
        let track = playbackState.currentTrack
        let position = playbackState.position
        let duration = playbackState.duration
        let isPlaying = playbackState.isPlaying
        let subtitle = djLockScreenSubtitle

        nowPlaying.updateNowPlaying(
            track: track,
            position: position,
            duration: duration,
            isPlaying: isPlaying,
            subtitleOverride: subtitle
        )
        onNowPlayingUpdated?(track, position, duration, isPlaying, subtitle, queueState.repeatMode)
    }

    private func persistPlaybackSnapshot(force: Bool) {
        guard !isPreviewMode else { return }
        guard let currentIndex = queueState.currentIndex, !queueState.items.isEmpty else {
            return
        }
        let pos = playbackState.position
        if !force && abs(pos - lastPersistedPosition) < 5 {
            return
        }
        lastPersistedPosition = pos

        let snapshot = PersistedPlaybackSnapshot(
            tracks: queueState.items.map(\.track),
            currentIndex: currentIndex,
            position: pos,
            repeatMode: queueState.repeatMode
        )
        if let encoded = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(encoded, forKey: Self.persistedPlaybackKey)
        }
    }

    private func restorePersistedPlayback() {
        guard let data = UserDefaults.standard.data(forKey: Self.persistedPlaybackKey),
              let snapshot = try? JSONDecoder().decode(PersistedPlaybackSnapshot.self, from: data),
              !snapshot.tracks.isEmpty else {
            return
        }
        queueState.replaceQueue(with: snapshot.tracks, startingAt: snapshot.currentIndex)
        queueState.repeatMode = snapshot.repeatMode
        guard let track = queueState.currentTrack else { return }
        let duration = track.duration ?? 0
        let pos = duration > 0 ? min(max(snapshot.position, 0), duration) : max(snapshot.position, 0)
        lastPersistedPosition = pos
        playbackState = .paused(track: track, position: pos, duration: duration)
        syncNowPlaying()
        loadLyrics(for: track)
    }

    func resolveArtistSummary(for track: Track) async -> ArtistSummary? {
        if let id = track.artistID, !id.isEmpty {
            return ArtistSummary(id: id, name: track.artist)
        }
        guard !track.artist.isEmpty, track.artist != "Unknown Artist" else { return nil }
        let results = try? await backend.search(
            query: track.artist,
            scope: .artists,
            audioTracksOnly: false
        )
        guard !Task.isCancelled else { return nil }
        let artists = (results ?? []).compactMap { item -> ArtistSummary? in
            if case let .artist(summary) = item { return summary }
            return nil
        }
        return artists.first(where: { $0.name.caseInsensitiveCompare(track.artist) == .orderedSame })
            ?? artists.first
    }

    func resolveAlbumSummary(for track: Track) async -> AlbumSummary? {
        if let id = track.albumID, !id.isEmpty {
            return AlbumSummary(
                id: id,
                title: track.album ?? track.title,
                artist: track.artist,
                artworkURL: track.artworkURL
            )
        }
        guard let album = track.album, !album.isEmpty else { return nil }
        let results = try? await backend.search(
            query: "\(album) \(track.artist)",
            scope: .albums,
            audioTracksOnly: false
        )
        guard !Task.isCancelled else { return nil }
        let albums = (results ?? []).compactMap { item -> AlbumSummary? in
            if case let .album(summary) = item { return summary }
            return nil
        }
        return albums.first(where: { $0.title.caseInsensitiveCompare(album) == .orderedSame })
            ?? albums.first
    }
}
