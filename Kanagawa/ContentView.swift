import KanagawaAudio
import KanagawaCore
import SwiftData
import SwiftUI
import Translation

struct ContentView: View {
    let playbackStore: PlaybackStore
    let libraryStore: LibraryStore
    let downloadStore: DownloadStore
    let scrobbleStore: ScrobbleStore
    let lyricsTranslationStore: LyricsTranslationStore
    let djStore: DJStore

    private var translationTriggerID: String {
        let trackID = playbackStore.currentTrack?.id ?? ""
        let source = playbackStore.lyricsResult?.source.rawValue ?? ""
        let isSynced = playbackStore.lyricsResult?.isSynced ?? false
        let config = lyricsTranslationStore.config
        return "\(trackID)|\(source)|\(isSynced)|\(config.isEnabled)|\(config.romanizeCJK)|\(config.provider.rawValue)|\(config.targetLanguageCode)|\(config.apiEndpoint)|\(config.model)"
    }

    var body: some View {
        RootTabView()
            .environment(playbackStore)
            .environment(libraryStore)
            .environment(downloadStore)
            .environment(scrobbleStore)
            .environment(lyricsTranslationStore)
            .environment(djStore)
            .onChange(of: playbackStore.account) { _, newAccount in
                guard newAccount != nil else { return }
                Task {
                    await libraryStore.syncWithYouTubeMusic()
                }
            }
            .task(id: translationTriggerID) {
                lyricsTranslationStore.translateIfNeeded(
                    track: playbackStore.currentTrack,
                    lyrics: playbackStore.lyricsResult
                )
            }
            .background {
                if lyricsTranslationStore.config.isEnabled && lyricsTranslationStore.config.provider == .apple {
                    Color.clear
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .translationTask(lyricsTranslationStore.appleSessionConfig) { session in
                            await LyricsTranslationStore.executeAppleTranslation(
                                session: session,
                                store: lyricsTranslationStore
                            )
                        }
                }
            }
    }
}

#Preview {
    let schema = Schema([
        SavedTrackEntity.self,
        SavedAlbumEntity.self,
        SavedPlaylistEntity.self,
        SavedArtistEntity.self,
        DislikedTrackEntity.self,
        PlayHistoryEntity.self,
        DownloadedTrackEntity.self
    ])
    let container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    let cache = ProgressiveRangeCache()
    let playback = PlaybackStore(pipeline: AudioPipeline(cache: cache))
    let library = LibraryStore(modelContext: container.mainContext, backend: playback.backend)
    let downloads = DownloadStore(modelContext: container.mainContext, backend: playback.backend, cache: cache)
    let scrobble = ScrobbleStore(backend: playback.backend)
    let translation = LyricsTranslationStore()
    let dj = DJStore(playbackStore: playback, libraryStore: library, translationStore: translation)
    return ContentView(
        playbackStore: playback,
        libraryStore: library,
        downloadStore: downloads,
        scrobbleStore: scrobble,
        lyricsTranslationStore: translation,
        djStore: dj
    )
    .modelContainer(container)
}
