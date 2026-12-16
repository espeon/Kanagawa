import Foundation

public enum TrackRating: String, Codable, Hashable, Sendable {
    case liked
    case indifferent
    case disliked
}

public enum MusicBackendError: Error, LocalizedError, Sendable {
    case invalidURL
    case unsupportedContainer(itag: Int, mimeType: String)
    case streamResolutionFailed(String)
    case itemNotFound(String)
    case authenticationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Resolved stream URL is invalid."
        case let .unsupportedContainer(itag, mimeType):
            "Unsupported audio container (itag \(itag), \(mimeType))."
        case let .streamResolutionFailed(reason):
            "Stream resolution failed: \(reason)"
        case let .itemNotFound(detail):
            "Requested item could not be found: \(detail)"
        case let .authenticationFailed(reason):
            "Google sign-in verification failed: \(reason)"
        }
    }
}

public protocol MusicBackend: Sendable {
    func searchSongs(query: String, audioTracksOnly: Bool) async throws -> [Track]
    func search(query: String, scope: SearchScope, audioTracksOnly: Bool) async throws -> [BrowseItem]
    func searchTopResults(query: String, audioTracksOnly: Bool) async throws -> [BrowseItem]
    func fetchHomeFeed() async throws -> [BrowseShelf]
    func fetchExploreFeed() async throws -> [BrowseShelf]
    func fetchHomeFeedPage(continuation: String?) async throws -> BrowseFeedPage
    func fetchHomeFeedPage(params: String?, continuation: String?) async throws -> BrowseFeedPage
    func fetchExploreFeedPage(continuation: String?) async throws -> BrowseFeedPage
    func fetchBrowseCollection(browseID: String, params: String?, continuation: String?) async throws -> BrowseFeedPage
    func fetchListeningHistory() async throws -> [HistorySection]
    func fetchAlbum(browseID: String) async throws -> AlbumDetail
    func fetchArtist(browseID: String) async throws -> ArtistDetail
    func fetchUpNext(videoID: String) async throws -> [Track]
    func fetchUpNext(videoID: String, playlistID: String?) async throws -> [Track]
    func fetchInnerTubeLyrics(videoID: String) async throws -> String?
    func resolveStream(for trackID: String, forceRefresh: Bool) async throws -> ResolvedStream
    func resolveStream(for trackID: String, forceRefresh: Bool, excludingClients: Set<String>) async throws -> ResolvedStream
    func fetchLibrarySnapshot() async throws -> LibrarySnapshot
    func setTrackLiked(videoID: String, liked: Bool) async throws
    func setTrackRating(videoID: String, rating: TrackRating) async throws
    func setArtistSubscribed(channelID: String, subscribed: Bool) async throws
    func fetchSearchSuggestions(query: String) async throws -> [String]
    func addTrackToPlaylist(videoID: String, playlistID: String) async throws
    func createPlaylist(title: String) async throws -> PlaylistSummary
    func reportPlayback(videoID: String, watchedSeconds: Int, playlistID: String?) async throws
    func restoreSession() async -> AccountProfile?
    func applySession(cookies: [String: String], sapisid: String, dataSyncId: String?) async throws -> AccountProfile
    func fetchBrandAccounts() async -> [BrandAccount]
    func switchBrandAccount(dataSyncId: String?) async throws -> AccountProfile
    func signOut() async
    func currentAccount() async -> AccountProfile?
}

public extension MusicBackend {
    func searchSongs(query: String) async throws -> [Track] {
        try await searchSongs(query: query, audioTracksOnly: true)
    }

    func searchTopResults(query: String, audioTracksOnly: Bool) async throws -> [BrowseItem] {
        async let songs = search(query: query, scope: .songs, audioTracksOnly: audioTracksOnly)
        async let albums = search(query: query, scope: .albums, audioTracksOnly: audioTracksOnly)
        async let artists = search(query: query, scope: .artists, audioTracksOnly: audioTracksOnly)
        async let playlists = search(query: query, scope: .playlists, audioTracksOnly: audioTracksOnly)
        let groups = try await (songs, albums, artists, playlists)

        var results: [BrowseItem] = []
        var seen = Set<String>()
        for group in [groups.0, groups.1, groups.2, groups.3] {
            for item in group where seen.insert(item.id).inserted {
                results.append(item)
            }
        }
        return results
    }

    func restoreSession() async -> AccountProfile? { nil }

    func applySession(cookies: [String: String], sapisid: String) async throws -> AccountProfile {
        try await applySession(cookies: cookies, sapisid: sapisid, dataSyncId: nil)
    }

    func applySession(cookies: [String: String], sapisid: String, dataSyncId: String?) async throws -> AccountProfile {
        throw MusicBackendError.authenticationFailed("Authentication is not supported by this backend.")
    }

    func fetchBrandAccounts() async -> [BrandAccount] { [] }

    func switchBrandAccount(dataSyncId: String?) async throws -> AccountProfile {
        throw MusicBackendError.authenticationFailed("Account switching is not supported by this backend.")
    }

    func signOut() async {}

    func currentAccount() async -> AccountProfile? { nil }

    func fetchLibrarySnapshot() async throws -> LibrarySnapshot { LibrarySnapshot() }

    func resolveStream(for trackID: String, forceRefresh: Bool, excludingClients: Set<String>) async throws -> ResolvedStream {
        try await resolveStream(for: trackID, forceRefresh: forceRefresh)
    }

    func fetchHomeFeedPage(continuation: String?) async throws -> BrowseFeedPage {
        guard continuation == nil else { return BrowseFeedPage(shelves: [], continuation: nil) }
        return BrowseFeedPage(shelves: try await fetchHomeFeed(), continuation: nil)
    }

    func fetchHomeFeedPage(params: String?, continuation: String?) async throws -> BrowseFeedPage {
        try await fetchHomeFeedPage(continuation: continuation)
    }

    func fetchExploreFeedPage(continuation: String?) async throws -> BrowseFeedPage {
        guard continuation == nil else { return BrowseFeedPage(shelves: [], continuation: nil) }
        return BrowseFeedPage(shelves: try await fetchExploreFeed(), continuation: nil)
    }

    func fetchBrowseCollection(
        browseID: String,
        params: String?,
        continuation: String?
    ) async throws -> BrowseFeedPage {
        BrowseFeedPage(shelves: [], continuation: nil)
    }

    func fetchListeningHistory() async throws -> [HistorySection] {
        []
    }

    func fetchUpNext(videoID: String, playlistID: String?) async throws -> [Track] {
        try await fetchUpNext(videoID: videoID)
    }

    func setTrackLiked(videoID: String, liked: Bool) async throws {
        try await setTrackRating(videoID: videoID, rating: liked ? .liked : .indifferent)
    }

    func setTrackRating(videoID: String, rating: TrackRating) async throws {}

    func setArtistSubscribed(channelID: String, subscribed: Bool) async throws {}

    func reportPlayback(videoID: String, watchedSeconds: Int, playlistID: String?) async throws {}

    func fetchSearchSuggestions(query: String) async throws -> [String] { [] }

    func addTrackToPlaylist(videoID: String, playlistID: String) async throws {}

    func createPlaylist(title: String) async throws -> PlaylistSummary {
        throw MusicBackendError.itemNotFound(title)
    }
}
