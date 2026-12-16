import KanagawaCore
import SwiftUI

struct TrackMenuItems: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore

    let track: Track
    var removeLabel: String? = nil
    var removeSystemImage: String = "trash"
    var onRemove: (() -> Void)? = nil

    var body: some View {
        let isSaved = libraryStore.isTrackSaved(track.id)
        let isDisliked = libraryStore.isTrackDisliked(track.id)
        let isDownloaded = downloadStore.isDownloaded(track.id)
        let isDownloading = downloadStore.isDownloadingOrQueued(track.id)

        Section {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                playbackStore.enqueueNext(track)
            }
            Button("Queue Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                playbackStore.enqueueLast(track)
            }
            Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                playbackStore.playRadio(for: track)
            }
        }

        Section {
            Button(
                isSaved ? "Remove from Library" : "Add to Library",
                systemImage: isSaved ? "heart.fill" : "heart"
            ) {
                libraryStore.toggleSaveTrack(track)
            }
            Button(
                isDisliked ? "Remove Dislike" : "Dislike",
                systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
            ) {
                libraryStore.toggleDislikeTrack(track)
            }
            AddToPlaylistMenu(track: track)
            Button(
                isDownloaded ? "Remove Download" : (isDownloading ? "Downloading…" : "Download for Offline"),
                systemImage: isDownloaded ? "trash" : "arrow.down.circle"
            ) {
                if isDownloaded {
                    downloadStore.removeDownload(trackID: track.id)
                } else {
                    downloadStore.download(track: track)
                }
            }
            .disabled(isDownloading)
        }

        Section {
            MusicShareLink(track: track)
            if let removeLabel, let onRemove {
                Button(removeLabel, systemImage: removeSystemImage, role: .destructive) {
                    onRemove()
                }
            }
        }
    }
}

struct AlbumMenuItems: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore

    let album: AlbumSummary

    var body: some View {
        let isSaved = libraryStore.isAlbumSaved(album.id)

        Section {
            Button("Play Album", systemImage: "play.fill") {
                Task { await playbackStore.playCollection(browseID: album.id) }
            }
            Button("Queue Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueCollectionNext(browseID: album.id) }
            }
            Button("Queue Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueCollectionLast(browseID: album.id) }
            }
        }

        Section {
            Button(
                isSaved ? "Remove from Library" : "Save to Library",
                systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle"
            ) {
                libraryStore.toggleSaveAlbum(album)
            }
            MusicShareLink(album: album)
        }
    }
}

struct PlaylistMenuItems: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore

    let playlist: PlaylistSummary

    var body: some View {
        let isSaved = libraryStore.isPlaylistSaved(playlist.id)

        Section {
            Button("Play Playlist", systemImage: "play.fill") {
                Task { await playbackStore.playCollection(browseID: playlist.id) }
            }
            Button("Queue Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueCollectionNext(browseID: playlist.id) }
            }
            Button("Queue Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueCollectionLast(browseID: playlist.id) }
            }
        }

        Section {
            Button(
                isSaved ? "Remove from Library" : "Save to Library",
                systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle"
            ) {
                libraryStore.toggleSavePlaylist(playlist)
            }
            MusicShareLink(playlist: playlist)
        }
    }
}

struct ArtistMenuItems: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore

    let artist: ArtistSummary
    var channelID: String? = nil

    var body: some View {
        let isArtistSaved = libraryStore.isArtistSaved(artist.id)

        Section {
            Button("Play Top Songs", systemImage: "play.fill") {
                Task { await playbackStore.playArtistTopSongs(browseID: artist.id) }
            }
            Button("Queue Top Songs Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueArtistNext(browseID: artist.id) }
            }
            Button("Queue Top Songs Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                Task { await playbackStore.enqueueArtistLast(browseID: artist.id) }
            }
        }

        Section {
            Button(
                isArtistSaved ? "Remove Artist from Library" : "Like Artist",
                systemImage: isArtistSaved ? "heart.fill" : "heart"
            ) {
                libraryStore.toggleSaveArtist(artist, channelID: channelID)
            }
            MusicShareLink(artist: artist)
        }
    }
}
