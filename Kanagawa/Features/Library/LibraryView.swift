import KanagawaCore
import KanagawaDesign
import SwiftData
import SwiftUI

enum CollectionCategory: String, Hashable, CaseIterable, Identifiable {
    case playlists
    case albums
    case artists
    case tracks
    case downloads
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playlists: "Playlists"
        case .albums: "Albums"
        case .artists: "Artists"
        case .tracks: "Tracks"
        case .downloads: "Downloads"
        case .history: "History"
        }
    }

    var systemImage: String {
        switch self {
        case .playlists: "music.note.list"
        case .albums: "opticaldisc"
        case .artists: "music.mic"
        case .tracks: "music.note"
        case .downloads: "arrow.down.circle"
        case .history: "clock"
        }
    }
}

struct LibraryView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(\.kanagawaMetrics) private var metrics

    @Query(sort: \SavedTrackEntity.savedAt, order: .reverse)
    private var savedTracks: [SavedTrackEntity]

    @Query(sort: \SavedAlbumEntity.savedAt, order: .reverse)
    private var savedAlbums: [SavedAlbumEntity]

    @Query(sort: \SavedPlaylistEntity.savedAt, order: .reverse)
    private var savedPlaylists: [SavedPlaylistEntity]

    @Query(sort: \SavedArtistEntity.savedAt, order: .reverse)
    private var savedArtists: [SavedArtistEntity]

    @Query(sort: \DownloadedTrackEntity.downloadedAt, order: .reverse)
    private var downloadedTracks: [DownloadedTrackEntity]

    @Query(sort: \PlayHistoryEntity.lastPlayedAt, order: .reverse)
    private var playHistory: [PlayHistoryEntity]

    @Query(sort: \RecentlyViewedEntity.viewedAt, order: .reverse)
    private var recentlyViewed: [RecentlyViewedEntity]

    var navigationPath: Binding<NavigationPath>? = nil

    @State private var fallbackPath = NavigationPath()
    @State private var isSettingsPresented = false

    var body: some View {
        NavigationStack(path: navigationPath ?? $fallbackPath) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    if let syncError = libraryStore.syncError {
                        Text(syncError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal, metrics.horizontalPadding)
                    }

                    #if os(macOS)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recently Added")
                            .font(.largeTitle.weight(.bold))
                            .tracking(-0.6)
                        Divider()
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 8)

                    if recentlyAddedItems.isEmpty && recentlyViewed.isEmpty && playHistory.isEmpty {
                        ContentUnavailableView(
                            "Your Library Is Empty",
                            systemImage: "music.note.list",
                            description: Text("Save songs, albums, or playlists—or sync your YouTube Music library.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        if !recentlyAddedItems.isEmpty {
                            recentlyAddedGrid
                        }

                        if !recentlyViewed.isEmpty {
                            BrowseShelfView(
                                shelf: BrowseShelf(
                                    id: "library_recently_viewed",
                                    title: "Recently viewed",
                                    items: Array(recentlyViewed.prefix(20)).map(\.asBrowseItem)
                                )
                            )
                        }

                        recentActivityShelf
                    }
                    #else
                    if metrics.isWide {
                        wideCategoryTiles
                    } else {
                        VStack(spacing: 0) {
                            ForEach(CollectionCategory.allCases) { category in
                                NavigationLink(value: category) {
                                    categoryRow(category: category, count: count(for: category))
                                }
                                .buttonStyle(.tactile)

                                if category != CollectionCategory.allCases.last {
                                    Divider()
                                        .padding(.leading, 58)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }

                    if !recentlyViewed.isEmpty {
                        BrowseShelfView(
                            shelf: BrowseShelf(
                                id: "library_recently_viewed",
                                title: "Recently viewed",
                                items: Array(recentlyViewed.prefix(20)).map(\.asBrowseItem)
                            )
                        )
                    }

                    if !recentlyAddedItems.isEmpty {
                        if metrics.isDesktopStyle {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Recently added")
                                    .font(.title2.weight(.bold))
                                    .padding(.horizontal, metrics.horizontalPadding)

                                recentlyAddedGrid
                            }
                        } else {
                            BrowseShelfView(
                                shelf: BrowseShelf(
                                    id: "library_recently_added",
                                    title: "Recently added",
                                    items: recentlyAddedItems
                                )
                            )
                        }
                    }

                    recentActivityShelf
                    #endif
                }
                .padding(.bottom, metrics.isWide ? 116 : 108)
            }
            .kanagawaAdaptiveContainer()
            .stabilizeTabBottomAccessory()
            .refreshable {
                await libraryStore.syncWithYouTubeMusic()
            }
            #if os(iOS)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(UIDevice.current.userInterfaceIdiom == .pad ? .large : .inline)
            #else
            .navigationTitle("")
            #endif
            .withBrowseDestinations()
            .navigationDestination(for: CollectionCategory.self) { category in
                CollectionDetailListView(category: category)
            }
            .toolbar {
                ToolbarItemGroup(placement: .platformTrailing) {
                    if playbackStore.account != nil {
                        Button {
                            Task { await libraryStore.syncWithYouTubeMusic() }
                        } label: {
                            if libraryStore.isSyncing {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(libraryStore.isSyncing)
                        .accessibilityLabel("Sync Library")
                    }

                    #if os(iOS)
                    NavigationLink {
                        EQSheetView()
                    } label: {
                        Image(systemName: "slider.vertical.3")
                    }
                    .accessibilityLabel("Equalizer")

                    Button {
                        isSettingsPresented = true
                    } label: {
                        if let avatarURL = playbackStore.account?.avatarURL {
                            AsyncImage(url: avatarURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Image(systemName: "person.crop.circle.fill")
                                }
                            }
                            .frame(width: 28, height: 28)
                            .clipShape(.circle)
                        } else {
                            Image(systemName: "gearshape")
                        }
                    }
                    .accessibilityLabel("Settings")
                    #endif
                }
            }
            .sheet(isPresented: $isSettingsPresented) {
                SettingsView()
            }
        }
    }

    private var recentlyAddedItems: [BrowseItem] {
        var entries: [(date: Date, item: BrowseItem)] = []
        entries.reserveCapacity(
            min(savedAlbums.count, 20) + min(savedPlaylists.count, 20) + min(savedArtists.count, 20) + min(savedTracks.count, 20)
        )

        for entity in savedAlbums.prefix(20) {
            entries.append((entity.savedAt, .album(entity.asSummary)))
        }
        for entity in savedPlaylists.prefix(20) {
            entries.append((entity.savedAt, .playlist(entity.asSummary)))
        }
        for entity in savedArtists.prefix(20) {
            entries.append((entity.savedAt, .artist(entity.asSummary)))
        }
        for entity in savedTracks.prefix(20) {
            entries.append((entity.savedAt, .song(entity.asTrack)))
        }

        return entries
            .sorted { $0.date > $1.date }
            .prefix(20)
            .map(\.item)
    }

    private func count(for category: CollectionCategory) -> Int {
        switch category {
        case .playlists: savedPlaylists.count
        case .albums: savedAlbums.count
        case .artists: savedArtists.count
        case .tracks: savedTracks.count
        case .downloads: downloadedTracks.count
        case .history: playHistory.count
        }
    }

    private func categoryRow(category: CollectionCategory, count: Int) -> some View {
        HStack(spacing: 16) {
            Image(systemName: category.systemImage)
                .font(.title3.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: 24)

            Text(category.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Spacer()

            if count > 0 {
                Text("\(count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private var isDesktop: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private var wideCategoryTiles: some View {
        let columnCount = metrics.isPad && metrics.containerSize.width >= 680 ? 3 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)

        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(CollectionCategory.allCases) { category in
                let itemCount = count(for: category)
                NavigationLink(value: category) {
                    HStack(spacing: 12) {
                        Image(systemName: category.systemImage)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.tint)
                            .frame(width: 24)

                        Text(category.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if itemCount > 0 {
                            Text("\(itemCount)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.tactile)
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.top, 6)
    }

    private var recentlyAddedGrid: some View {
        LazyVGrid(columns: metrics.gridColumns, spacing: 22) {
            ForEach(recentlyAddedItems) { item in
                switch item {
                case let .album(album):
                    NavigationLink(value: album) {
                        libraryAddedCard(artworkURL: album.artworkURL, title: album.title, subtitle: album.artist)
                    }
                    .buttonStyle(.tactile)
                    .draggable(MusicDragItem.album(album))
                    .contextMenu {
                        AlbumMenuItems(album: album)
                    }

                case let .playlist(playlist):
                    NavigationLink(value: playlist) {
                        libraryAddedCard(artworkURL: playlist.artworkURL, title: playlist.title, subtitle: playlist.author ?? "Playlist")
                    }
                    .buttonStyle(.tactile)
                    .draggable(MusicDragItem.playlist(playlist))
                    .contextMenu {
                        PlaylistMenuItems(playlist: playlist)
                    }

                case let .song(track):
                    Button {
                        playbackStore.play(track: track)
                    } label: {
                        libraryAddedCard(artworkURL: track.artworkURL, title: track.title, subtitle: track.artist, isSong: true)
                    }
                    .buttonStyle(.tactile)
                    .draggable(MusicDragItem.track(track))
                    .contextMenu {
                        TrackMenuItems(track: track)
                    }

                case let .artist(artist):
                    NavigationLink(value: artist) {
                        libraryAddedCard(artworkURL: artist.artworkURL, title: artist.name, subtitle: artist.subtitle ?? "Artist", isCircle: true)
                    }
                    .buttonStyle(.tactile)
                    .draggable(MusicDragItem.artist(artist))
                    .contextMenu {
                        ArtistMenuItems(artist: artist)
                    }
                }
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
    }

    private func libraryAddedCard(artworkURL: URL?, title: String, subtitle: String, isSong: Bool = false, isCircle: Bool = false) -> some View {
        VStack(alignment: isCircle ? .center : .leading, spacing: 7) {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            .glassEffect(.clear, in: isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            .macHoverCard(showsPlayBadge: isSong, isCircle: isCircle)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: isCircle ? .center : .leading)
    }

    private var recentActivityShelf: some View {
        let pad = metrics.horizontalPadding
        let cardSide = metrics.squareCardSize

        return VStack(alignment: .leading, spacing: 14) {
            Text("Recent activity")
                .font(.title2.weight(.bold))
                .tracking(metrics.isDesktopStyle ? -0.4 : 0)
                .padding(.horizontal, pad)

            if playHistory.isEmpty {
                Text("Songs you listen to will show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, pad)
            } else {
                let tracks = Array(playHistory.prefix(20)).map(\.asTrack)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: metrics.shelfSpacing) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                            Button {
                                playbackStore.play(track: track, fromQueue: tracks, startingAt: index)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    AsyncImage(url: track.artworkURL) { phase in
                                        if let image = phase.image {
                                            image.resizable().scaledToFill()
                                        } else {
                                            Color.secondary.opacity(0.2)
                                        }
                                    }
                                    .frame(width: cardSide, height: cardSide)
                                    .clipShape(.rect(cornerRadius: 10))
                                    .glassEffect(.clear, in: .rect(cornerRadius: 10))
                                    .macHoverCard(showsPlayBadge: true)

                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(width: cardSide, alignment: .leading)
                            }
                            .buttonStyle(.tactile)
                        }
                    }
                    .padding(.horizontal, pad)
                    .padding(.vertical, 6)
                }
            }
        }
    }
}

struct CollectionDetailListView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(\.kanagawaMetrics) private var metrics

    let category: CollectionCategory

    @Query(sort: \SavedTrackEntity.savedAt, order: .reverse)
    private var savedTracks: [SavedTrackEntity]

    @Query(sort: \SavedAlbumEntity.savedAt, order: .reverse)
    private var savedAlbums: [SavedAlbumEntity]

    @Query(sort: \SavedPlaylistEntity.savedAt, order: .reverse)
    private var savedPlaylists: [SavedPlaylistEntity]

    @Query(sort: \SavedArtistEntity.savedAt, order: .reverse)
    private var savedArtists: [SavedArtistEntity]

    @Query(sort: \DownloadedTrackEntity.downloadedAt, order: .reverse)
    private var downloadedTracks: [DownloadedTrackEntity]

    @Query(sort: \PlayHistoryEntity.lastPlayedAt, order: .reverse)
    private var playHistory: [PlayHistoryEntity]

    @State private var cloudHistory: [HistorySection] = []
    @State private var isLoadingHistory = false
    @State private var isNewPlaylistAlertPresented = false
    @State private var newPlaylistTitle = ""
    @State private var isCreatingPlaylist = false
    @State private var playlistError: String?
    @State private var isLibraryDropTargeted = false

    var body: some View {
        Group {
            if metrics.usesAdaptiveGrid && (category == .albums || category == .playlists || category == .artists) {
                collectionGrid
                    #if os(macOS)
                    .navigationTitle("")
                    #else
                    .navigationTitle(category.title)
                    #endif
            } else {
                listView
                    #if os(macOS)
                    .safeAreaPadding(.bottom, 96)
                    #else
                    .contentMargins(.bottom, 64, for: .scrollContent)
                    #endif
            }
        }
        .kanagawaAdaptiveContainer()
        .stabilizeTabBottomAccessory()
        .musicDropBorder(isLibraryDropTargeted && category != .history, cornerRadius: 12)
        .dropDestination(for: MusicDragItem.self) { items, _ in
            switch category {
            case .tracks, .albums, .artists, .playlists:
                return libraryStore.saveDroppedItems(items, category: category, playbackStore: playbackStore)
            case .downloads:
                return downloadStore.downloadDroppedItems(items, playbackStore: playbackStore)
            case .history:
                return false
            }
        } isTargeted: { targeted in
            isLibraryDropTargeted = targeted && category != .history
        }
        .toolbar {
            if category == .playlists {
                ToolbarItem(placement: .platformTrailing) {
                    Button("New Playlist", systemImage: "plus") {
                        newPlaylistTitle = ""
                        isNewPlaylistAlertPresented = true
                    }
                    .disabled(isCreatingPlaylist)
                }
            }
            #if os(macOS)
            ToolbarItem(placement: .platformTrailing) {
                Button("Refresh", systemImage: "arrow.triangle.2.circlepath") {
                    Task {
                        await libraryStore.syncWithYouTubeMusic()
                        if category == .history {
                            await loadCloudHistory()
                        }
                    }
                }
                .disabled(libraryStore.isSyncing)
            }
            #endif
        }
        .alert("New Playlist", isPresented: $isNewPlaylistAlertPresented) {
            TextField("Playlist title", text: $newPlaylistTitle)
            Button("Create") {
                let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                isCreatingPlaylist = true
                Task {
                    defer { isCreatingPlaylist = false }
                    do {
                        _ = try await libraryStore.createPlaylist(title: title)
                    } catch {
                        playlistError = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates a playlist on your YouTube Music account and saves it to your library.")
        }
        .alert("Could Not Create Playlist", isPresented: Binding(
            get: { playlistError != nil },
            set: { if !$0 { playlistError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            if let playlistError {
                Text(playlistError)
            }
        }
        .task(id: category) {
            if category == .history {
                await loadCloudHistory()
            }
        }
    }

    private var listView: some View {
        List {
            #if os(macOS)
            VStack(alignment: .leading, spacing: 10) {
                Text(category.title)
                    .font(.largeTitle.weight(.bold))
                    .tracking(-0.6)
                Divider()
            }
            .listRowSeparator(.hidden)
            #endif

            switch category {
            case .tracks:
                tracksList
            case .albums:
                albumsList
            case .artists:
                artistsList
            case .playlists:
                playlistsList
            case .downloads:
                downloadsList
            case .history:
                historyList
            }
        }
        .listStyle(.plain)
        #if os(iOS)
        .navigationTitle(category.title)
        #else
        .navigationTitle("")
        .contentMargins(.bottom, 96, for: .scrollContent)
        #endif
        .refreshable {
            await libraryStore.syncWithYouTubeMusic()
            if category == .history {
                await loadCloudHistory()
            }
        }
    }

    private var collectionGrid: some View {
        let columns = metrics.gridColumns

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 10) {
                    Text(category.title)
                        .font(.largeTitle.weight(.bold))
                        .tracking(-0.6)
                    Divider()
                }
                #endif

                if category == .albums {
                    if savedAlbums.isEmpty {
                        ContentUnavailableView(
                            "No Saved Albums",
                            systemImage: "opticaldisc",
                            description: Text("Save albums from Browse or sync your YouTube Music library.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(savedAlbums, id: \.browseID) { entity in
                                let summary = entity.asSummary
                                NavigationLink(value: summary) {
                                    collectionCard(artworkURL: summary.artworkURL, title: summary.title, subtitle: summary.artist)
                                }
                                .buttonStyle(.tactile)
                                .draggable(MusicDragItem.album(summary))
                                .contextMenu {
                                    AlbumMenuItems(album: summary)
                                }
                            }
                        }
                    }
                } else if category == .artists {
                    if savedArtists.isEmpty {
                        ContentUnavailableView(
                            "No Liked Artists",
                            systemImage: "music.mic",
                            description: Text("Like artists from Browse or sync your YouTube Music subscriptions.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(savedArtists, id: \.browseID) { entity in
                                let summary = entity.asSummary
                                NavigationLink(value: summary) {
                                    collectionCard(artworkURL: summary.artworkURL, title: summary.name, subtitle: summary.subtitle ?? "Artist", isCircle: true)
                                }
                                .buttonStyle(.tactile)
                                .draggable(MusicDragItem.artist(summary))
                                .contextMenu {
                                    ArtistMenuItems(artist: summary, channelID: entity.channelID)
                                }
                            }
                        }
                    }
                } else if savedPlaylists.isEmpty {
                    ContentUnavailableView(
                        "No Saved Playlists",
                        systemImage: "music.note.list",
                        description: Text("Save playlists or sync your YouTube Music playlists.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    LazyVGrid(columns: columns, spacing: 22) {
                        ForEach(savedPlaylists, id: \.browseID) { entity in
                            let summary = entity.asSummary
                            NavigationLink(value: summary) {
                                collectionCard(artworkURL: summary.artworkURL, title: summary.title, subtitle: summary.author ?? "Playlist")
                            }
                            .buttonStyle(.tactile)
                            .draggable(MusicDragItem.playlist(summary))
                            .contextMenu {
                                PlaylistMenuItems(playlist: summary)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, metrics.isWide ? 116 : 100)
        }
    }

    private func collectionCard(artworkURL: URL?, title: String, subtitle: String, isCircle: Bool = false) -> some View {
        VStack(alignment: isCircle ? .center : .leading, spacing: 7) {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            .glassEffect(.clear, in: isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            .macHoverCard(isCircle: isCircle)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: isCircle ? .center : .leading)
    }

    @ViewBuilder
    private var tracksList: some View {
        if savedTracks.isEmpty {
            ContentUnavailableView(
                "No Saved Tracks",
                systemImage: "music.note",
                description: Text("Add tracks from Now Playing or pull down to sync your YouTube Music likes.")
            )
            .listRowSeparator(.hidden)
        } else {
            let tracks = savedTracks.map(\.asTrack)
            ForEach(Array(savedTracks.enumerated()), id: \.element.trackID) { index, entity in
                let track = entity.asTrack
                trackRow(track: track, subtitle: track.artist) {
                    playbackStore.play(track: track, fromQueue: tracks, startingAt: index)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        libraryStore.removeTrack(trackID: entity.trackID)
                    }
                }
                .draggable(MusicDragItem.track(track))
                .contextMenu {
                    TrackMenuItems(track: track)
                }
            }
        }
    }

    @ViewBuilder
    private var artistsList: some View {
        if savedArtists.isEmpty {
            ContentUnavailableView(
                "No Liked Artists",
                systemImage: "music.mic",
                description: Text("Like artists from Browse or pull down to sync your YouTube Music subscriptions.")
            )
            .listRowSeparator(.hidden)
        } else {
            ForEach(savedArtists, id: \.browseID) { entity in
                let summary = entity.asSummary
                NavigationLink(value: summary) {
                    collectionRow(
                        artworkURL: summary.artworkURL,
                        title: summary.name,
                        subtitle: summary.subtitle ?? "Artist",
                        isCircle: true
                    )
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        libraryStore.removeArtist(browseID: entity.browseID, channelID: entity.channelID)
                    }
                }
                .draggable(MusicDragItem.artist(summary))
                .contextMenu {
                    ArtistMenuItems(artist: summary, channelID: entity.channelID)
                }
            }
        }
    }

    @ViewBuilder
    private var albumsList: some View {
        if savedAlbums.isEmpty {
            ContentUnavailableView(
                "No Saved Albums",
                systemImage: "opticaldisc",
                description: Text("Save albums from Browse or pull down to sync your library.")
            )
            .listRowSeparator(.hidden)
        } else {
            ForEach(savedAlbums, id: \.browseID) { entity in
                let summary = entity.asSummary
                NavigationLink(value: summary) {
                    collectionRow(artworkURL: summary.artworkURL, title: summary.title, subtitle: summary.artist)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        libraryStore.removeAlbum(browseID: entity.browseID)
                    }
                }
                .draggable(MusicDragItem.album(summary))
                .contextMenu {
                    AlbumMenuItems(album: summary)
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsList: some View {
        if savedPlaylists.isEmpty {
            ContentUnavailableView(
                "No Saved Playlists",
                systemImage: "music.note.list",
                description: Text("Save playlists or pull down to sync your YouTube Music playlists.")
            )
            .listRowSeparator(.hidden)
        } else {
            ForEach(savedPlaylists, id: \.browseID) { entity in
                let summary = entity.asSummary
                NavigationLink(value: summary) {
                    collectionRow(
                        artworkURL: summary.artworkURL,
                        title: summary.title,
                        subtitle: summary.author ?? "Playlist"
                    )
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        libraryStore.removePlaylist(browseID: entity.browseID)
                    }
                }
                .draggable(MusicDragItem.playlist(summary))
                .contextMenu {
                    PlaylistMenuItems(playlist: summary)
                }
            }
        }
    }

    @ViewBuilder
    private var downloadsList: some View {
        if let error = downloadStore.lastError {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red)
        }

        if !downloadStore.activeProgress.isEmpty {
            Section("Downloading") {
                ForEach(Array(downloadStore.activeProgress.keys.sorted()), id: \.self) { trackID in
                    let fraction = downloadStore.activeProgress[trackID] ?? 0
                    HStack {
                        Text(trackID)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        ProgressView(value: fraction)
                            .frame(width: 96)
                    }
                }
            }
        }

        if downloadedTracks.isEmpty && downloadStore.activeProgress.isEmpty {
            ContentUnavailableView(
                "No Offline Downloads",
                systemImage: "arrow.down.circle",
                description: Text("Download songs, albums, or playlists to listen without an internet connection.")
            )
            .listRowSeparator(.hidden)
        } else if !downloadedTracks.isEmpty {
            let tracks = downloadedTracks.map(\.asTrack)
            ForEach(Array(downloadedTracks.enumerated()), id: \.element.trackID) { index, entity in
                let track = entity.asTrack
                let formattedSize = ByteCountFormatter.string(fromByteCount: entity.byteSize, countStyle: .file)
                trackRow(track: track, subtitle: "\(track.artist) • \(formattedSize)") {
                    playbackStore.play(track: track, fromQueue: tracks, startingAt: index)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        downloadStore.removeDownload(trackID: entity.trackID)
                    }
                }
                .draggable(MusicDragItem.track(track))
                .contextMenu {
                    TrackMenuItems(track: track)
                }
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if isLoadingHistory && cloudHistory.isEmpty && playHistory.isEmpty {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .listRowSeparator(.hidden)
        } else if cloudHistory.isEmpty && playHistory.isEmpty {
            ContentUnavailableView(
                "No Listening History",
                systemImage: "clock",
                description: Text("Sign in to view your YouTube Music history, or play songs to log local history here.")
            )
            .listRowSeparator(.hidden)
        } else {
            ForEach(cloudHistory) { section in
                Section(section.title) {
                    ForEach(Array(section.tracks.enumerated()), id: \.element.id) { index, track in
                        trackRow(track: track, subtitle: track.album ?? track.artist) {
                            playbackStore.play(track: track, fromQueue: section.tracks, startingAt: index)
                        }
                        .draggable(MusicDragItem.track(track))
                        .contextMenu {
                            TrackMenuItems(track: track)
                        }
                    }
                }
            }

            if !playHistory.isEmpty {
                let tracks = playHistory.map(\.asTrack)
                Section("Played on This Device") {
                    ForEach(Array(playHistory.enumerated()), id: \.element.trackID) { index, entity in
                        let track = entity.asTrack
                        let detail = entity.playCount > 1
                            ? "\(track.artist) • \(entity.playCount) plays"
                            : track.artist

                        trackRow(track: track, subtitle: detail) {
                            playbackStore.play(track: track, fromQueue: tracks, startingAt: index)
                        }
                        .draggable(MusicDragItem.track(track))
                        .contextMenu {
                            TrackMenuItems(
                                track: track,
                                removeLabel: "Remove from Play History",
                                onRemove: {
                                    libraryStore.removeHistoryItem(trackID: entity.trackID)
                                }
                            )
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                libraryStore.removeHistoryItem(trackID: entity.trackID)
                            }
                        }
                    }

                    Button("Clear Local Play History", role: .destructive) {
                        libraryStore.clearHistory()
                    }
                }
            }
        }
    }

    private func loadCloudHistory() async {
        isLoadingHistory = true
        if let sections = try? await playbackStore.backend.fetchListeningHistory() {
            cloudHistory = sections
        }
        isLoadingHistory = false
    }

    private func trackRow(track: Track, subtitle: String, action: @escaping () -> Void) -> some View {
        let isCurrent = playbackStore.currentTrack?.id == track.id
        return HStack(spacing: 12) {
            ZStack {
                AsyncImage(url: track.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.2)
                    }
                }
                if isCurrent {
                    Color.black.opacity(0.42)
                    NowPlayingBarsIndicator(
                        isPlaying: playbackStore.isPlaying,
                        barColor: .white
                    )
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if downloadStore.isDownloaded(track.id) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    private func collectionRow(artworkURL: URL?, title: String, subtitle: String, isCircle: Bool = false) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
