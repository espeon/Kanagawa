import Foundation

public struct LibrarySnapshot: Hashable, Sendable {
    public let likedTracks: [Track]
    public let savedAlbums: [AlbumSummary]
    public let savedPlaylists: [PlaylistSummary]
    public let savedArtists: [ArtistSummary]

    public init(
        likedTracks: [Track] = [],
        savedAlbums: [AlbumSummary] = [],
        savedPlaylists: [PlaylistSummary] = [],
        savedArtists: [ArtistSummary] = []
    ) {
        self.likedTracks = likedTracks
        self.savedAlbums = savedAlbums
        self.savedPlaylists = savedPlaylists
        self.savedArtists = savedArtists
    }
}
