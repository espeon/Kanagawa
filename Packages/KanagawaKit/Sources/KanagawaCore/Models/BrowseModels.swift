import Foundation

public enum SearchScope: String, CaseIterable, Hashable, Sendable {
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"
}

public struct AlbumSummary: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let year: String?
    public let artworkURL: URL?

    public init(
        id: String,
        title: String,
        artist: String,
        year: String? = nil,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.artworkURL = artworkURL
    }
}

public struct ArtistSummary: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let artworkURL: URL?

    public init(
        id: String,
        name: String,
        subtitle: String? = nil,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.artworkURL = artworkURL
    }
}

public struct PlaylistSummary: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let author: String?
    public let artworkURL: URL?

    public init(
        id: String,
        title: String,
        author: String? = nil,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
    }
}

public enum BrowseItem: Identifiable, Hashable, Codable, Sendable {
    case song(Track)
    case album(AlbumSummary)
    case artist(ArtistSummary)
    case playlist(PlaylistSummary)

    public var id: String {
        switch self {
        case let .song(track): "song:\(track.id)"
        case let .album(album): "album:\(album.id)"
        case let .artist(artist): "artist:\(artist.id)"
        case let .playlist(playlist): "playlist:\(playlist.id)"
        }
    }
}

public struct TopSearchResults: Hashable, Sendable {
    public let featuredResult: BrowseItem?
    public let items: [BrowseItem]

    public init(featuredResult: BrowseItem? = nil, items: [BrowseItem]) {
        self.featuredResult = featuredResult
        self.items = items
    }
}

public struct BrowseShelf: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let items: [BrowseItem]

    public init(id: String = UUID().uuidString, title: String, items: [BrowseItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public struct BrowseMoodChip: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let browseID: String
    public let params: String?
    public let isSelected: Bool

    public init(
        id: String,
        title: String,
        browseID: String,
        params: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.title = title
        self.browseID = browseID
        self.params = params
        self.isSelected = isSelected
    }
}

public struct BrowseCategoryTile: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let browseID: String
    public let params: String?
    public let accentColorARGB: UInt32?

    public init(
        id: String,
        title: String,
        browseID: String,
        params: String? = nil,
        accentColorARGB: UInt32? = nil
    ) {
        self.id = id
        self.title = title
        self.browseID = browseID
        self.params = params
        self.accentColorARGB = accentColorARGB
    }
}

public struct BrowseFeedPage: Hashable, Sendable {
    public let shelves: [BrowseShelf]
    public let continuation: String?
    public let chips: [BrowseMoodChip]
    public let categoryTiles: [BrowseCategoryTile]

    public init(
        shelves: [BrowseShelf],
        continuation: String? = nil,
        chips: [BrowseMoodChip] = [],
        categoryTiles: [BrowseCategoryTile] = []
    ) {
        self.shelves = shelves
        self.continuation = continuation
        self.chips = chips
        self.categoryTiles = categoryTiles
    }
}

public struct BrowseDestinationLink: Hashable, Codable, Sendable {
    public let browseID: String
    public let params: String?

    public init(browseID: String, params: String? = nil) {
        self.browseID = browseID
        self.params = params
    }
}

public struct HistorySection: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let tracks: [Track]

    public init(id: String, title: String, tracks: [Track]) {
        self.id = id
        self.title = title
        self.tracks = tracks
    }
}

public struct AlbumDetail: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let artistID: String?
    public let year: String?
    public let description: String?
    public let artworkURL: URL?
    public let tracks: [Track]
    public let otherVersions: [AlbumSummary]
    public let relatedShelves: [BrowseShelf]

    public init(
        id: String,
        title: String,
        artist: String,
        artistID: String? = nil,
        year: String? = nil,
        description: String? = nil,
        artworkURL: URL? = nil,
        tracks: [Track],
        otherVersions: [AlbumSummary] = [],
        relatedShelves: [BrowseShelf] = []
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artistID = artistID
        self.year = year
        self.description = description
        self.artworkURL = artworkURL
        self.tracks = tracks
        self.otherVersions = otherVersions
        self.relatedShelves = relatedShelves
    }
}

public struct ArtistDetail: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let artworkURL: URL?
    public let subscriptionChannelID: String?
    public let isSubscribed: Bool?
    public let topSongs: [Track]
    public let albums: [AlbumSummary]
    public let albumsLink: BrowseDestinationLink?
    public let singles: [AlbumSummary]
    public let singlesLink: BrowseDestinationLink?
    public let featuredPlaylists: [PlaylistSummary]
    public let relatedArtists: [ArtistSummary]

    public var effectiveChannelID: String {
        subscriptionChannelID ?? id
    }

    public init(
        id: String,
        name: String,
        description: String? = nil,
        artworkURL: URL? = nil,
        subscriptionChannelID: String? = nil,
        isSubscribed: Bool? = nil,
        topSongs: [Track],
        albums: [AlbumSummary],
        albumsLink: BrowseDestinationLink? = nil,
        singles: [AlbumSummary] = [],
        singlesLink: BrowseDestinationLink? = nil,
        featuredPlaylists: [PlaylistSummary] = [],
        relatedArtists: [ArtistSummary] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.artworkURL = artworkURL
        self.subscriptionChannelID = subscriptionChannelID
        self.isSubscribed = isSubscribed
        self.topSongs = topSongs
        self.albums = albums
        self.albumsLink = albumsLink
        self.singles = singles
        self.singlesLink = singlesLink
        self.featuredPlaylists = featuredPlaylists
        self.relatedArtists = relatedArtists
    }
}
