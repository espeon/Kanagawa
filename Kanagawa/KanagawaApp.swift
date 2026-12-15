import KanagawaAudio
import KanagawaCore
import SwiftData
import SwiftUI

@main
struct KanagawaApp: App {
    private let sharedModelContainer: ModelContainer
    @State private var playbackStore: PlaybackStore
    @State private var libraryStore: LibraryStore
    @State private var downloadStore: DownloadStore
    @State private var scrobbleStore: ScrobbleStore
    @State private var lyricsTranslationStore: LyricsTranslationStore
    @State private var djStore: DJStore

    init() {
        AppLogStore.shared.installSwiftyTubeBridge()
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        AppLogStore.shared.log(
            "App launched v\(version) (\(build)) on \(ProcessInfo.processInfo.operatingSystemVersionString)",
            level: .info,
            category: "App"
        )

        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024
        )

        let schema = Schema([
            SavedTrackEntity.self,
            SavedAlbumEntity.self,
            SavedPlaylistEntity.self,
            SavedArtistEntity.self,
            DislikedTrackEntity.self,
            PlayHistoryEntity.self,
            DownloadedTrackEntity.self,
            RecentlyViewedEntity.self
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
        self.sharedModelContainer = container

        let sharedCache = ProgressiveRangeCache()
        let pipeline = AudioPipeline(cache: sharedCache)
        let playback = PlaybackStore(pipeline: pipeline)
        let scrobble = ScrobbleStore(backend: playback.backend)
        playback.scrobbleStore = scrobble
        let translation = LyricsTranslationStore()
        let library = LibraryStore(modelContext: container.mainContext, backend: playback.backend)
        let downloads = DownloadStore(
            modelContext: container.mainContext,
            backend: playback.backend,
            cache: sharedCache
        )
        let dj = DJStore(
            playbackStore: playback,
            libraryStore: library,
            translationStore: translation
        )
        playback.onTrackStarted = { track in
            library.recordPlay(track)
        }
        playback.onDJTrackStarted = { track in
            dj.handleTrackStarted(track)
        }
        playback.onDJProgress = { track, position, duration in
            dj.handleProgress(track: track, position: position, duration: duration)
        }
        playback.onDJCrossfadeStarting = { upcomingTrack, fadeDuration in
            dj.handleCrossfadeStarting(upcomingTrack: upcomingTrack, fadeDuration: fadeDuration)
        }
        playback.onDJTrackSkipped = { track, position, duration in
            dj.handleTrackSkipped(track, position: position, duration: duration)
        }
        library.onTrackRated = { track, rating in
            dj.handleTrackRated(track, rating: rating)
        }
        playback.onManualPlaybackStarted = {
            dj.stopSession()
        }
        playback.localDownloadLookup = { trackID in
            downloads.localPlaybackDescriptor(for: trackID)
        }

        _playbackStore = State(initialValue: playback)
        _libraryStore = State(initialValue: library)
        _downloadStore = State(initialValue: downloads)
        _scrobbleStore = State(initialValue: scrobble)
        _lyricsTranslationStore = State(initialValue: translation)
        _djStore = State(initialValue: dj)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                playbackStore: playbackStore,
                libraryStore: libraryStore,
                downloadStore: downloadStore,
                scrobbleStore: scrobbleStore,
                lyricsTranslationStore: lyricsTranslationStore,
                djStore: djStore
            )
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 540)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Playback") {
                Button(playbackStore.isPlaying ? "Pause" : "Play") {
                    playbackStore.togglePlayPause()
                }
                .disabled(playbackStore.currentTrack == nil)

                Button("Next Track") {
                    playbackStore.nextTrack()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(playbackStore.currentTrack == nil)

                Button("Previous Track") {
                    playbackStore.previousTrack()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(playbackStore.currentTrack == nil)

                Divider()

                Button(playbackStore.isNowPlayingPresented ? "Exit Full Screen Player" : "Full Screen Player") {
                    withAnimation(.snappy(duration: 0.26)) {
                        playbackStore.isNowPlayingPresented.toggle()
                    }
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(playbackStore.currentTrack == nil)

                Divider()

                Button("Volume Up") {
                    playbackStore.volume = min(playbackStore.volume + 0.08, 1.0)
                }
                .keyboardShortcut(.upArrow, modifiers: .command)

                Button("Volume Down") {
                    playbackStore.volume = max(playbackStore.volume - 0.08, 0.0)
                }
                .keyboardShortcut(.downArrow, modifiers: .command)

                Button("Jump to Search") {
                    NotificationCenter.default.post(name: Notification.Name("kanagawa.focusSearch"), object: nil)
                }
                .keyboardShortcut("l", modifiers: .command)
            }
        }
        #endif
        .modelContainer(sharedModelContainer)

        #if os(macOS)
        MenuBarExtra("Kanagawa", systemImage: playbackStore.isPlaying ? "waveform" : "music.note") {
            MacMenuBarPlayerView(playbackStore: playbackStore, libraryStore: libraryStore)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}
