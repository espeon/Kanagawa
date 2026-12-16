import KanagawaCore
import SwiftUI
import UniformTypeIdentifiers

enum MusicDragItem: Codable, Hashable, Sendable, Transferable {
    case track(Track)
    case album(AlbumSummary)
    case playlist(PlaylistSummary)
    case artist(ArtistSummary)

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
        ProxyRepresentation(exporting: \.exportURL)
    }

    var exportURL: URL {
        switch self {
        case let .track(track):
            var components = URLComponents()
            components.scheme = "https"
            components.host = "music.youtube.com"
            components.path = "/watch"
            components.queryItems = [URLQueryItem(name: "v", value: track.id)]
            return components.url ?? URL(string: "https://music.youtube.com")!

        case let .album(album):
            return URL(string: "https://music.youtube.com/browse/\(album.id)")
                ?? URL(string: "https://music.youtube.com")!

        case let .playlist(playlist):
            let listID = playlist.id.hasPrefix("VL") ? String(playlist.id.dropFirst(2)) : playlist.id
            if listID.hasPrefix("PL") || listID.hasPrefix("OL") || listID.hasPrefix("RD") || playlist.id.hasPrefix("VL") {
                var components = URLComponents()
                components.scheme = "https"
                components.host = "music.youtube.com"
                components.path = "/playlist"
                components.queryItems = [URLQueryItem(name: "list", value: listID)]
                return components.url ?? URL(string: "https://music.youtube.com")!
            }
            return URL(string: "https://music.youtube.com/browse/\(playlist.id)")
                ?? URL(string: "https://music.youtube.com")!

        case let .artist(artist):
            let path = artist.id.hasPrefix("UC") ? "/channel/\(artist.id)" : "/browse/\(artist.id)"
            return URL(string: "https://music.youtube.com\(path)")
                ?? URL(string: "https://music.youtube.com")!
        }
    }
}

enum DragQueuePlacement: Sendable {
    case next
    case last
    case afterTrackID(String)
}

@MainActor
extension PlaybackStore {
    func resolveTracks(from items: [MusicDragItem]) async -> [Track] {
        var resolved: [Track] = []
        for item in items {
            switch item {
            case let .track(track):
                resolved.append(track)
            case let .album(album):
                resolved.append(contentsOf: await loadCollectionTracks(browseID: album.id))
            case let .playlist(playlist):
                resolved.append(contentsOf: await loadCollectionTracks(browseID: playlist.id))
            case let .artist(artist):
                resolved.append(contentsOf: await loadArtistTopTracks(browseID: artist.id))
            }
        }
        return resolved
    }

    @discardableResult
    func enqueue(dragItems: [MusicDragItem], placement: DragQueuePlacement) -> Bool {
        guard !dragItems.isEmpty else { return false }
        Task {
            let tracks = await resolveTracks(from: dragItems)
            guard !tracks.isEmpty else { return }
            switch placement {
            case .next:
                enqueueNext(contentsOf: tracks)
            case .last:
                enqueueLast(contentsOf: tracks)
            case let .afterTrackID(trackID):
                insertTracks(tracks, afterTrackID: trackID)
            }
        }
        return true
    }
}

@MainActor
extension LibraryStore {
    @discardableResult
    func addDroppedItems(
        _ items: [MusicDragItem],
        toPlaylist playlist: PlaylistSummary,
        playbackStore: PlaybackStore,
        onComplete: (@MainActor () -> Void)? = nil
    ) -> Bool {
        guard !items.isEmpty else { return false }
        Task {
            let tracks = await playbackStore.resolveTracks(from: items)
            guard !tracks.isEmpty else { return }
            for track in tracks {
                try? await addTrack(track, toPlaylist: playlist)
            }
            onComplete?()
        }
        return true
    }

    @discardableResult
    func saveDroppedItems(
        _ items: [MusicDragItem],
        category: CollectionCategory? = nil,
        playbackStore: PlaybackStore
    ) -> Bool {
        guard !items.isEmpty else { return false }
        for item in items {
            switch item {
            case let .track(track):
                saveTrack(track)
            case let .album(album):
                saveAlbum(album)
                if category == .tracks {
                    Task {
                        for track in await playbackStore.loadCollectionTracks(browseID: album.id) {
                            saveTrack(track)
                        }
                    }
                }
            case let .playlist(playlist):
                savePlaylist(playlist)
                if category == .tracks {
                    Task {
                        for track in await playbackStore.loadCollectionTracks(browseID: playlist.id) {
                            saveTrack(track)
                        }
                    }
                }
            case let .artist(artist):
                saveArtist(artist)
                if category == .tracks {
                    Task {
                        for track in await playbackStore.loadArtistTopTracks(browseID: artist.id) {
                            saveTrack(track)
                        }
                    }
                }
            }
        }
        return true
    }
}

@MainActor
extension DownloadStore {
    @discardableResult
    func downloadDroppedItems(
        _ items: [MusicDragItem],
        playbackStore: PlaybackStore
    ) -> Bool {
        guard !items.isEmpty else { return false }
        Task {
            let tracks = await playbackStore.resolveTracks(from: items)
            for track in tracks {
                download(track: track)
            }
        }
        return true
    }
}

struct MusicDropBorderModifier: ViewModifier {
    let isTargeted: Bool
    var cornerRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .background(Color.accentColor.opacity(0.10), in: .rect(cornerRadius: cornerRadius))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func musicDropBorder(_ isTargeted: Bool, cornerRadius: CGFloat = 10) -> some View {
        modifier(MusicDropBorderModifier(isTargeted: isTargeted, cornerRadius: cornerRadius))
    }
}
