import KanagawaAudio
import SwiftData
import SwiftUI

struct ContentView: View {
    let playbackStore: PlaybackStore
    let libraryStore: LibraryStore
    let downloadStore: DownloadStore
    let scrobbleStore: ScrobbleStore

    var body: some View {
        RootTabView()
            .environment(playbackStore)
            .environment(libraryStore)
            .environment(downloadStore)
            .environment(scrobbleStore)
            .onChange(of: playbackStore.account) { _, newAccount in
                guard newAccount != nil else { return }
                Task {
                    await libraryStore.syncWithYouTubeMusic()
                }
            }
    }
}

#Preview {
    let schema = Schema([
        SavedTrackEntity.self,
        SavedAlbumEntity.self,
        SavedPlaylistEntity.self,
        PlayHistoryEntity.self,
        DownloadedTrackEntity.self
    ])
    let container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    let cache = ProgressiveRangeCache()
    let playback = PlaybackStore(pipeline: AudioPipeline(cache: cache))
    let library = LibraryStore(modelContext: container.mainContext, backend: playback.backend)
    let downloads = DownloadStore(modelContext: container.mainContext, backend: playback.backend, cache: cache)
    let scrobble = ScrobbleStore(backend: playback.backend)
    return ContentView(playbackStore: playback, libraryStore: library, downloadStore: downloads, scrobbleStore: scrobble)
        .modelContainer(container)
}
