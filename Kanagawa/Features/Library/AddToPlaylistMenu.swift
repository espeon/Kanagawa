import KanagawaCore
import SwiftData
import SwiftUI

struct AddToPlaylistMenu: View {
    @Environment(LibraryStore.self) private var libraryStore

    @Query(sort: \SavedPlaylistEntity.savedAt, order: .reverse)
    private var savedPlaylists: [SavedPlaylistEntity]

    let track: Track

    var body: some View {
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            if savedPlaylists.isEmpty {
                Text("No Saved Playlists")
            } else {
                ForEach(savedPlaylists, id: \.browseID) { entity in
                    let summary = entity.asSummary
                    Button(summary.title, systemImage: "music.note.list") {
                        Task {
                            try? await libraryStore.addTrack(track, toPlaylist: summary)
                        }
                    }
                }
            }
        }
    }
}
