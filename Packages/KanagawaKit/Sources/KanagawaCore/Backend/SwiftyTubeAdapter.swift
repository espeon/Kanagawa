import Foundation
import SwiftyTube

public actor SwiftyTubeAdapter: MusicBackend {
    private let client: InnerTubeClient
    private let authStore: KeychainAuthStore
    private var streamCache: [String: ResolvedStream] = [:]
    private var cachedAccount: AccountProfile?

    public init(
        config: SwiftyTubeConfig = .music,
        authStore: KeychainAuthStore = KeychainAuthStore()
    ) {
        self.client = InnerTubeClient(config: config)
        self.authStore = authStore
    }

    public func currentAccount() async -> AccountProfile? {
        cachedAccount
    }

    public func restoreSession() async -> AccountProfile? {
        let state = await authStore.currentState()
        guard state.isSignedIn else {
            cachedAccount = nil
            await client.loadState(from: authStore)
            return nil
        }

        await client.loadState(from: authStore)
        if let profile = await fetchVerifiedAccountProfile() {
            streamCache.removeAll()
            await StreamCache.shared.clear()
            cachedAccount = profile
            return profile
        }

        // Single offscreen accounts.google.com round trip to rotate stale PSIDTS tokens.
        let refreshedCookies = await SessionTokenRefresher.shared.refreshRotatedTokens(
            baseCookies: state.cookies
        )
        guard !refreshedCookies.isEmpty else {
            cachedAccount = nil
            return nil
        }

        let updatedState = SessionAuthState(
            cookies: refreshedCookies,
            sapisid: refreshedCookies["SAPISID"] ?? refreshedCookies["__Secure-3PAPISID"] ?? state.sapisid,
            visitorData: state.visitorData,
            dataSyncId: state.dataSyncId
        )
        try? await authStore.save(updatedState)
        await client.loadState(from: authStore)

        let profile = await fetchVerifiedAccountProfile()
        if profile != nil {
            streamCache.removeAll()
            await StreamCache.shared.clear()
        }
        cachedAccount = profile
        return profile
    }

    public func applySession(
        cookies: [String: String],
        sapisid: String,
        dataSyncId: String? = nil
    ) async throws -> AccountProfile {
        let initialDataSyncId: String? = (dataSyncId?.contains("||") == true) ? dataSyncId : nil
        let barePageIdHint: String? = (dataSyncId?.contains("||") == false && dataSyncId?.isEmpty == false) ? dataSyncId : nil

        let initialState = SessionAuthState(
            cookies: cookies,
            sapisid: sapisid,
            visitorData: nil,
            dataSyncId: initialDataSyncId
        )
        try await authStore.save(initialState)
        await client.loadState(from: authStore)
        streamCache.removeAll()
        await StreamCache.shared.clear()

        if let barePageIdHint {
            let accounts = await fetchBrandAccounts()
            if let match = accounts.first(where: { $0.pageId == barePageIdHint }),
               let fullToken = match.dataSyncId {
                let updated = SessionAuthState(
                    cookies: cookies,
                    sapisid: sapisid,
                    visitorData: initialState.visitorData,
                    dataSyncId: fullToken
                )
                try await authStore.save(updated)
                await client.loadState(from: authStore)
            }
        }

        guard let profile = await fetchVerifiedAccountProfile() else {
            try? await authStore.clear()
            await client.loadState(from: authStore)
            cachedAccount = nil
            throw MusicBackendError.authenticationFailed("Google returned a guest session. Please try signing in again.")
        }

        cachedAccount = profile
        return profile
    }

    public func fetchBrandAccounts() async -> [BrandAccount] {
        guard let accounts = try? await client.accountsList() else {
            return []
        }
        return accounts.enumerated().map { index, info in
            BrandAccount(
                id: info.dataSyncId ?? "\(info.name)_\(index)",
                name: info.name,
                handle: info.handle,
                byline: info.byline,
                avatarURL: info.thumbnailUrl.flatMap(URL.init(string:)),
                dataSyncId: info.dataSyncId,
                pageId: info.pageId,
                isSelected: info.isSelected
            )
        }
    }

    public func switchBrandAccount(dataSyncId: String?) async throws -> AccountProfile {
        let current = await authStore.currentState()
        guard current.isSignedIn else {
            throw MusicBackendError.authenticationFailed("Sign in before switching channels.")
        }

        let updated = SessionAuthState(
            cookies: current.cookies,
            sapisid: current.sapisid,
            visitorData: current.visitorData,
            dataSyncId: dataSyncId
        )
        try await authStore.save(updated)
        await client.loadState(from: authStore)
        streamCache.removeAll()
        await StreamCache.shared.clear()

        guard let profile = await fetchVerifiedAccountProfile() else {
            try? await authStore.save(current)
            await client.loadState(from: authStore)
            throw MusicBackendError.authenticationFailed("Could not switch to the selected channel.")
        }

        cachedAccount = profile
        return profile
    }

    public func signOut() async {
        try? await authStore.clear()
        await client.loadState(from: authStore)
        streamCache.removeAll()
        await StreamCache.shared.clear()
        cachedAccount = nil
    }

    private func fetchVerifiedAccountProfile() async -> AccountProfile? {
        guard let info = try? await client.accountInfo(),
              !info.name.isEmpty,
              info.name != "Guest" else {
            return nil
        }
        return AccountProfile(
            name: info.name,
            email: info.email,
            channelHandle: info.channelHandle,
            avatarURL: info.thumbnailUrl.flatMap(URL.init(string:))
        )
    }

    public func searchSongs(query: String, audioTracksOnly: Bool = true) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        return try await client.searchMusicSongs(
            query: trimmed,
            params: "EgWKAQIIAWoKEAMQBBAJEAoQBQ==",
            audioTracksOnly: audioTracksOnly
        )
    }

    public func search(
        query: String,
        scope: SearchScope,
        audioTracksOnly: Bool = true
    ) async throws -> [BrowseItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let params: String = switch scope {
        case .songs: "EgWKAQIIAWoKEAMQBBAJEAoQBQ=="
        case .albums: "EgWKAQIYAWoKEAMQBBAJEAoQBQ=="
        case .artists: "EgWKAQIgAWoKEAMQBBAJEAoQBQ=="
        case .playlists: "EgWKAQIoAWoKEAMQBBAJEAoQBQ=="
        }

        return try await client.searchMusicItems(
            query: trimmed,
            params: params,
            scope: scope,
            audioTracksOnly: audioTracksOnly
        )
    }

    public func searchTopResults(query: String) async throws -> TopSearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return TopSearchResults(items: []) }
        return try await client.searchMusicTopResults(query: trimmed)
    }

    public func fetchHomeFeed() async throws -> [BrowseShelf] {
        try await fetchHomeFeedPage(continuation: nil).shelves
    }

    public func fetchExploreFeed() async throws -> [BrowseShelf] {
        try await fetchExploreFeedPage(continuation: nil).shelves
    }

    public func fetchHomeFeedPage(continuation: String?) async throws -> BrowseFeedPage {
        try await fetchHomeFeedPage(params: nil, continuation: continuation)
    }

    public func fetchHomeFeedPage(params: String?, continuation: String?) async throws -> BrowseFeedPage {
        try await client.fetchMusicFeedPage(browseID: "FEmusic_home", params: params, continuation: continuation)
    }

    public func fetchExploreFeedPage(continuation: String?) async throws -> BrowseFeedPage {
        try await client.fetchMusicFeedPage(browseID: "FEmusic_explore", continuation: continuation)
    }

    public func fetchBrowseCollection(
        browseID: String,
        params: String?,
        continuation: String?
    ) async throws -> BrowseFeedPage {
        try await client.fetchMusicCollectionPage(
            browseID: browseID,
            params: params,
            continuation: continuation
        )
    }

    public func fetchListeningHistory() async throws -> [HistorySection] {
        let state = await authStore.currentState()
        guard state.isSignedIn else { return [] }
        return try await client.fetchMusicHistory()
    }

    public func fetchAlbum(browseID: String) async throws -> AlbumDetail {
        guard let detail = try await client.fetchMusicAlbum(browseID: browseID) else {
            throw MusicBackendError.itemNotFound(browseID)
        }
        return detail
    }

    public func fetchArtist(browseID: String) async throws -> ArtistDetail {
        guard let detail = try await client.fetchMusicArtist(browseID: browseID) else {
            throw MusicBackendError.itemNotFound(browseID)
        }
        return detail
    }

    public func fetchUpNext(videoID: String) async throws -> [Track] {
        try await fetchUpNext(videoID: videoID, playlistID: nil)
    }

    public func fetchUpNext(videoID: String, playlistID: String?) async throws -> [Track] {
        try await client.fetchMusicUpNext(videoID: videoID, playlistID: playlistID)
    }

    static func resolvedRadioPlaylistID(videoID: String, playlistID: String?) -> String {
        if let playlistID = playlistID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !playlistID.isEmpty {
            return playlistID
        }
        return "RDAMVM\(videoID)"
    }

    public func fetchInnerTubeLyrics(videoID: String) async throws -> String? {
        try await client.fetchMusicLyrics(videoID: videoID)
    }

    public func fetchLibrarySnapshot() async throws -> LibrarySnapshot {
        let state = await authStore.currentState()
        guard state.isSignedIn else {
            return LibrarySnapshot()
        }

        async let likedTracksTask = fetchLikedSongs()
        async let savedAlbumsTask = fetchSavedAlbums()
        async let savedPlaylistsTask = fetchSavedPlaylists()
        async let savedArtistsTask = fetchSavedArtists()

        return LibrarySnapshot(
            likedTracks: await likedTracksTask,
            savedAlbums: await savedAlbumsTask,
            savedPlaylists: await savedPlaylistsTask,
            savedArtists: await savedArtistsTask
        )
    }

    public func setTrackLiked(videoID: String, liked: Bool) async throws {
        try await setTrackRating(videoID: videoID, rating: liked ? .liked : .indifferent)
    }

    public func setTrackRating(videoID: String, rating: TrackRating) async throws {
        let state = await authStore.currentState()
        guard state.isSignedIn else { return }

        try await client.setMusicTrackRating(videoID: videoID, rating: rating)
    }

    public func setArtistSubscribed(channelID: String, subscribed: Bool) async throws {
        let state = await authStore.currentState()
        guard state.isSignedIn else { return }

        try await client.setMusicArtistSubscribed(channelID: channelID, subscribed: subscribed)
    }

    public func fetchSearchSuggestions(query: String) async throws -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return try await SearchSuggestions.suggest(query: trimmed)
    }

    public func addTrackToPlaylist(videoID: String, playlistID: String) async throws {
        let state = await authStore.currentState()
        guard state.isSignedIn else {
            throw MusicBackendError.authenticationFailed("Sign in to edit playlists.")
        }
        try await client.addMusicVideo(videoID: videoID, toPlaylistID: playlistID)
    }

    public func createPlaylist(title: String) async throws -> PlaylistSummary {
        let state = await authStore.currentState()
        guard state.isSignedIn else {
            throw MusicBackendError.authenticationFailed("Sign in to create playlists.")
        }
        return try await client.createMusicPlaylist(title: title)
    }

    private func fetchLikedSongs() async -> [Track] {
        (try? await client.fetchMusicLikedSongs()) ?? []
    }

    private func fetchSavedAlbums() async -> [AlbumSummary] {
        (try? await client.fetchMusicSavedAlbums()) ?? []
    }

    private func fetchSavedPlaylists() async -> [PlaylistSummary] {
        (try? await client.fetchMusicSavedPlaylists()) ?? []
    }

    private func fetchSavedArtists() async -> [ArtistSummary] {
        (try? await client.fetchMusicSavedArtists()) ?? []
    }

    public static func fallbackChain(isAuthenticated: Bool) -> [FallbackClient] {
        guard isAuthenticated else {
            return ClientFallbackChain.preferred
        }

        let authenticatedFirst: [FallbackClient] = [
            FallbackClient(client: .webRemix, skipValidation: false),
            FallbackClient(client: .tvHtml5, skipValidation: false),
            FallbackClient(client: .web, skipValidation: false)
        ]
        let authenticatedNames = Set(authenticatedFirst.map(\.client.clientName))
        let unauthenticatedTail = ClientFallbackChain.preferred.filter {
            !authenticatedNames.contains($0.client.clientName)
        }
        return authenticatedFirst + unauthenticatedTail
    }

    static func fallbackClientDescriptors(isAuthenticated: Bool) -> [(clientName: String, loginSupported: Bool)] {
        fallbackChain(isAuthenticated: isAuthenticated).map {
            ($0.client.clientName, $0.client.loginSupported)
        }
    }

    static func userAgent(forClientName clientName: String) -> String? {
        switch clientName {
        case YouTubeClient.webRemix.clientName: YouTubeClient.webRemix.userAgent
        case YouTubeClient.web.clientName: YouTubeClient.web.userAgent
        case YouTubeClient.tvHtml5.clientName: YouTubeClient.tvHtml5.userAgent
        case YouTubeClient.tvHtml5SimplyEmbedded.clientName: YouTubeClient.tvHtml5SimplyEmbedded.userAgent
        case YouTubeClient.iOS.clientName: YouTubeClient.iOS.userAgent
        case YouTubeClient.visionOS.clientName: YouTubeClient.visionOS.userAgent
        case YouTubeClient.androidVr1_65_10.clientName: YouTubeClient.androidVr1_65_10.userAgent
        case YouTubeClient.mobile.clientName: YouTubeClient.mobile.userAgent
        default: nil
        }
    }

    public func resolveStream(for trackID: String, forceRefresh: Bool = false) async throws -> ResolvedStream {
        try await resolveStream(for: trackID, forceRefresh: forceRefresh, excludingClients: [])
    }

    public func resolveStream(
        for trackID: String,
        forceRefresh: Bool,
        excludingClients: Set<String>
    ) async throws -> ResolvedStream {
        if !forceRefresh,
           excludingClients.isEmpty,
           let cached = streamCache[trackID],
           !cached.isExpired() {
            return cached
        }
        if forceRefresh || !excludingClients.isEmpty {
            streamCache.removeValue(forKey: trackID)
        }

        let authState = await authStore.currentState()
        let sessionId = authState.dataSyncId ?? authState.visitorData

        let baseChain = Self.fallbackChain(isAuthenticated: authState.isSignedIn)
        let filteredChain = baseChain.filter { !excludingClients.contains($0.client.clientName) }
        let chain = filteredChain.isEmpty ? baseChain : filteredChain

        let policy = FallbackPolicy(
            useCache: !forceRefresh && excludingClients.isEmpty,
            storeInCache: true,
            validateStreams: true,
            expiredCacheFallback: false,
            preferAAC: false
        )
        let request = StreamResolveRequest(
            videoId: trackID,
            chain: chain,
            options: StreamResolveOptions(audioQuality: .high),
            policy: policy
        )

        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { videoId in
            await Self.generatePoTokenWithTimeout(videoId: videoId, sessionId: sessionId)
        }

        let result: PlaybackResult
        do {
            result = try await StreamFallback.resolveFirstValid(
                request,
                using: client,
                providers: providers
            )
        } catch {
            AppLogStore.shared.log(
                "Stream resolve failed track=\(trackID) forceRefresh=\(forceRefresh) excluded=\(excludingClients.sorted().joined(separator: ",")): \(error.localizedDescription)",
                level: .error,
                category: "Backend"
            )
            throw MusicBackendError.streamResolutionFailed(error.localizedDescription)
        }

        guard let url = URL(string: result.streamUrl) else {
            throw MusicBackendError.invalidURL
        }
        guard let container = AudioContainer.detect(itag: result.itag, mimeType: result.mimeType) else {
            throw MusicBackendError.unsupportedContainer(itag: result.itag, mimeType: result.mimeType)
        }

        let resolved = ResolvedStream(
            trackID: trackID,
            url: url,
            itag: result.itag,
            container: container,
            mimeType: result.mimeType,
            bitrate: result.bitrate,
            duration: result.duration.map(TimeInterval.init),
            loudnessDb: result.loudnessDb,
            clientName: result.clientName,
            userAgent: Self.userAgent(forClientName: result.clientName),
            contentKind: Self.classifyContentKind(musicVideoType: result.musicVideoType),
            expiresAt: Date().addingTimeInterval(TimeInterval(max(result.expiresInSeconds, 60)))
        )
        AppLogStore.shared.log(
            "Resolved stream track=\(trackID) client=\(resolved.clientName) itag=\(resolved.itag) container=\(resolved.container.rawValue) bitrate=\(resolved.bitrate / 1000)kbps excluded=\(excludingClients.sorted().joined(separator: ","))",
            level: .info,
            category: "Backend"
        )
        streamCache[trackID] = resolved
        return resolved
    }

    public func invalidateCachedStream(for trackID: String) {
        streamCache.removeValue(forKey: trackID)
    }

    private static func generatePoTokenWithTimeout(
        videoId: String,
        sessionId: String?,
        timeoutSeconds: TimeInterval = 10
    ) async -> PoTokenResult? {
        enum Outcome: Sendable {
            case token(PoTokenResult?)
            case timedOut
        }

        return await withTaskGroup(of: Outcome.self, returning: PoTokenResult?.self) { group in
            group.addTask {
                do {
                    let result = try await PoTokenGenerator.shared.generate(
                        videoId: videoId,
                        sessionId: sessionId
                    )
                    return .token(result)
                } catch {
                    AppLogStore.shared.log(
                        "PoToken generation failed video=\(videoId): \(error.localizedDescription)",
                        level: .warning,
                        category: "Backend"
                    )
                    return .token(nil)
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                return .timedOut
            }

            let first = await group.next() ?? .timedOut
            group.cancelAll()
            switch first {
            case let .token(result):
                return result
            case .timedOut:
                AppLogStore.shared.log(
                    "PoToken generation timed out after \(Int(timeoutSeconds))s video=\(videoId); continuing without PoToken",
                    level: .warning,
                    category: "Backend"
                )
                return nil
            }
        }
    }

    public func reportPlayback(videoID: String, watchedSeconds: Int, playlistID: String?) async throws {
        let authState = await authStore.currentState()
        guard authState.isSignedIn else { return }

        do {
            try await client.recordWatchAndTime(
                videoId: videoID,
                watchedSeconds: max(watchedSeconds, 1),
                playlistId: playlistID,
                client: .webRemix
            )
            AppLogStore.shared.log(
                "Reported YouTube Music playback video=\(videoID) watched=\(max(watchedSeconds, 1))s",
                level: .info,
                category: "Scrobble"
            )
        } catch {
            AppLogStore.shared.log(
                "YouTube Music history report failed video=\(videoID): \(error.localizedDescription)",
                level: .warning,
                category: "Scrobble"
            )
            throw error
        }
    }

    // MARK: - Search & Feed JSON Parsing

    static func parseSongSearchResults(
        from json: [String: Any],
        audioTracksOnly: Bool = true
    ) -> [Track] {
        var renderers: [[String: Any]] = []
        collectRenderers(named: "musicResponsiveListItemRenderer", in: json, into: &renderers)

        var seen = Set<String>()
        var tracks: [Track] = []
        tracks.reserveCapacity(renderers.count)

        for renderer in renderers {
            guard let track = parseSongRenderer(renderer, audioTracksOnly: audioTracksOnly),
                  seen.insert(track.id).inserted else {
                continue
            }
            tracks.append(track)
        }
        return tracks
    }

    static func parseScopedSearchResults(
        from json: [String: Any],
        scope: SearchScope,
        audioTracksOnly: Bool
    ) -> [BrowseItem] {
        switch scope {
        case .songs:
            return parseSongSearchResults(from: json, audioTracksOnly: audioTracksOnly).map { .song($0) }
        case .albums, .artists, .playlists:
            var renderers: [[String: Any]] = []
            collectRenderers(named: "musicResponsiveListItemRenderer", in: json, into: &renderers)

            var seen = Set<String>()
            var items: [BrowseItem] = []

            for renderer in renderers {
                guard let browseID = extractBrowseID(from: renderer),
                      seen.insert(browseID).inserted else {
                    continue
                }
                let columns = (renderer["flexColumns"] as? [[String: Any]]) ?? []
                let title = extractColumnText(at: 0, in: columns) ?? "Untitled"
                let subtitleParts = cleanSubtitleParts(extractColumnRuns(at: 1, in: columns))
                let rawThumb = extractThumbnailURL(from: renderer)
                let artworkURL = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.cardPx).flatMap(URL.init(string:))

                switch scope {
                case .albums:
                    let artist = subtitleParts.first(where: { !$0.lowercased().contains("album") && !$0.lowercased().contains("ep") && !$0.lowercased().contains("single") })
                        ?? subtitleParts.first
                        ?? "Unknown Artist"
                    let year = subtitleParts.last(where: { $0.count == 4 && Int($0) != nil })
                    items.append(.album(AlbumSummary(id: browseID, title: title, artist: artist, year: year, artworkURL: artworkURL)))
                case .artists:
                    items.append(.artist(ArtistSummary(id: browseID, name: title, subtitle: subtitleParts.joined(separator: " • "), artworkURL: artworkURL)))
                case .playlists:
                    items.append(.playlist(PlaylistSummary(id: browseID, title: title, author: subtitleParts.first, artworkURL: artworkURL)))
                case .songs:
                    break
                }
            }
            return items
        }
    }

    static func parseTopSearchFeaturedResult(from json: [String: Any]) -> BrowseItem? {
        var cardShelves = topSearchSections(in: json).compactMap {
            $0["musicCardShelfRenderer"] as? [String: Any]
        }
        if cardShelves.isEmpty {
            collectRenderers(named: "musicCardShelfRenderer", in: json, into: &cardShelves)
        }
        guard let card = cardShelves.first else { return nil }

        if let headerItem = parseCardShelfHeaderItem(card) {
            return headerItem
        }

        for entry in (card["contents"] as? [[String: Any]]) ?? [] {
            if let renderer = entry["musicResponsiveListItemRenderer"] as? [String: Any],
               let item = parseTopSearchItem(renderer) {
                return item
            }
            if let renderer = entry["musicTwoRowItemRenderer"] as? [String: Any],
               let item = parseTwoRowItem(renderer) {
                return item
            }
        }

        var renderers: [[String: Any]] = []
        collectRenderers(named: "musicResponsiveListItemRenderer", in: card, into: &renderers)
        for renderer in renderers {
            if let item = parseTopSearchItem(renderer) {
                return item
            }
        }
        return nil
    }

    private static func parseCardShelfHeaderItem(_ card: [String: Any]) -> BrowseItem? {
        guard let onTap = card["onTap"] as? [String: Any],
              let title = runsText(card["title"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        let subtitleRunDicts = (card["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
        let subtitleRuns = runsArray(card["subtitle"] as? [String: Any])
        let subtitleParts = cleanSubtitleParts(subtitleRuns)
        let artworkURL = ArtworkURLs.artwork(
            extractThumbnailURL(from: card),
            at: ArtworkURLs.cardPx
        ).flatMap(URL.init(string:))

        if let watch = onTap["watchEndpoint"] as? [String: Any],
           let videoID = watch["videoId"] as? String,
           !videoID.isEmpty {
            let musicVideoType = extractMusicVideoType(fromNavigationEndpoint: onTap)
            if musicVideoType == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" {
                return nil
            }
            let headerSubtitle = ((card["header"] as? [String: Any])?["musicCardShelfHeaderBasicRenderer"] as? [String: Any])?["subtitle"] as? [String: Any]
            let meta = extractTrackSubtitleMetadata(from: [
                subtitleRunDicts,
                (card["strapline"] as? [String: Any])?["runs"] as? [[String: Any]] ?? [],
                (card["shortBylineText"] as? [String: Any])?["runs"] as? [[String: Any]] ?? [],
                (card["longBylineText"] as? [String: Any])?["runs"] as? [[String: Any]] ?? [],
                headerSubtitle?["runs"] as? [[String: Any]] ?? []
            ])
            let artistParts = meta.artist.map { [$0] } ?? []
            let album = meta.album
            let duration = meta.duration
            let subtitleRunDicts = ((card["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]]) ?? []
            let ids = extractBrowseIDs(from: subtitleRunDicts)
            return .song(
                Track(
                    id: videoID,
                    title: title,
                    artist: artistParts.isEmpty ? "Unknown Artist" : artistParts.joined(separator: ", "),
                    album: album,
                    duration: duration,
                    artworkURL: artworkURL ?? URL(string: ArtworkURLs.fallback(for: videoID)),
                    artistID: ids.artistID,
                    albumID: ids.albumID,
                    radioPlaylistID: extractRadioPlaylistID(from: watch),
                    isAudioTrack: classifyAudioTrack(musicVideoType: musicVideoType),
                    contentKind: classifyContentKind(musicVideoType: musicVideoType)
                )
            )
        }

        if let browse = onTap["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String,
           !browseID.isEmpty {
            let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
            if pageType == "MUSIC_PAGE_TYPE_ARTIST"
                || pageType == "MUSIC_PAGE_TYPE_USER_CHANNEL"
                || browseID.hasPrefix("UC")
                || browseID.hasPrefix("MPLA") {
                return .artist(
                    ArtistSummary(
                        id: browseID,
                        name: title,
                        subtitle: subtitleParts.joined(separator: " • "),
                        artworkURL: artworkURL
                    )
                )
            }
            if pageType == "MUSIC_PAGE_TYPE_PLAYLIST" || browseID.hasPrefix("VL") {
                return .playlist(
                    PlaylistSummary(
                        id: browseID,
                        title: title,
                        author: subtitleParts.first(where: { $0.caseInsensitiveCompare("Playlist") != .orderedSame }),
                        artworkURL: artworkURL
                    )
                )
            }
            let artist = subtitleParts.first(where: {
                !["album", "ep", "single"].contains($0.lowercased())
            }) ?? subtitleParts.first ?? "Unknown Artist"
            let year = subtitleParts.last(where: { $0.count == 4 && Int($0) != nil })
            return .album(
                AlbumSummary(
                    id: browseID,
                    title: title,
                    artist: artist,
                    year: year,
                    artworkURL: artworkURL
                )
            )
        }

        return nil
    }

    static func parseTopSearchResults(from json: [String: Any]) -> TopSearchResults {
        let featuredResult = parseTopSearchFeaturedResult(from: json)
        var seen = Set<String>()
        if let featuredResult {
            seen.insert(featuredResult.id)
        }

        var items: [BrowseItem] = []
        for section in topSearchSections(in: json) {
            let contents = (section["musicShelfRenderer"] as? [String: Any])?["contents"] as? [[String: Any]]
                ?? (section["musicCarouselShelfRenderer"] as? [String: Any])?["contents"] as? [[String: Any]]
                ?? (section["musicCardShelfRenderer"] as? [String: Any])?["contents"] as? [[String: Any]]
                ?? []
            for entry in contents {
                let item: BrowseItem?
                if let renderer = entry["musicResponsiveListItemRenderer"] as? [String: Any] {
                    item = parseTopSearchItem(renderer)
                } else if let renderer = entry["musicTwoRowItemRenderer"] as? [String: Any] {
                    item = parseTwoRowItem(renderer)
                } else {
                    item = nil
                }
                if let item, seen.insert(item.id).inserted {
                    items.append(item)
                }
            }
        }
        return TopSearchResults(featuredResult: featuredResult, items: items)
    }

    private static func topSearchSections(in json: [String: Any]) -> [[String: Any]] {
        let contents = (json["contents"] as? [String: Any]) ?? json
        let twoColumn = contents["twoColumnSearchResultsRenderer"] as? [String: Any]
        if let primaryContents = twoColumn?["primaryContents"] as? [String: Any],
           let sectionList = primaryContents["sectionListRenderer"] as? [String: Any],
           let sections = sectionList["contents"] as? [[String: Any]] {
            return sections
        }

        let singleColumn = contents["singleColumnSearchResultsRenderer"] as? [String: Any]
        if let tabbed = (singleColumn?["tabbedSearchResultsRenderer"] as? [String: Any])
            ?? (contents["tabbedSearchResultsRenderer"] as? [String: Any]),
           let tabs = tabbed["tabs"] as? [[String: Any]] {
            for tab in tabs {
                guard let tabRenderer = tab["tabRenderer"] as? [String: Any],
                      let content = tabRenderer["content"] as? [String: Any],
                      let sectionList = content["sectionListRenderer"] as? [String: Any],
                      let sections = sectionList["contents"] as? [[String: Any]] else {
                    continue
                }
                return sections
            }
        }

        var sectionLists: [[String: Any]] = []
        collectRenderers(named: "sectionListRenderer", in: json, into: &sectionLists)
        if let sections = sectionLists.first?["contents"] as? [[String: Any]] {
            return sections
        }
        return []
    }

    private static func parseTopSearchItem(_ renderer: [String: Any]) -> BrowseItem? {
        if let track = parseSongRenderer(renderer, audioTracksOnly: false) {
            return .song(track)
        }
        guard let browseID = extractBrowseID(from: renderer) else { return nil }

        let columns = (renderer["flexColumns"] as? [[String: Any]]) ?? []
        let title = extractColumnText(at: 0, in: columns) ?? "Untitled"
        let rawSubtitle = extractColumnRuns(at: 1, in: columns)
        let subtitleParts = cleanSubtitleParts(
            rawSubtitle.isEmpty ? runsArray(renderer["subtitle"] as? [String: Any]) : rawSubtitle
        )
        let artworkURL = ArtworkURLs.artwork(
            extractThumbnailURL(from: renderer),
            at: ArtworkURLs.cardPx
        ).flatMap(URL.init(string:))
        let browse = ((renderer["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])
        let pageType = ((browse?["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String

        if pageType == "MUSIC_PAGE_TYPE_ARTIST"
            || pageType == "MUSIC_PAGE_TYPE_USER_CHANNEL"
            || browseID.hasPrefix("UC")
            || browseID.hasPrefix("MPLA") {
            return .artist(ArtistSummary(
                id: browseID,
                name: title,
                subtitle: subtitleParts.joined(separator: " • "),
                artworkURL: artworkURL
            ))
        }
        if pageType == "MUSIC_PAGE_TYPE_PLAYLIST" || browseID.hasPrefix("VL") {
            return .playlist(PlaylistSummary(id: browseID, title: title, author: subtitleParts.first, artworkURL: artworkURL))
        }

        let artist = subtitleParts.first(where: {
            !["album", "ep", "single"].contains($0.lowercased())
        }) ?? subtitleParts.first ?? "Unknown Artist"
        let year = subtitleParts.last(where: { $0.count == 4 && Int($0) != nil })
        return .album(AlbumSummary(
            id: browseID,
            title: title,
            artist: artist,
            year: year,
            artworkURL: artworkURL
        ))
    }

    static func parseFeedShelves(from json: [String: Any]) -> [BrowseShelf] {
        var shelfNodes: [[String: Any]] = []
        collectRenderers(named: "musicCarouselShelfRenderer", in: json, into: &shelfNodes)
        collectRenderers(named: "musicShelfRenderer", in: json, into: &shelfNodes)

        var shelves: [BrowseShelf] = []
        var seenTitles = Set<String>()

        for (index, shelf) in shelfNodes.enumerated() {
            let title = extractShelfTitle(from: shelf) ?? "Recommended"
            let rawItems = (shelf["contents"] as? [[String: Any]]) ?? []
            var parsedItems: [BrowseItem] = []

            for entry in rawItems {
                if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                   let item = parseTwoRowItem(twoRow) {
                    parsedItems.append(item)
                } else if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                          let item = parseResponsiveBrowseItem(row) {
                    parsedItems.append(item)
                }
            }

            if !parsedItems.isEmpty, seenTitles.insert(title).inserted {
                shelves.append(BrowseShelf(id: "shelf_\(title)", title: title, items: parsedItems))
            }
        }
        return shelves
    }

    static func parseFeedChips(from json: [String: Any]) -> [BrowseMoodChip] {
        var chipRenderers: [[String: Any]] = []
        collectRenderers(named: "chipCloudChipRenderer", in: json, into: &chipRenderers)

        var seenTitles = Set<String>()
        var chips: [BrowseMoodChip] = []

        for chip in chipRenderers {
            guard let rawTitle = runsText(chip["text"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTitle.isEmpty,
                  seenTitles.insert(rawTitle).inserted else {
                continue
            }

            let isSelected = (chip["isSelected"] as? Bool) ?? false
            let nav = chip["navigationEndpoint"] as? [String: Any]
            let browse = nav?["browseEndpoint"] as? [String: Any]
            let browseID = (browse?["browseId"] as? String) ?? "FEmusic_home"
            let params = browse?["params"] as? String
            let chipID = params.map { "\(browseID):\($0)" } ?? "chip_\(rawTitle)"

            chips.append(
                BrowseMoodChip(
                    id: chipID,
                    title: rawTitle,
                    browseID: browseID,
                    params: params,
                    isSelected: isSelected
                )
            )
        }
        return chips
    }

    static func parseCategoryTiles(from json: [String: Any]) -> [BrowseCategoryTile] {
        var buttonRenderers: [[String: Any]] = []
        collectRenderers(named: "musicNavigationButtonRenderer", in: json, into: &buttonRenderers)

        var seenIDs = Set<String>()
        var tiles: [BrowseCategoryTile] = []

        for button in buttonRenderers {
            guard let title = runsText(button["buttonText"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  let clickCommand = button["clickCommand"] as? [String: Any],
                  let browse = clickCommand["browseEndpoint"] as? [String: Any],
                  let browseID = browse["browseId"] as? String,
                  !browseID.isEmpty else {
                continue
            }

            let params = browse["params"] as? String
            let tileID = params.map { "\(browseID):\($0)" } ?? "\(browseID):\(title)"
            guard seenIDs.insert(tileID).inserted else { continue }

            let rawColor = (button["solid"] as? [String: Any])?["leftStripeColor"]
            let stripeARGB: UInt32? = if let value = rawColor as? UInt32 {
                value
            } else if let value = rawColor as? Int64, value >= 0 {
                UInt32(truncatingIfNeeded: value)
            } else if let value = rawColor as? Int, value >= 0 {
                UInt32(truncatingIfNeeded: value)
            } else {
                nil
            }

            tiles.append(
                BrowseCategoryTile(
                    id: tileID,
                    title: title,
                    browseID: browseID,
                    params: params,
                    accentColorARGB: stripeARGB
                )
            )
        }

        return tiles
    }

    static func parseCollectionItems(from json: [String: Any], browseID: String) -> BrowseFeedPage {
        var gridNodes: [[String: Any]] = []
        collectRenderers(named: "gridRenderer", in: json, into: &gridNodes)
        collectRenderers(named: "gridContinuation", in: json, into: &gridNodes)

        var seenIDs = Set<String>()
        var items: [BrowseItem] = []

        for grid in gridNodes {
            let rawItems = (grid["items"] as? [[String: Any]]) ?? []
            for entry in rawItems {
                if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                   let parsed = parseTwoRowItem(twoRow),
                   seenIDs.insert(parsed.id).inserted {
                    items.append(parsed)
                }
            }
        }

        if items.isEmpty {
            var shelfNodes: [[String: Any]] = []
            collectRenderers(named: "musicShelfRenderer", in: json, into: &shelfNodes)
            collectRenderers(named: "musicShelfContinuation", in: json, into: &shelfNodes)
            collectRenderers(named: "musicCarouselShelfRenderer", in: json, into: &shelfNodes)

            for shelf in shelfNodes {
                let rawItems = (shelf["contents"] as? [[String: Any]]) ?? []
                for entry in rawItems {
                    if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                       let parsed = parseTwoRowItem(twoRow),
                       seenIDs.insert(parsed.id).inserted {
                        items.append(parsed)
                    } else if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                              let parsed = parseResponsiveBrowseItem(row),
                              seenIDs.insert(parsed.id).inserted {
                        items.append(parsed)
                    }
                }
            }
        }

        if items.isEmpty {
            var twoRows: [[String: Any]] = []
            collectRenderers(named: "musicTwoRowItemRenderer", in: json, into: &twoRows)
            for twoRow in twoRows {
                if let parsed = parseTwoRowItem(twoRow),
                   seenIDs.insert(parsed.id).inserted {
                    items.append(parsed)
                }
            }
        }

        let headerTitleDict = (gridNodes.first?["header"] as? [String: Any])
            .flatMap { ($0["gridHeaderRenderer"] as? [String: Any])?["title"] as? [String: Any] }
            ?? (gridNodes.first?["title"] as? [String: Any])
        let shelfTitle = runsText(headerTitleDict) ?? "Collection"
        let shelves = items.isEmpty ? [] : [BrowseShelf(id: browseID, title: shelfTitle, items: items)]
        return BrowseFeedPage(shelves: shelves, continuation: extractFeedContinuationToken(from: json))
    }

    static func parseHistorySections(from json: [String: Any]) -> [HistorySection] {
        var shelves: [[String: Any]] = []
        collectRenderers(named: "musicShelfRenderer", in: json, into: &shelves)

        var sections: [HistorySection] = []
        for (index, shelf) in shelves.enumerated() {
            let title = runsText(shelf["title"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title?.isEmpty == false ? title! : "Recent")
            let rawItems = (shelf["contents"] as? [[String: Any]]) ?? []
            var seenIDs = Set<String>()
            var tracks: [Track] = []
            for entry in rawItems {
                if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                   let track = parseSongRenderer(row, audioTracksOnly: false),
                   seenIDs.insert(track.id).inserted {
                    tracks.append(track)
                }
            }
            if !tracks.isEmpty {
                sections.append(
                    HistorySection(
                        id: "history_\(index)_\(resolvedTitle)",
                        title: resolvedTitle,
                        tracks: tracks
                    )
                )
            }
        }
        return sections
    }

    static func extractFeedContinuationToken(from json: [String: Any]) -> String? {
        extractNextContinuation(in: json)
    }

    private static func extractNextContinuation(in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let next = dict["nextContinuationData"] as? [String: Any],
               let token = next["continuation"] as? String,
               !token.isEmpty {
                return token
            }
            if let endpoint = dict["continuationEndpoint"] as? [String: Any],
               let command = endpoint["continuationCommand"] as? [String: Any],
               let token = command["token"] as? String,
               !token.isEmpty {
                return token
            }
            for child in dict.values {
                if let match = extractNextContinuation(in: child) {
                    return match
                }
            }
        } else if let array = node as? [Any] {
            for element in array {
                if let match = extractNextContinuation(in: element) {
                    return match
                }
            }
        }
        return nil
    }

    static func extractAlbumAudioPlaylistID(from json: [String: Any]) -> String? {
        var responsiveHeaders: [[String: Any]] = []
        collectRenderers(named: "musicResponsiveHeaderRenderer", in: json, into: &responsiveHeaders)
        var detailHeaders: [[String: Any]] = []
        collectRenderers(named: "musicDetailHeaderRenderer", in: json, into: &detailHeaders)

        guard let header = responsiveHeaders.first ?? detailHeaders.first else {
            return nil
        }
        return firstString(forKey: "playlistId", startingWith: "OLAK5uy_", in: header)
    }

    private static func firstString(forKey targetKey: String, startingWith prefix: String, in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let value = dict[targetKey] as? String, value.hasPrefix(prefix) {
                return value
            }
            for child in dict.values {
                if let match = firstString(forKey: targetKey, startingWith: prefix, in: child) {
                    return match
                }
            }
        } else if let array = node as? [Any] {
            for element in array {
                if let match = firstString(forKey: targetKey, startingWith: prefix, in: element) {
                    return match
                }
            }
        }
        return nil
    }

    static func parseAlbumDetail(
        from json: [String: Any],
        trackListJSON: [String: Any]? = nil,
        browseID: String
    ) -> AlbumDetail? {
        var headerTitle = "Album"
        var headerArtist = "Unknown Artist"
        var headerArtistID: String?
        var headerYear: String?
        var headerDescription: String?
        var headerArtworkURL: URL?

        var responsiveHeaders: [[String: Any]] = []
        collectRenderers(named: "musicResponsiveHeaderRenderer", in: json, into: &responsiveHeaders)
        var detailHeaders: [[String: Any]] = []
        collectRenderers(named: "musicDetailHeaderRenderer", in: json, into: &detailHeaders)

        if let header = responsiveHeaders.first ?? detailHeaders.first {
            if let titleDict = header["title"] as? [String: Any],
               let runs = titleDict["runs"] as? [[String: Any]] {
                headerTitle = runs.compactMap { $0["text"] as? String }.joined()
            }
            if let strapline = header["straplineTextOne"] as? [String: Any],
               let runs = strapline["runs"] as? [[String: Any]] {
                let text = runs.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { headerArtist = text }
                headerArtistID = extractArtistBrowseID(fromRuns: runs)
            }
            if let subtitle = header["subtitle"] as? [String: Any],
               let runs = subtitle["runs"] as? [[String: Any]] {
                let parts = cleanSubtitleParts(runs.compactMap { $0["text"] as? String })
                if headerArtist == "Unknown Artist", let candidate = parts.first(where: { $0 != "Album" && $0 != "EP" && $0 != "Single" }) {
                    headerArtist = candidate
                }
                if headerArtistID == nil {
                    headerArtistID = extractArtistBrowseID(fromRuns: runs)
                }
                headerYear = parts.last(where: { $0.count == 4 && Int($0) != nil })
            }
            if let descShelf = (header["description"] as? [String: Any])?["musicDescriptionShelfRenderer"] as? [String: Any],
               let descText = runsText(descShelf["description"] as? [String: Any])?.trimmingCharacters(in: .whitespacesAndNewlines),
               !descText.isEmpty {
                headerDescription = descText
            }
            if let rawThumb = extractThumbnailURL(from: header),
               let upgraded = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.headerPx) {
                headerArtworkURL = URL(string: upgraded)
            }
        }

        if headerDescription == nil {
            var descriptionShelves: [[String: Any]] = []
            collectRenderers(named: "musicDescriptionShelfRenderer", in: json, into: &descriptionShelves)
            if let firstDesc = descriptionShelves.first,
               let text = runsText(firstDesc["description"] as? [String: Any])?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                headerDescription = text
            }
        }

        let fallbackAlbumID = browseID.hasPrefix("MPREb_") ? browseID : nil

        func extractTracks(from sourceJSON: [String: Any]) -> [Track] {
            var rowRenderers: [[String: Any]] = []
            collectRenderers(named: "musicResponsiveListItemRenderer", in: sourceJSON, into: &rowRenderers)

            var seenIDs = Set<String>()
            var parsedTracks: [Track] = []
            for row in rowRenderers {
                guard var track = parseSongRenderer(row, audioTracksOnly: false, fallbackArtworkURL: headerArtworkURL),
                      seenIDs.insert(track.id).inserted else {
                    continue
                }
                if track.artist == "Unknown Artist"
                    || track.artworkURL == nil
                    || track.album == nil
                    || (track.artistID == nil && headerArtistID != nil)
                    || (track.albumID == nil && fallbackAlbumID != nil) {
                    track = Track(
                        id: track.id,
                        title: track.title,
                        artist: track.artist == "Unknown Artist" ? headerArtist : track.artist,
                        album: track.album ?? headerTitle,
                        duration: track.duration,
                        artworkURL: track.artworkURL ?? headerArtworkURL,
                        artistID: track.artistID ?? headerArtistID,
                        albumID: track.albumID ?? fallbackAlbumID,
                        radioPlaylistID: track.radioPlaylistID,
                        isAudioTrack: track.isAudioTrack,
                        contentKind: track.contentKind
                    )
                }
                parsedTracks.append(track)
            }
            return parsedTracks
        }

        var tracks: [Track] = []
        if let trackListJSON {
            tracks = extractTracks(from: trackListJSON)
        }
        if tracks.isEmpty {
            tracks = extractTracks(from: json)
        }

        guard !tracks.isEmpty || !responsiveHeaders.isEmpty || !detailHeaders.isEmpty else {
            return nil
        }

        var carouselShelves: [[String: Any]] = []
        collectRenderers(named: "musicCarouselShelfRenderer", in: json, into: &carouselShelves)

        var otherVersions: [AlbumSummary] = []
        var seenVersions = Set<String>([browseID])
        var relatedShelves: [BrowseShelf] = []
        var seenRelatedTitles = Set<String>()

        for shelf in carouselShelves {
            let shelfTitle = extractShelfTitle(from: shelf) ?? "More Like This"
            let rawItems = (shelf["contents"] as? [[String: Any]]) ?? []
            var parsedItems: [BrowseItem] = []

            for entry in rawItems {
                if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                   let parsed = parseTwoRowItem(twoRow) {
                    parsedItems.append(parsed)
                } else if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                          let parsed = parseResponsiveBrowseItem(row) {
                    parsedItems.append(parsed)
                }
            }

            if shelfTitle.lowercased().contains("version") {
                for item in parsedItems {
                    if case let .album(album) = item,
                       seenVersions.insert(album.id).inserted {
                        otherVersions.append(
                            AlbumSummary(
                                id: album.id,
                                title: album.title,
                                artist: album.artist == "Unknown Artist" ? headerArtist : album.artist,
                                year: album.year,
                                artworkURL: album.artworkURL
                            )
                        )
                    }
                }
            } else if !parsedItems.isEmpty, seenRelatedTitles.insert(shelfTitle).inserted {
                relatedShelves.append(
                    BrowseShelf(id: "album_shelf_\(shelfTitle)", title: shelfTitle, items: parsedItems)
                )
            }
        }

        return AlbumDetail(
            id: browseID,
            title: headerTitle,
            artist: headerArtist,
            artistID: headerArtistID,
            year: headerYear,
            description: headerDescription,
            artworkURL: headerArtworkURL,
            tracks: tracks,
            otherVersions: otherVersions,
            relatedShelves: relatedShelves
        )
    }

    static func parseArtistDetail(from json: [String: Any], browseID: String) -> ArtistDetail? {
        var name = "Artist"
        var description: String?
        var artworkURL: URL?
        var subscriptionChannelID: String?
        var isSubscribed: Bool?

        var immersive: [[String: Any]] = []
        collectRenderers(named: "musicImmersiveHeaderRenderer", in: json, into: &immersive)
        var visual: [[String: Any]] = []
        collectRenderers(named: "musicVisualHeaderRenderer", in: json, into: &visual)

        if let header = immersive.first ?? visual.first {
            if let titleDict = header["title"] as? [String: Any],
               let runs = titleDict["runs"] as? [[String: Any]] {
                name = runs.compactMap { $0["text"] as? String }.joined()
            }
            if let descDict = header["description"] as? [String: Any],
               let runs = descDict["runs"] as? [[String: Any]] {
                description = runs.compactMap { $0["text"] as? String }.joined()
            }
            if let rawThumb = extractThumbnailURL(from: header),
               let upgraded = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.headerPx) {
                artworkURL = URL(string: upgraded)
            }
            let subRenderer = extractSubscribeButtonRenderer(from: header)
            if let subRenderer {
                isSubscribed = subRenderer["subscribed"] as? Bool
                subscriptionChannelID = extractSubscribeChannelID(from: subRenderer)
            }
        }

        var rowRenderers: [[String: Any]] = []
        collectRenderers(named: "musicResponsiveListItemRenderer", in: json, into: &rowRenderers)
        var topSongs: [Track] = []
        var seenSongs = Set<String>()
        for row in rowRenderers {
            if let track = parseSongRenderer(row, audioTracksOnly: false),
               seenSongs.insert(track.id).inserted {
                topSongs.append(track)
            }
        }

        var carouselShelves: [[String: Any]] = []
        collectRenderers(named: "musicCarouselShelfRenderer", in: json, into: &carouselShelves)

        var albums: [AlbumSummary] = []
        var albumsLink: BrowseDestinationLink?
        var singles: [AlbumSummary] = []
        var singlesLink: BrowseDestinationLink?
        var featuredPlaylists: [PlaylistSummary] = []
        var relatedArtists: [ArtistSummary] = []

        var seenAlbums = Set<String>()
        var seenSingles = Set<String>()
        var seenPlaylists = Set<String>()
        var seenArtists = Set<String>([browseID])

        func normalizedAlbum(_ album: AlbumSummary) -> AlbumSummary {
            AlbumSummary(
                id: album.id,
                title: album.title,
                artist: album.artist == "Unknown Artist" ? name : album.artist,
                year: album.year,
                artworkURL: album.artworkURL
            )
        }

        for shelf in carouselShelves {
            let shelfTitle = (extractShelfTitle(from: shelf) ?? "").lowercased()
            let shelfLink = extractShelfBrowseLink(from: shelf)
            let rawItems = (shelf["contents"] as? [[String: Any]]) ?? []

            for entry in rawItems {
                guard let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
                      let parsed = parseTwoRowItem(twoRow) else {
                    continue
                }

                if shelfTitle.contains("single") || shelfTitle.contains("ep") {
                    if case let .album(album) = parsed, seenSingles.insert(album.id).inserted {
                        singles.append(normalizedAlbum(album))
                    }
                    if singlesLink == nil { singlesLink = shelfLink }
                } else if shelfTitle.contains("album") {
                    if case let .album(album) = parsed, seenAlbums.insert(album.id).inserted {
                        albums.append(normalizedAlbum(album))
                    }
                    if albumsLink == nil { albumsLink = shelfLink }
                } else if shelfTitle.contains("featured") || shelfTitle.contains("playlist") {
                    if case let .playlist(playlist) = parsed, seenPlaylists.insert(playlist.id).inserted {
                        featuredPlaylists.append(playlist)
                    }
                } else if shelfTitle.contains("like") || shelfTitle.contains("similar") || shelfTitle.contains("artist") {
                    if case let .artist(artist) = parsed, seenArtists.insert(artist.id).inserted {
                        relatedArtists.append(artist)
                    }
                } else {
                    switch parsed {
                    case let .album(album):
                        if seenAlbums.insert(album.id).inserted {
                            albums.append(normalizedAlbum(album))
                        }
                    case let .playlist(playlist):
                        if seenPlaylists.insert(playlist.id).inserted {
                            featuredPlaylists.append(playlist)
                        }
                    case let .artist(artist):
                        if seenArtists.insert(artist.id).inserted {
                            relatedArtists.append(artist)
                        }
                    case .song:
                        break
                    }
                }
            }
        }

        if carouselShelves.isEmpty {
            var twoRowRenderers: [[String: Any]] = []
            collectRenderers(named: "musicTwoRowItemRenderer", in: json, into: &twoRowRenderers)
            for card in twoRowRenderers {
                if case let .album(album)? = parseTwoRowItem(card),
                   seenAlbums.insert(album.id).inserted {
                    albums.append(normalizedAlbum(album))
                }
            }
        }

        return ArtistDetail(
            id: browseID,
            name: name,
            description: description,
            artworkURL: artworkURL,
            subscriptionChannelID: subscriptionChannelID,
            isSubscribed: isSubscribed,
            topSongs: topSongs,
            albums: albums,
            albumsLink: albumsLink,
            singles: singles,
            singlesLink: singlesLink,
            featuredPlaylists: featuredPlaylists,
            relatedArtists: relatedArtists
        )
    }

    private static func extractSubscribeButtonRenderer(from header: [String: Any]) -> [String: Any]? {
        if let subButton = header["subscriptionButton"] as? [String: Any],
           let renderer = subButton["subscribeButtonRenderer"] as? [String: Any] {
            return renderer
        }
        var renderers: [[String: Any]] = []
        collectRenderers(named: "subscribeButtonRenderer", in: header, into: &renderers)
        return renderers.first
    }

    private static func extractSubscribeChannelID(from subRenderer: [String: Any]) -> String? {
        if let channelID = subRenderer["channelId"] as? String, !channelID.isEmpty {
            return channelID
        }
        for key in ["onSubscribeEndpoints", "onUnsubscribeEndpoints"] {
            guard let endpoints = subRenderer[key] as? [[String: Any]] else { continue }
            for entry in endpoints {
                if let sub = entry["subscribeEndpoint"] as? [String: Any],
                   let ids = sub["channelIds"] as? [String],
                   let first = ids.first, !first.isEmpty {
                    return first
                }
                if let unsub = entry["unsubscribeEndpoint"] as? [String: Any],
                   let ids = unsub["channelIds"] as? [String],
                   let first = ids.first, !first.isEmpty {
                    return first
                }
            }
        }
        return nil
    }

    static func parseUpNextTracks(from json: [String: Any], excluding videoID: String) -> [Track] {
        var seen = Set<String>([videoID])
        var tracks: [Track] = []

        func appendTrack(from item: [String: Any]) {
            guard let id = item["videoId"] as? String, !id.isEmpty, seen.insert(id).inserted else {
                return
            }
            let nav = item["navigationEndpoint"] as? [String: Any]
            let musicVideoType = nav.flatMap(extractMusicVideoType(fromNavigationEndpoint:))
            if musicVideoType == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" {
                return
            }

            let title = runsText(item["title"] as? [String: Any]) ?? "Unknown Title"
            let shortArtist = runsText(item["shortBylineText"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let longRuns = (item["longBylineText"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
            let longParts = cleanSubtitleParts(longRuns.compactMap { $0["text"] as? String })
            let artist = (shortArtist?.isEmpty == false ? shortArtist : nil) ?? longParts.first ?? "Unknown Artist"
            let browseIDs = extractBrowseIDs(from: longRuns)
            let album = extractAlbumName(from: longRuns)
            let duration = runsText(item["lengthText"] as? [String: Any]).flatMap(parseDuration)

            let rawThumb = ((item["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]])?
                .last?["url"] as? String
            let upgradedThumb = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.cardPx)
                ?? ArtworkURLs.fallback(for: id)

            tracks.append(
                Track(
                    id: id,
                    title: title,
                    artist: artist,
                    album: album,
                    duration: duration,
                    artworkURL: URL(string: upgradedThumb),
                    artistID: browseIDs.artistID,
                    albumID: browseIDs.albumID,
                    isAudioTrack: classifyAudioTrack(musicVideoType: musicVideoType),
                    contentKind: classifyContentKind(musicVideoType: musicVideoType)
                )
            )
        }

        var panels: [[String: Any]] = []
        collectRenderers(named: "playlistPanelRenderer", in: json, into: &panels)

        if !panels.isEmpty {
            for panel in panels {
                let contents = (panel["contents"] as? [[String: Any]]) ?? []
                for entry in contents {
                    if let wrapper = entry["playlistPanelVideoWrapperRenderer"] as? [String: Any] {
                        let primary = (wrapper["primaryRenderer"] as? [String: Any])?["playlistPanelVideoRenderer"] as? [String: Any]
                        let counterparts = ((wrapper["counterpart"] as? [[String: Any]]) ?? []).compactMap {
                            ($0["counterpartRenderer"] as? [String: Any])?["playlistPanelVideoRenderer"] as? [String: Any]
                        }
                        let candidates = ([primary].compactMap { $0 }) + counterparts
                        let candidateIDs = candidates.compactMap { $0["videoId"] as? String }

                        if candidateIDs.contains(where: { seen.contains($0) }) {
                            seen.formUnion(candidateIDs)
                            continue
                        }

                        let chosen = candidates.first { candidate in
                            let nav = candidate["navigationEndpoint"] as? [String: Any]
                            return nav.flatMap(extractMusicVideoType(fromNavigationEndpoint:)) == "MUSIC_VIDEO_TYPE_ATV"
                        } ?? primary ?? candidates.first

                        if let chosen {
                            appendTrack(from: chosen)
                        }
                        seen.formUnion(candidateIDs)
                    } else if let item = entry["playlistPanelVideoRenderer"] as? [String: Any] {
                        appendTrack(from: item)
                    }
                }
            }
        } else {
            var panelItems: [[String: Any]] = []
            collectRenderers(named: "playlistPanelVideoRenderer", in: json, into: &panelItems)
            for item in panelItems {
                appendTrack(from: item)
            }
        }

        return tracks
    }

    static func extractLyricsBrowseID(from nextJSON: [String: Any]) -> String? {
        var tabs: [[String: Any]] = []
        collectRenderers(named: "tabRenderer", in: nextJSON, into: &tabs)
        for tab in tabs {
            if let endpoint = tab["endpoint"] as? [String: Any],
               let browse = endpoint["browseEndpoint"] as? [String: Any],
               let browseID = browse["browseId"] as? String,
               browseID.hasPrefix("MPLYt") {
                return browseID
            }
        }
        return nil
    }

    static func parseInnerTubeLyricsText(from browseJSON: [String: Any]) -> String? {
        var shelves: [[String: Any]] = []
        collectRenderers(named: "musicDescriptionShelfRenderer", in: browseJSON, into: &shelves)
        for shelf in shelves {
            if let text = runsText(shelf["description"] as? [String: Any])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return text
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func collectRenderers(
        named key: String,
        in node: Any,
        into output: inout [[String: Any]]
    ) {
        if let dict = node as? [String: Any] {
            if let matched = dict[key] as? [String: Any] {
                output.append(matched)
            }
            for value in dict.values {
                collectRenderers(named: key, in: value, into: &output)
            }
        } else if let array = node as? [Any] {
            for element in array {
                collectRenderers(named: key, in: element, into: &output)
            }
        }
    }

    private static func extractShelfTitle(from shelf: [String: Any]) -> String? {
        if let header = shelf["header"] as? [String: Any],
           let basicHeader = header["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any],
           let title = runsText(basicHeader["title"] as? [String: Any]) {
            return title
        }
        return runsText(shelf["title"] as? [String: Any])
    }

    private static func extractShelfBrowseLink(from shelf: [String: Any]) -> BrowseDestinationLink? {
        guard let header = shelf["header"] as? [String: Any],
              let basicHeader = header["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any] else {
            return nil
        }

        if let moreButton = basicHeader["moreContentButton"] as? [String: Any],
           let buttonRenderer = moreButton["buttonRenderer"] as? [String: Any],
           let nav = buttonRenderer["navigationEndpoint"] as? [String: Any],
           let browse = nav["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String {
            return BrowseDestinationLink(browseID: browseID, params: browse["params"] as? String)
        }

        if let title = basicHeader["title"] as? [String: Any],
           let runs = title["runs"] as? [[String: Any]] {
            for run in runs {
                if let nav = run["navigationEndpoint"] as? [String: Any],
                   let browse = nav["browseEndpoint"] as? [String: Any],
                   let browseID = browse["browseId"] as? String {
                    return BrowseDestinationLink(browseID: browseID, params: browse["params"] as? String)
                }
            }
        }

        return nil
    }

    private static func extractArtistBrowseID(fromRuns runs: [[String: Any]]) -> String? {
        for run in runs {
            if let nav = run["navigationEndpoint"] as? [String: Any],
               let browse = nav["browseEndpoint"] as? [String: Any],
               let browseID = browse["browseId"] as? String {
                let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
                if pageType == "MUSIC_PAGE_TYPE_ARTIST" || browseID.hasPrefix("UC") || browseID.hasPrefix("MPLA") {
                    return browseID
                }
            }
        }
        return nil
    }

    private static func parseTwoRowItem(_ renderer: [String: Any]) -> BrowseItem? {
        let title = runsText(renderer["title"] as? [String: Any]) ?? "Untitled"
        let subtitleParts = cleanSubtitleParts(runsArray(renderer["subtitle"] as? [String: Any]))
        let rawThumb = ((renderer["thumbnailRenderer"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])
            .flatMap { ($0["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] }?
            .last?["url"] as? String
        let artworkURL = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.cardPx).flatMap(URL.init(string:))

        guard let nav = renderer["navigationEndpoint"] as? [String: Any] else { return nil }

        if let browse = nav["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String {
            let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String

            switch pageType {
            case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL":
                return .artist(ArtistSummary(id: browseID, name: title, subtitle: subtitleParts.first, artworkURL: artworkURL))
            case "MUSIC_PAGE_TYPE_PLAYLIST":
                return .playlist(PlaylistSummary(id: browseID, title: title, author: subtitleParts.last, artworkURL: artworkURL))
            default:
                let artist = subtitleParts.first(where: { $0 != "Album" && $0 != "EP" && $0 != "Single" })
                    ?? subtitleParts.first
                    ?? "Unknown Artist"
                let year = subtitleParts.last(where: { $0.count == 4 && Int($0) != nil })
                return .album(AlbumSummary(id: browseID, title: title, artist: artist, year: year, artworkURL: artworkURL))
            }
        }

        if let watch = nav["watchEndpoint"] as? [String: Any],
           let videoID = watch["videoId"] as? String {
            let musicVideoType = extractMusicVideoType(fromNavigationEndpoint: nav)
            if musicVideoType == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" {
                return nil
            }
            let subtitleRuns = (renderer["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
            let browseIDs = extractBrowseIDs(from: subtitleRuns)
            let radioPlaylistID = extractRadioPlaylistID(from: watch)
            let isAudioTrack = classifyAudioTrack(musicVideoType: musicVideoType)
            let meaningfulParts = subtitleParts.filter { !isNonAlbumMetadata($0) }
            let track = Track(
                id: videoID,
                title: title,
                artist: meaningfulParts.first ?? subtitleParts.first ?? "Unknown Artist",
                album: extractAlbumName(from: subtitleRuns) ?? meaningfulParts.dropFirst().first,
                duration: nil,
                artworkURL: artworkURL ?? URL(string: ArtworkURLs.fallback(for: videoID)),
                artistID: browseIDs.artistID,
                albumID: browseIDs.albumID,
                radioPlaylistID: radioPlaylistID,
                isAudioTrack: isAudioTrack,
                contentKind: classifyContentKind(musicVideoType: musicVideoType)
            )
            return .song(track)
        }
        return nil
    }

    private static func parseResponsiveBrowseItem(_ renderer: [String: Any]) -> BrowseItem? {
        if let track = parseSongRenderer(renderer, audioTracksOnly: false) {
            return .song(track)
        }
        if let browseID = extractBrowseID(from: renderer) {
            let columns = (renderer["flexColumns"] as? [[String: Any]]) ?? []
            let title = extractColumnText(at: 0, in: columns) ?? "Untitled"
            let parts = cleanSubtitleParts(extractColumnRuns(at: 1, in: columns))
            let rawThumb = extractThumbnailURL(from: renderer)
            let artworkURL = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.cardPx).flatMap(URL.init(string:))
            return .album(AlbumSummary(id: browseID, title: title, artist: parts.first ?? "Unknown Artist", artworkURL: artworkURL))
        }
        return nil
    }

    private static func parseSongRenderer(
        _ renderer: [String: Any],
        audioTracksOnly: Bool,
        fallbackArtworkURL: URL? = nil
    ) -> Track? {
        guard let videoID = extractVideoID(from: renderer), !videoID.isEmpty else {
            return nil
        }

        let musicVideoType = extractMusicVideoType(from: renderer)
        if musicVideoType == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE" {
            return nil
        }
        if audioTracksOnly, musicVideoType != "MUSIC_VIDEO_TYPE_ATV" {
            return nil
        }

        let columns = (renderer["flexColumns"] as? [[String: Any]]) ?? []
        let title = extractColumnText(at: 0, in: columns) ?? "Unknown Title"
        var browseIDs: (artistID: String?, albumID: String?) = (nil, nil)
        var explicitAlbum: String?
        var runSources: [[[String: Any]]] = []
        if columns.count > 1 {
            for index in 1..<columns.count {
                let colRuns = extractColumnRunDictionaries(at: index, in: columns)
                if !colRuns.isEmpty {
                    runSources.append(colRuns)
                }
                if browseIDs.artistID == nil || browseIDs.albumID == nil {
                    let colBrowseIDs = extractBrowseIDs(from: colRuns)
                    browseIDs = (
                        artistID: browseIDs.artistID ?? colBrowseIDs.artistID,
                        albumID: browseIDs.albumID ?? colBrowseIDs.albumID
                    )
                }
                if explicitAlbum == nil {
                    explicitAlbum = extractAlbumName(from: colRuns)
                }
            }
        }
        let fallbackRunKeys = ["subtitle", "shortBylineText", "longBylineText"]
        for key in fallbackRunKeys {
            if let dict = renderer[key] as? [String: Any],
               let runs = dict["runs"] as? [[String: Any]],
               !runs.isEmpty {
                runSources.append(runs)
                if browseIDs.artistID == nil || browseIDs.albumID == nil {
                    let extraIDs = extractBrowseIDs(from: runs)
                    browseIDs = (
                        artistID: browseIDs.artistID ?? extraIDs.artistID,
                        albumID: browseIDs.albumID ?? extraIDs.albumID
                    )
                }
            }
        }

        let meta = extractTrackSubtitleMetadata(from: runSources)
        let album = meta.album
        let duration = meta.duration
        let artist = meta.artist ?? "Unknown Artist"
        let artworkURL: URL?
        if let rawThumb = extractThumbnailURL(from: renderer),
           let upgraded = ArtworkURLs.artwork(rawThumb, at: ArtworkURLs.cardPx),
           let parsedURL = URL(string: upgraded) {
            artworkURL = parsedURL
        } else if let fallbackArtworkURL {
            artworkURL = fallbackArtworkURL
        } else {
            artworkURL = URL(string: ArtworkURLs.fallback(for: videoID))
        }

        return Track(
            id: videoID,
            title: title,
            artist: artist,
            album: explicitAlbum ?? album,
            duration: duration,
            artworkURL: artworkURL,
            artistID: browseIDs.artistID,
            albumID: browseIDs.albumID,
            radioPlaylistID: extractWatchRadioPlaylistID(from: renderer),
            isAudioTrack: classifyAudioTrack(musicVideoType: musicVideoType),
            contentKind: classifyContentKind(musicVideoType: musicVideoType)
        )
    }

    private static func isNonAlbumMetadata(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
        if normalized.isEmpty {
            return true
        }
        let labels: Set<String> = [
            "song", "video", "album", "single", "ep", "playlist", "podcast", "episode"
        ]
        if labels.contains(normalized) {
            return true
        }
        let countSuffixes = [
            " plays", " play", " views", " view", " listens", " listen",
            " subscribers", " subscriber", " monthly audience"
        ]
        if countSuffixes.contains(where: { normalized.hasSuffix($0) }) {
            return true
        }
        if normalized.range(
            of: #"^\d[\d.,]*\s*[kmb]?\s*(plays?|views?|listens?|subscribers?)$"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        if normalized.count == 4, Int(normalized) != nil {
            return true
        }
        if parseDuration(normalized) != nil {
            return true
        }
        return false
    }

    private static func extractAlbumName(from runs: [[String: Any]]) -> String? {
        for run in runs {
            guard let nav = run["navigationEndpoint"] as? [String: Any],
                  let browse = nav["browseEndpoint"] as? [String: Any],
                  let browseID = browse["browseId"] as? String else {
                continue
            }
            let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
            if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
                if let text = (run["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    private static func classifyAudioTrack(musicVideoType: String?) -> Bool? {
        switch musicVideoType {
        case "MUSIC_VIDEO_TYPE_ATV":
            return true
        case "MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC", "MUSIC_VIDEO_TYPE_UGC":
            return false
        default:
            return nil
        }
    }

    static func classifyContentKind(musicVideoType: String?) -> TrackContentKind? {
        switch musicVideoType {
        case "MUSIC_VIDEO_TYPE_ATV":
            return .audioTrack
        case "MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC":
            return .musicVideo
        case "MUSIC_VIDEO_TYPE_UGC":
            return .ugc
        default:
            return nil
        }
    }

    private static func extractRadioPlaylistID(from watchEndpoint: [String: Any]?) -> String? {
        guard let playlistID = watchEndpoint?["playlistId"] as? String,
              playlistID.hasPrefix("RD") else {
            return nil
        }
        return playlistID
    }

    private static func extractWatchRadioPlaylistID(from renderer: [String: Any]) -> String? {
        if let overlay = renderer["overlay"] as? [String: Any],
           let thumbOverlay = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumbOverlay["content"] as? [String: Any],
           let playButton = content["musicPlayButtonRenderer"] as? [String: Any],
           let nav = playButton["playNavigationEndpoint"] as? [String: Any],
           let playlistID = extractRadioPlaylistID(from: nav["watchEndpoint"] as? [String: Any]) {
            return playlistID
        }

        if let columns = renderer["flexColumns"] as? [[String: Any]],
           let first = columns.first,
           let col = first["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
           let text = col["text"] as? [String: Any],
           let runs = text["runs"] as? [[String: Any]] {
            for run in runs {
                if let nav = run["navigationEndpoint"] as? [String: Any],
                   let playlistID = extractRadioPlaylistID(from: nav["watchEndpoint"] as? [String: Any]) {
                    return playlistID
                }
            }
        }

        if let nav = renderer["navigationEndpoint"] as? [String: Any],
           let playlistID = extractRadioPlaylistID(from: nav["watchEndpoint"] as? [String: Any]) {
            return playlistID
        }

        return nil
    }

    private static func cleanSubtitleParts(_ runs: [String]) -> [String] {
        runs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "•" && $0 != "·" }
    }

    private static func runsArray(_ dict: [String: Any]?) -> [String] {
        guard let runs = dict?["runs"] as? [[String: Any]] else { return [] }
        return runs.compactMap { $0["text"] as? String }
    }

    private static func runsText(_ dict: [String: Any]?) -> String? {
        let joined = runsArray(dict).joined()
        return joined.isEmpty ? nil : joined
    }

    private static func extractVideoID(from renderer: [String: Any]) -> String? {
        if let playlistItemData = renderer["playlistItemData"] as? [String: Any],
           let videoID = playlistItemData["videoId"] as? String {
            return videoID
        }
        if let overlay = renderer["overlay"] as? [String: Any],
           let thumbOverlay = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumbOverlay["content"] as? [String: Any],
           let playButton = content["musicPlayButtonRenderer"] as? [String: Any],
           let nav = playButton["playNavigationEndpoint"] as? [String: Any],
           let watch = nav["watchEndpoint"] as? [String: Any],
           let videoID = watch["videoId"] as? String {
            return videoID
        }
        return nil
    }

    private static func extractBrowseID(from renderer: [String: Any]) -> String? {
        if let nav = renderer["navigationEndpoint"] as? [String: Any],
           let browse = nav["browseEndpoint"] as? [String: Any],
           let browseID = browse["browseId"] as? String {
            return browseID
        }
        return nil
    }

    private static func extractMusicVideoType(from renderer: [String: Any]) -> String? {
        if let overlay = renderer["overlay"] as? [String: Any],
           let thumbOverlay = overlay["musicItemThumbnailOverlayRenderer"] as? [String: Any],
           let content = thumbOverlay["content"] as? [String: Any],
           let playButton = content["musicPlayButtonRenderer"] as? [String: Any],
           let nav = playButton["playNavigationEndpoint"] as? [String: Any],
           let type = extractMusicVideoType(fromNavigationEndpoint: nav) {
            return type
        }

        if let columns = renderer["flexColumns"] as? [[String: Any]],
           let first = columns.first,
           let col = first["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
           let text = col["text"] as? [String: Any],
           let runs = text["runs"] as? [[String: Any]] {
            for run in runs {
                if let nav = run["navigationEndpoint"] as? [String: Any],
                   let type = extractMusicVideoType(fromNavigationEndpoint: nav) {
                    return type
                }
            }
        }

        return nil
    }

    private static func extractMusicVideoType(fromNavigationEndpoint nav: [String: Any]) -> String? {
        guard let watch = nav["watchEndpoint"] as? [String: Any],
              let configs = watch["watchEndpointMusicSupportedConfigs"] as? [String: Any],
              let musicConfig = configs["watchEndpointMusicConfig"] as? [String: Any],
              let type = musicConfig["musicVideoType"] as? String else {
            return nil
        }
        return type
    }

    private static func extractColumnText(at index: Int, in columns: [[String: Any]]) -> String? {
        let runs = extractColumnRuns(at: index, in: columns)
        guard !runs.isEmpty else { return nil }
        return runs.joined()
    }

    private static func extractColumnRuns(at index: Int, in columns: [[String: Any]]) -> [String] {
        extractColumnRunDictionaries(at: index, in: columns).compactMap { $0["text"] as? String }
    }

    private static func extractColumnRunDictionaries(at index: Int, in columns: [[String: Any]]) -> [[String: Any]] {
        guard columns.indices.contains(index),
              let col = columns[index]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
              let text = col["text"] as? [String: Any],
              let runs = text["runs"] as? [[String: Any]] else {
            return []
        }
        return runs
    }

    private static func extractBrowseIDs(from runs: [[String: Any]]) -> (artistID: String?, albumID: String?) {
        var artistID: String?
        var albumID: String?

        for run in runs {
            guard let nav = run["navigationEndpoint"] as? [String: Any],
                  let browse = nav["browseEndpoint"] as? [String: Any],
                  let browseID = browse["browseId"] as? String else {
                continue
            }
            let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
            if artistID == nil,
               pageType == "MUSIC_PAGE_TYPE_ARTIST" || pageType == "MUSIC_PAGE_TYPE_USER_CHANNEL" || browseID.hasPrefix("UC") {
                artistID = browseID
            } else if albumID == nil,
                      pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
                albumID = browseID
            }
        }

        return (artistID, albumID)
    }

    private static func extractThumbnailURL(from renderer: [String: Any]) -> String? {
        let thumbDict = (renderer["thumbnail"] as? [String: Any])
            ?? (renderer["foregroundThumbnail"] as? [String: Any])
        if let musicThumb = thumbDict?["musicThumbnailRenderer"] as? [String: Any],
           let thumbContainer = musicThumb["thumbnail"] as? [String: Any],
           let thumbnails = thumbContainer["thumbnails"] as? [[String: Any]],
           let last = thumbnails.last,
           let url = last["url"] as? String {
            return url
        }
        if let cropped = thumbDict?["croppedSquareThumbnailRenderer"] as? [String: Any],
           let thumbContainer = cropped["thumbnail"] as? [String: Any],
           let thumbnails = thumbContainer["thumbnails"] as? [[String: Any]],
           let last = thumbnails.last,
           let url = last["url"] as? String {
            return url
        }
        return nil
    }

    private static func parseDuration(_ text: String) -> TimeInterval? {
        let components = text.split(separator: ":").compactMap { Int($0) }
        guard components.count == 2 || components.count == 3 else { return nil }
        if components.count == 2 {
            return TimeInterval(components[0] * 60 + components[1])
        }
        return TimeInterval(components[0] * 3600 + components[1] * 60 + components[2])
    }

    private enum RunEntityKind {
        case none
        case artist
        case album
    }

    private static func runEntityKind(for run: [String: Any]) -> RunEntityKind {
        guard let nav = run["navigationEndpoint"] as? [String: Any],
              let browse = nav["browseEndpoint"] as? [String: Any],
              let browseID = browse["browseId"] as? String else {
            return .none
        }
        let pageType = ((browse["browseEndpointContextSupportedConfigs"] as? [String: Any])?["browseEndpointContextMusicConfig"] as? [String: Any])?["pageType"] as? String
        if pageType == "MUSIC_PAGE_TYPE_ARTIST" || pageType == "MUSIC_PAGE_TYPE_USER_CHANNEL" || browseID.hasPrefix("UC") {
            return .artist
        }
        if pageType == "MUSIC_PAGE_TYPE_ALBUM" || browseID.hasPrefix("MPREb_") {
            return .album
        }
        return .none
    }

    private static func isTrackSubtitleNoise(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isNonAlbumMetadata(text) {
            return true
        }
        return ["song", "video", "album", "single", "ep", "playlist", "artist", "music video", "podcast", "episode"].contains(lower)
    }

    private static func formattedArtistConnector(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if trimmed == "," {
            return ", "
        }
        if ["&", "and", "feat.", "feat", "ft.", "ft", "featuring", "with", "x", "/"].contains(lower) {
            return " \(trimmed) "
        }
        return nil
    }

    private static func isFourDigitYear(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 4, let year = Int(trimmed) else { return false }
        return (1900...2099).contains(year)
    }

    /// Extracts artist credit, album name, and duration across ordered YouTube Music run arrays,
    /// preserving multi-artist connectors (`&`, `,`, `feat.`) and falling back across later columns/byline fields.
    private static func extractTrackSubtitleMetadata(
        from runSources: [[[String: Any]]]
    ) -> (artist: String?, album: String?, duration: TimeInterval?) {
        var resolvedArtist: String?
        var resolvedAlbum: String?
        var resolvedDuration: TimeInterval?
        var fallbackYearArtist: String?

        for runs in runSources where !runs.isEmpty {
            let hasBullet = runs.contains { run in
                guard let text = run["text"] as? String else { return false }
                return text.contains("•") || text.contains("·")
            }

            if hasBullet {
                struct BulletSegment {
                    var text: String = ""
                    var kind: RunEntityKind = .none
                }
                var segments: [BulletSegment] = []
                var current = BulletSegment()

                func flushSegment() {
                    let trimmed = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        segments.append(BulletSegment(text: trimmed, kind: current.kind))
                    }
                    current = BulletSegment()
                }

                for run in runs {
                    guard let text = run["text"] as? String, !text.isEmpty else { continue }
                    let kind = runEntityKind(for: run)
                    let parts = text
                        .replacingOccurrences(of: "·", with: "•")
                        .split(separator: "•", omittingEmptySubsequences: false)
                    for (idx, piece) in parts.enumerated() {
                        if idx > 0 {
                            flushSegment()
                        }
                        let chunk = String(piece)
                        if !chunk.isEmpty {
                            current.text += chunk
                            if current.kind == .none && kind != .none {
                                current.kind = kind
                            }
                        }
                    }
                }
                flushSegment()

                for segment in segments {
                    if let parsedDuration = parseDuration(segment.text) {
                        if resolvedDuration == nil { resolvedDuration = parsedDuration }
                        continue
                    }
                    guard !isTrackSubtitleNoise(segment.text) else { continue }

                    if segment.kind == .album {
                        if resolvedAlbum == nil { resolvedAlbum = segment.text }
                    } else if segment.kind == .artist {
                        if resolvedArtist == nil { resolvedArtist = segment.text }
                    } else if isFourDigitYear(segment.text) {
                        if fallbackYearArtist == nil { fallbackYearArtist = segment.text }
                    } else if resolvedArtist == nil {
                        resolvedArtist = segment.text
                    } else if resolvedAlbum == nil {
                        resolvedAlbum = segment.text
                    }
                }
            } else {
                var artistText: String?
                var pendingConnector: String?

                for run in runs {
                    guard let rawText = run["text"] as? String else { continue }
                    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }

                    if let parsedDuration = parseDuration(trimmed) {
                        if resolvedDuration == nil { resolvedDuration = parsedDuration }
                        pendingConnector = nil
                        continue
                    }
                    guard !isTrackSubtitleNoise(trimmed) else {
                        pendingConnector = nil
                        continue
                    }

                    let kind = runEntityKind(for: run)
                    if kind == .album {
                        pendingConnector = nil
                        if resolvedAlbum == nil { resolvedAlbum = trimmed }
                        continue
                    }

                    if let connector = formattedArtistConnector(trimmed), artistText != nil {
                        pendingConnector = connector
                        continue
                    }

                    if artistText == nil {
                        if isFourDigitYear(trimmed) && kind == .none {
                            if fallbackYearArtist == nil { fallbackYearArtist = trimmed }
                        } else {
                            artistText = trimmed
                        }
                    } else if let connector = pendingConnector {
                        artistText = (artistText ?? "") + connector + trimmed
                        pendingConnector = nil
                    } else if kind == .artist {
                        artistText = (artistText ?? "") + ", " + trimmed
                    } else if resolvedAlbum == nil && !isFourDigitYear(trimmed) {
                        resolvedAlbum = trimmed
                    }
                }

                if resolvedArtist == nil, let artistText {
                    resolvedArtist = artistText
                }
            }
        }

        return (resolvedArtist ?? fallbackYearArtist, resolvedAlbum, resolvedDuration)
    }
}

private extension InnerTubeClient {
    func searchMusicSongs(query: String, params: String, audioTracksOnly: Bool) async throws -> [Track] {
        let json = try await search(query: query, params: params)
        return SwiftyTubeAdapter.parseSongSearchResults(from: json, audioTracksOnly: audioTracksOnly)
    }

    func searchMusicTopResults(query: String) async throws -> TopSearchResults {
        let json = try await search(query: query)
        return SwiftyTubeAdapter.parseTopSearchResults(from: json)
    }

    func searchMusicItems(
        query: String,
        params: String,
        scope: SearchScope,
        audioTracksOnly: Bool
    ) async throws -> [BrowseItem] {
        let json = try await search(query: query, params: params)
        return SwiftyTubeAdapter.parseScopedSearchResults(
            from: json,
            scope: scope,
            audioTracksOnly: audioTracksOnly
        )
    }

    func fetchMusicFeedPage(
        browseID: String,
        params: String? = nil,
        continuation: String?
    ) async throws -> BrowseFeedPage {
        let json: [String: Any] = if let continuation {
            try await browse(continuation: continuation)
        } else {
            try await browse(browseId: browseID, params: params)
        }
        return BrowseFeedPage(
            shelves: SwiftyTubeAdapter.parseFeedShelves(from: json),
            continuation: SwiftyTubeAdapter.extractFeedContinuationToken(from: json),
            chips: SwiftyTubeAdapter.parseFeedChips(from: json),
            categoryTiles: SwiftyTubeAdapter.parseCategoryTiles(from: json)
        )
    }

    func fetchMusicCollectionPage(
        browseID: String,
        params: String?,
        continuation: String?
    ) async throws -> BrowseFeedPage {
        let json: [String: Any] = if let continuation {
            try await browse(continuation: continuation)
        } else {
            try await browse(browseId: browseID, params: params)
        }
        return SwiftyTubeAdapter.parseCollectionItems(from: json, browseID: browseID)
    }

    func fetchMusicHistory() async throws -> [HistorySection] {
        let json = try await browse(browseId: "FEmusic_history")
        return SwiftyTubeAdapter.parseHistorySections(from: json)
    }

    func fetchMusicAlbum(browseID: String) async throws -> AlbumDetail? {
        let json = try await browse(browseId: browseID)
        var trackListJSON: [String: Any]?
        if browseID.hasPrefix("MPREb_"),
           let audioPlaylistID = SwiftyTubeAdapter.extractAlbumAudioPlaylistID(from: json) {
            trackListJSON = try? await browse(browseId: "VL\(audioPlaylistID)")
        }
        return SwiftyTubeAdapter.parseAlbumDetail(from: json, trackListJSON: trackListJSON, browseID: browseID)
    }

    func fetchMusicArtist(browseID: String) async throws -> ArtistDetail? {
        let json = try await browse(browseId: browseID)
        return SwiftyTubeAdapter.parseArtistDetail(from: json, browseID: browseID)
    }

    func fetchMusicUpNext(videoID: String, playlistID: String? = nil) async throws -> [Track] {
        let targetPlaylistID = SwiftyTubeAdapter.resolvedRadioPlaylistID(videoID: videoID, playlistID: playlistID)
        let json = try await next(videoId: videoID, playlistId: targetPlaylistID)
        var tracks = SwiftyTubeAdapter.parseUpNextTracks(from: json, excluding: videoID)
        if tracks.isEmpty, targetPlaylistID != "RDAMVM\(videoID)" {
            let fallbackJSON = try await next(videoId: videoID, playlistId: "RDAMVM\(videoID)")
            tracks = SwiftyTubeAdapter.parseUpNextTracks(from: fallbackJSON, excluding: videoID)
        }
        return tracks
    }

    func fetchMusicLyrics(videoID: String) async throws -> String? {
        let nextJSON = try await next(videoId: videoID)
        guard let lyricsBrowseID = SwiftyTubeAdapter.extractLyricsBrowseID(from: nextJSON) else {
            return nil
        }
        let browseJSON = try await browse(browseId: lyricsBrowseID)
        return SwiftyTubeAdapter.parseInnerTubeLyricsText(from: browseJSON)
    }

    func fetchMusicLikedSongs() async throws -> [Track] {
        let response = try await browse(browseId: "FEmusic_liked_videos")
        return LibraryBrowseParser.parseSongs(from: response).map { parsed in
            Track(
                id: parsed.videoId,
                title: parsed.title,
                artist: parsed.artists.isEmpty ? "Unknown Artist" : parsed.artists.joined(separator: ", "),
                album: parsed.album,
                duration: parsed.duration > 0 ? TimeInterval(parsed.duration) : nil,
                artworkURL: parsed.thumbnailUrl.flatMap(URL.init(string:))
            )
        }
    }

    func fetchMusicSavedAlbums() async throws -> [AlbumSummary] {
        let response = try await browse(browseId: "FEmusic_liked_albums")
        return LibraryBrowseParser.parseAlbums(from: response).map { parsed in
            AlbumSummary(
                id: parsed.browseId,
                title: parsed.title,
                artist: parsed.artist ?? "Unknown Artist",
                year: nil,
                artworkURL: parsed.thumbnailUrl.flatMap(URL.init(string:))
            )
        }
    }

    func fetchMusicSavedPlaylists() async throws -> [PlaylistSummary] {
        let response = try await browse(browseId: "FEmusic_liked_playlists")
        return LibraryBrowseParser.parsePlaylists(from: response)
            .filter { $0.browseId != "LM" && $0.browseId != "SE" }
            .map { parsed in
                PlaylistSummary(
                    id: parsed.browseId,
                    title: parsed.title,
                    author: parsed.songCount.map { "\($0) songs" },
                    artworkURL: parsed.thumbnailUrl.flatMap(URL.init(string:))
                )
            }
    }

    func fetchMusicSavedArtists() async throws -> [ArtistSummary] {
        let response = try await browse(browseId: "FEmusic_library_corpus_artists")
        return LibraryBrowseParser.parseArtists(from: response).map { parsed in
            ArtistSummary(
                id: parsed.browseId,
                name: parsed.name,
                subtitle: nil,
                artworkURL: parsed.thumbnailUrl.flatMap(URL.init(string:))
            )
        }
    }

    func setMusicTrackRating(videoID: String, rating: TrackRating) async throws {
        switch rating {
        case .liked:
            _ = try await like(videoId: videoID)
        case .indifferent:
            _ = try await unlike(videoId: videoID)
        case .disliked:
            _ = try await dislike(videoId: videoID)
        }
    }

    func setMusicArtistSubscribed(channelID: String, subscribed: Bool) async throws {
        if subscribed {
            _ = try await subscribe(channelId: channelID)
        } else {
            _ = try await unsubscribe(channelId: channelID)
        }
    }

    func addMusicVideo(videoID: String, toPlaylistID playlistID: String) async throws {
        let normalizedID = playlistID.hasPrefix("VL")
            ? String(playlistID.dropFirst(2))
            : playlistID
        let actions = PlaylistEditAction.dictionaries([.addVideo(videoId: videoID)])
        _ = try await editPlaylist(playlistId: normalizedID, actions: actions)
    }

    func createMusicPlaylist(title: String) async throws -> PlaylistSummary {
        let json = try await createPlaylist(title: title)
        guard let rawID = PlaylistEditAction.extractPlaylistId(from: json), !rawID.isEmpty else {
            throw MusicBackendError.itemNotFound(title)
        }
        let browseID = rawID.hasPrefix("VL") ? rawID : "VL\(rawID)"
        return PlaylistSummary(id: browseID, title: title, author: nil, artworkURL: nil)
    }
}
