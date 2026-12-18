import KanagawaCore
import KanagawaDesign
import SwiftUI

private enum SearchCategory: String, CaseIterable, Hashable, Identifiable {
    case topResults = "Top Results"
    case artists = "Artists"
    case albums = "Albums"
    case songs = "Songs"
    case playlists = "Playlists"

    var id: String { rawValue }

    var backendScope: SearchScope? {
        switch self {
        case .topResults: nil
        case .artists: .artists
        case .albums: .albums
        case .songs: .songs
        case .playlists: .playlists
        }
    }
}

struct SearchView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(\.kanagawaMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("kanagawa.recentSearches") private var recentSearchesData = "[]"

    var navigationPath: Binding<NavigationPath>? = nil

    @State private var fallbackPath = NavigationPath()
    @State private var query = ""
    @State private var scope: SearchCategory = .topResults
    @State private var audioTracksOnly = true
    @State private var featuredResult: BrowseItem?
    @State private var results: [BrowseItem] = []
    @State private var topArtists: [ArtistSummary] = []
    @State private var topAlbums: [AlbumSummary] = []
    @State private var topSongs: [Track] = []
    @State private var topPlaylists: [PlaylistSummary] = []
    @State private var suggestions: [String] = []
    @State private var submittedQuery = ""
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var suggestionTask: Task<Void, Never>?
    @State private var hoveredSongID: String?
    #if os(macOS)
    @State private var isSearchFieldPresented = false
    @State private var hoveredSuggestion: String?
    @State private var hoveredRecentSearch: String?
    @State private var hoveredTopResultID: String?
    #endif

    var body: some View {
        NavigationStack(path: navigationPath ?? $fallbackPath) {
            #if os(macOS)
            macDesktopBody
                .navigationTitle("")
                .withBrowseDestinations()
                .searchable(text: $query, isPresented: $isSearchFieldPresented, prompt: "Songs, albums, artists, playlists")
                .onAppear {
                    if query.isEmpty {
                        isSearchFieldPresented = true
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kanagawa.focusSearch"))) { _ in
                    isSearchFieldPresented = true
                }
                .onSubmit(of: .search) {
                    runSearch()
                }
                .onChange(of: query) { _, newValue in
                    updateSuggestions(for: newValue)
                }
                .onChange(of: scope) {
                    runSearchIfNonEmpty()
                }
                .onChange(of: audioTracksOnly) {
                    if scope == .songs {
                        runSearchIfNonEmpty()
                    }
                }
            #else
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let activeItems = iosActiveResults
            List {
                if !submittedQuery.isEmpty || isSearching {
                    Section {
                        searchCategoryStrip
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .listRowBackground(Color.clear)
                    }
                }

                if trimmedQuery.isEmpty && !recentSearches.isEmpty {
                    Section {
                        ForEach(recentSearches, id: \.self) { term in
                            Button {
                                submitSearchTerm(term)
                            } label: {
                                Label(term, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                            }
                        }
                    } header: {
                        HStack {
                            Text("Recent Searches")
                            Spacer()
                            Button("Clear") {
                                clearRecentSearches()
                            }
                            .font(.caption)
                        }
                    }
                } else if !trimmedQuery.isEmpty && trimmedQuery != submittedQuery && !suggestions.isEmpty {
                    Section("Suggestions") {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                submitSearchTerm(suggestion)
                            } label: {
                                Label(suggestion, systemImage: "magnifyingglass")
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                }

                if let searchError {
                    Text(searchError)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }

                if isSearching {
                    HStack {
                        Spacer()
                        ProgressView("Searching…")
                        Spacer()
                    }
                    .listRowSeparator(.hidden)
                }

                if scope == .topResults {
                    ForEach(activeItems) { item in
                        resultRow(for: item, showingType: true)
                    }
                } else if metrics.usesAdaptiveGrid && (scope == .albums || scope == .artists || scope == .playlists) && !activeItems.isEmpty {
                    LazyVGrid(columns: metrics.gridColumns, spacing: 20) {
                        ForEach(activeItems) { item in
                            gridResultCard(for: item)
                        }
                    }
                    .padding(.vertical, 6)
                    .listRowInsets(EdgeInsets(top: 8, leading: metrics.horizontalPadding, bottom: 8, trailing: metrics.horizontalPadding))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(activeItems) { item in
                        resultRow(for: item)
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if activeItems.isEmpty && !isSearching && searchError == nil
                    && (trimmedQuery.isEmpty ? recentSearches.isEmpty : suggestions.isEmpty) {
                    ContentUnavailableView.search(text: query)
                }
            }
            .kanagawaAdaptiveContainer()
            .contentMargins(.bottom, 64, for: .scrollContent)
            .stabilizeTabBottomAccessory()
            .navigationTitle("Search")
            .withBrowseDestinations()
            .searchable(text: $query, prompt: "Songs, albums, artists, playlists")
            .onSubmit(of: .search) {
                runSearch()
            }
            .onChange(of: query) { _, newValue in
                updateSuggestions(for: newValue)
            }
            .onChange(of: scope) {
                runSearchIfNonEmpty()
            }
            .onChange(of: audioTracksOnly) {
                if scope == .songs {
                    runSearchIfNonEmpty()
                }
            }
            .toolbar {
                if scope == .songs {
                    ToolbarItem(placement: .platformTrailing) {
                        Toggle("ATV", isOn: $audioTracksOnly)
                            .toggleStyle(.button)
                            .help("Filter to audio tracks (ATV) only")
                    }
                }
            }
            #endif
        }
    }

    private var searchCategoryStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SearchCategory.allCases) { category in
                    Button {
                        scope = category
                    } label: {
                        Text(category.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 15)
                            .frame(minHeight: 44)
                            .foregroundStyle(scope == category ? Color.white : Color.primary)
                            .background(
                                scope == category ? searchCategoryAccent : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(scope == category ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var searchCategoryAccent: Color {
        Color(red: 0.94, green: 0.11, blue: 0.23)
    }

    #if os(macOS)
    private var uiSpring: Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : KanagawaSprings.state
    }

    private var macDesktopBody: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let showsScopeBar = !submittedQuery.isEmpty || isSearching || !results.isEmpty || featuredResult != nil

        return VStack(spacing: 0) {
            macSearchHeader(showsScopeBar: showsScopeBar)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let searchError {
                        Text(searchError)
                            .foregroundStyle(.red)
                            .font(.footnote)
                            .padding(.horizontal, 28)
                    }

                    if !trimmedQuery.isEmpty && trimmedQuery != submittedQuery && !suggestions.isEmpty {
                        macSuggestionsSection
                    }

                    let hasAnyContent = !results.isEmpty
                        || featuredResult != nil
                        || !topArtists.isEmpty
                        || !topAlbums.isEmpty
                        || !topSongs.isEmpty
                        || !topPlaylists.isEmpty

                    if isSearching {
                        ProgressView("Searching…")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    } else if !hasAnyContent && searchError == nil {
                        if trimmedQuery.isEmpty {
                            if !recentSearches.isEmpty {
                                macRecentSearchesSection
                            } else {
                                ContentUnavailableView(
                                    "Search Kanagawa",
                                    systemImage: "magnifyingglass",
                                    description: Text("Find songs, albums, artists, and playlists.")
                                )
                                .frame(maxWidth: .infinity, minHeight: 280)
                            }
                        } else if suggestions.isEmpty && !submittedQuery.isEmpty {
                            ContentUnavailableView.search(text: submittedQuery)
                                .frame(maxWidth: .infinity, minHeight: 280)
                        }
                    } else if scope == .songs {
                        macSongResultsList
                    } else if scope == .topResults {
                        macTopResultsSections
                    } else {
                        macGridResults
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 110)
            }
        }
    }

    private func macSearchHeader(showsScopeBar: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Text("Search")
                .font(.largeTitle.weight(.bold))
                .tracking(-0.6)

            Spacer(minLength: 12)

            if showsScopeBar {
                HStack(spacing: 4) {
                    ForEach(SearchCategory.allCases) { category in
                        let isSelected = scope == category
                        Button {
                            withAnimation(uiSpring) {
                                scope = category
                            }
                        } label: {
                            Text(category.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.primary.opacity(0.14) : Color.clear,
                                    in: .capsule
                                )
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.tactile)
                    }

                    if scope == .songs {
                        Toggle(isOn: $audioTracksOnly) {
                            Text("Audio Only")
                                .font(.caption.weight(.semibold))
                        }
                        .toggleStyle(.button)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("Filter to official audio tracks only")
                        .padding(.leading, 4)
                    }
                }
                .padding(3)
                .background(.primary.opacity(0.05), in: .capsule)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var macSuggestionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Suggestions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 2) {
                ForEach(suggestions, id: \.self) { suggestion in
                    macQueryShortcutRow(
                        term: suggestion,
                        systemImage: "magnifyingglass",
                        verticalPadding: 8,
                        trailingIconSize: .caption2,
                        hoveredTerm: $hoveredSuggestion
                    )
                }
            }
        }
        .padding(.horizontal, 28)
    }

    private var macRecentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Searches")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Clear") {
                    clearRecentSearches()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            LazyVStack(spacing: 2) {
                ForEach(recentSearches, id: \.self) { term in
                    macQueryShortcutRow(
                        term: term,
                        systemImage: "clock.arrow.circlepath",
                        verticalPadding: 9,
                        trailingIconSize: .caption,
                        hoveredTerm: $hoveredRecentSearch
                    )
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
    }

    private func macQueryShortcutRow(
        term: String,
        systemImage: String,
        verticalPadding: CGFloat,
        trailingIconSize: Font,
        hoveredTerm: Binding<String?>
    ) -> some View {
        let isHovered = hoveredTerm.wrappedValue == term
        return Button {
            submitSearchTerm(term)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(trailingIconSize)
                    .foregroundStyle(.secondary)
                Text(term)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.up.left")
                    .font(trailingIconSize)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, verticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tactile)
        .background(Color.primary.opacity(isHovered ? 0.09 : 0.04), in: .rect(cornerRadius: 8))
        .onHover { hovering in
            hoveredTerm.wrappedValue = hovering ? term : (hoveredTerm.wrappedValue == term ? nil : hoveredTerm.wrappedValue)
        }
    }

    private var macSongResultsList: some View {
        let tracks = results.compactMap { item -> Track? in
            if case let .song(track) = item { return track }
            return nil
        }
        return LazyVStack(spacing: 2) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                macSongRow(track: track, index: index, queue: tracks, compact: false)
            }
        }
        .padding(.horizontal, 20)
    }

    private func macSongRow(track: Track, index: Int, queue: [Track], compact: Bool) -> some View {
        let isHovered = hoveredSongID == track.id
        let isCurrent = playbackStore.currentTrack?.id == track.id
        let artworkSize: CGFloat = compact ? 42 : 44

        return HStack(spacing: 12) {
            ZStack {
                ArtworkTileView(url: track.artworkURL, cornerRadius: 7)
                if isCurrent {
                    Color.black.opacity(0.42)
                    NowPlayingBarsIndicator(
                        isPlaying: playbackStore.isPlaying,
                        barColor: .white
                    )
                }
            }
            .frame(width: artworkSize, height: artworkSize)
            .clipShape(.rect(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font((compact ? Font.subheadline : Font.body).weight(.medium))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Text(track.album.map { "\(track.artist) • \($0)" } ?? track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isHovered || isCurrent {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    playbackStore.enqueueNext(track)
                }
                .labelStyle(.iconOnly)
                .font(.caption)
                .foregroundStyle(.secondary)
                .buttonStyle(.tactile)
                .help("Play Next")

                Button("Queue Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                    playbackStore.enqueueLast(track)
                }
                .labelStyle(.iconOnly)
                .font(.caption)
                .foregroundStyle(.secondary)
                .buttonStyle(.tactile)
                .help("Queue Last")
            } else if !compact, let duration = track.duration, duration > 0 {
                Text(formatDuration(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Menu {
                TrackMenuItems(track: track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(compact && !isHovered && !isCurrent ? 0.55 : 1)
            .help("More options for \(track.title)")
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .background(
            isHovered ? Color.primary.opacity(0.07) : Color.clear,
            in: .rect(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredSongID = hovering ? track.id : (hoveredSongID == track.id ? nil : hoveredSongID)
        }
        .onTapGesture {
            playbackStore.play(track: track, fromQueue: queue, startingAt: index)
        }
        .draggable(MusicDragItem.track(track))
        .contextMenu {
            TrackMenuItems(track: track)
        }
    }

    private var macTopResultsSections: some View {
        let heroAndTop = uniqueItems([featuredResult].compactMap { $0 } + results)
        let topBento = Array(heroAndTop.prefix(8))
        let artistsSlice = topArtists.isEmpty ? heroAndTop.compactMap { if case let .artist(a) = $0 { return a }; return nil } : topArtists
        let albumsSlice = topAlbums.isEmpty ? heroAndTop.compactMap { if case let .album(a) = $0 { return a }; return nil } : topAlbums
        let songsSlice = topSongs.isEmpty ? heroAndTop.compactMap { if case let .song(t) = $0 { return t }; return nil } : topSongs
        let playlistsSlice = topPlaylists.isEmpty ? heroAndTop.compactMap { if case let .playlist(p) = $0 { return p }; return nil } : topPlaylists

        let topCardColumns = [GridItem(.adaptive(minimum: 220, maximum: 290), spacing: 10)]
        let songColumns = metrics.containerSize.width >= 680
            ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            : [GridItem(.flexible())]

        return VStack(alignment: .leading, spacing: 28) {
            if !topBento.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Top Results")
                        .font(.title3.weight(.bold))
                        .padding(.horizontal, 28)

                    LazyVGrid(columns: topCardColumns, spacing: 10) {
                        ForEach(topBento) { item in
                            macTopResultCard(for: item, songsQueue: songsSlice)
                        }
                    }
                    .padding(.horizontal, 28)
                }
            }

            if !artistsSlice.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    macSectionHeader("Artists", targetScope: .artists)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(artistsSlice.prefix(14)) { artist in
                                gridResultCard(for: .artist(artist))
                                    .frame(width: 134)
                            }
                        }
                        .padding(.horizontal, 28)
                    }
                }
            }

            if !albumsSlice.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    macSectionHeader("Albums", targetScope: .albums)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(albumsSlice.prefix(14)) { album in
                                gridResultCard(for: .album(album))
                                    .frame(width: 168)
                            }
                        }
                        .padding(.horizontal, 28)
                    }
                }
            }

            if !songsSlice.isEmpty {
                let previewSongs = Array(songsSlice.prefix(8))
                VStack(alignment: .leading, spacing: 10) {
                    macSectionHeader("Songs", targetScope: .songs)
                    LazyVGrid(columns: songColumns, spacing: 2) {
                        ForEach(Array(previewSongs.enumerated()), id: \.element.id) { index, track in
                            macSongRow(track: track, index: index, queue: songsSlice, compact: true)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            if !playlistsSlice.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    macSectionHeader("Playlists", targetScope: .playlists)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(playlistsSlice.prefix(14)) { playlist in
                                gridResultCard(for: .playlist(playlist))
                                    .frame(width: 168)
                            }
                        }
                        .padding(.horizontal, 28)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func macSectionHeader(_ title: String, targetScope: SearchCategory) -> some View {
        Button {
            withAnimation(uiSpring) {
                scope = targetScope
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tactile)
        .padding(.horizontal, 28)
    }

    @ViewBuilder
    private func macTopResultCard(for item: BrowseItem, songsQueue: [Track]) -> some View {
        let isHovered = hoveredTopResultID == item.id

        Group {
            switch item {
            case let .song(track):
                let isCurrent = playbackStore.currentTrack?.id == track.id
                Button {
                    let startIndex = songsQueue.firstIndex(of: track) ?? 0
                    playbackStore.play(
                        track: track,
                        fromQueue: songsQueue.isEmpty ? [track] : songsQueue,
                        startingAt: startIndex
                    )
                } label: {
                    macTopResultCardLabel(
                        title: track.title,
                        subtitle: "Song · \(track.artist)",
                        artworkURL: track.artworkURL,
                        isCircle: false,
                        isPlaying: isCurrent,
                        isTitleAccent: isCurrent
                    )
                }
                .buttonStyle(.tactile)
                .draggable(MusicDragItem.track(track))
                .contextMenu { TrackMenuItems(track: track) }

            case let .artist(artist):
                NavigationLink(value: artist) {
                    macTopResultCardLabel(
                        title: artist.name,
                        subtitle: "Artist",
                        artworkURL: artist.artworkURL,
                        isCircle: true
                    )
                }
                .buttonStyle(.tactile)
                .draggable(MusicDragItem.artist(artist))
                .contextMenu { ArtistMenuItems(artist: artist) }

            case let .album(album):
                NavigationLink(value: album) {
                    macTopResultCardLabel(
                        title: album.title,
                        subtitle: "Album · \(album.artist)",
                        artworkURL: album.artworkURL,
                        isCircle: false
                    )
                }
                .buttonStyle(.tactile)
                .draggable(MusicDragItem.album(album))
                .contextMenu { AlbumMenuItems(album: album) }

            case let .playlist(playlist):
                NavigationLink(value: playlist) {
                    macTopResultCardLabel(
                        title: playlist.title,
                        subtitle: playlist.author.map { "Playlist · \($0)" } ?? "Playlist",
                        artworkURL: playlist.artworkURL,
                        isCircle: false
                    )
                }
                .buttonStyle(.tactile)
                .draggable(MusicDragItem.playlist(playlist))
                .contextMenu { PlaylistMenuItems(playlist: playlist) }
            }
        }
        .overlay(alignment: .trailing) {
            if isHovered {
                Menu {
                    switch item {
                    case let .song(track): TrackMenuItems(track: track)
                    case let .album(album): AlbumMenuItems(album: album)
                    case let .artist(artist): ArtistMenuItems(artist: artist)
                    case let .playlist(playlist): PlaylistMenuItems(playlist: playlist)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 8)
            }
        }
        .background(
            Color.primary.opacity(isHovered ? 0.11 : 0.055),
            in: .rect(cornerRadius: 12)
        )
        .onHover { hovering in
            hoveredTopResultID = hovering ? item.id : (hoveredTopResultID == item.id ? nil : hoveredTopResultID)
        }
    }

    private func macTopResultCardLabel(
        title: String,
        subtitle: String,
        artworkURL: URL?,
        isCircle: Bool,
        isPlaying: Bool = false,
        isTitleAccent: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                thumbnail(url: artworkURL, isCircle: isCircle, size: 48)
                if isPlaying {
                    Color.black.opacity(0.42)
                        .frame(width: 48, height: 48)
                        .clipShape(.rect(cornerRadius: 8))
                    NowPlayingBarsIndicator(
                        isPlaying: playbackStore.isPlaying,
                        barColor: .white
                    )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isTitleAccent ? Color.accentColor : Color.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 18)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 12))
    }

    private var macGridResults: some View {
        LazyVGrid(columns: metrics.gridColumns, spacing: 22) {
            ForEach(results) { item in
                gridResultCard(for: item)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
    }
    #endif

    @ViewBuilder
    private func gridResultCard(for item: BrowseItem) -> some View {
        switch item {
        case let .album(album):
            NavigationLink(value: album) {
                VStack(alignment: .leading, spacing: 7) {
                    gridArtwork(url: album.artworkURL, isCircle: false)
                    Text(album.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(album.year.map { "\(album.artist) • \($0)" } ?? album.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.tactile)
            .draggable(MusicDragItem.album(album))
            .contextMenu {
                AlbumMenuItems(album: album)
            }

        case let .artist(artist):
            NavigationLink(value: artist) {
                VStack(alignment: .center, spacing: 7) {
                    gridArtwork(url: artist.artworkURL, isCircle: true)
                    Text(artist.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle = artist.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.tactile)
            .draggable(MusicDragItem.artist(artist))
            .contextMenu {
                ArtistMenuItems(artist: artist)
            }

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                VStack(alignment: .leading, spacing: 7) {
                    gridArtwork(url: playlist.artworkURL, isCircle: false)
                    Text(playlist.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let author = playlist.author, !author.isEmpty {
                        Text(author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.tactile)
            .draggable(MusicDragItem.playlist(playlist))
            .contextMenu {
                PlaylistMenuItems(playlist: playlist)
            }

        case .song:
            EmptyView()
        }
    }

    private func gridArtwork(url: URL?, isCircle: Bool) -> some View {
        let shape = isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10))
        return ArtworkTileView(url: url, cornerRadius: 10, isCircle: isCircle)
            .glassEffect(.clear, in: shape)
            .macHoverCard(isCircle: isCircle)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private func resultRow(
        for item: BrowseItem,
        showingType: Bool = false
    ) -> some View {
        switch item {
        case let .song(track):
            let isCurrent = playbackStore.currentTrack?.id == track.id
            let artworkSize: CGFloat = 48

            HStack(spacing: 12) {
                Button {
                    let songs = iosActiveResults.compactMap { entry -> Track? in
                        if case let .song(t) = entry { return t }
                        return nil
                    }
                    let startIndex = songs.firstIndex(of: track) ?? 0
                    playbackStore.play(track: track, fromQueue: songs, startingAt: startIndex)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            thumbnail(url: track.artworkURL, isCircle: false, size: artworkSize)
                            if isCurrent {
                                Color.black.opacity(0.42)
                                    .frame(width: artworkSize, height: artworkSize)
                                    .clipShape(.rect(cornerRadius: 8))
                                NowPlayingBarsIndicator(
                                    isPlaying: playbackStore.isPlaying,
                                    barColor: .white
                                )
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                                .lineLimit(1)
                            Text(
                                showingType
                                    ? "Song · \(track.artist)"
                                    : (track.album.map { "\(track.artist) • \($0)" } ?? track.artist)
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.tactile)
                .accessibilityLabel("\(track.title), \(track.artist)")
                .accessibilityHint("Plays this song and continues through search results")

                if metrics.isWide, let duration = track.duration, duration > 0 {
                    Text(formatDuration(duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }

                Menu {
                    TrackMenuItems(track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.tactile)
                .accessibilityLabel("More options for \(track.title)")
            }
            .draggable(MusicDragItem.track(track))
            .contextMenu {
                TrackMenuItems(track: track)
            }

        case let .album(album):
            NavigationLink(value: album) {
                HStack(spacing: 12) {
                    thumbnail(url: album.artworkURL, isCircle: false, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        Text(
                            showingType
                                ? "Album · \(album.artist)"
                                : (album.year.map { "\(album.artist) • \($0)" } ?? album.artist)
                        )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .draggable(MusicDragItem.album(album))
            .contextMenu {
                AlbumMenuItems(album: album)
            }

        case let .artist(artist):
            NavigationLink(value: artist) {
                HStack(spacing: 12) {
                    thumbnail(url: artist.artworkURL, isCircle: true, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if showingType {
                            Text("Artist")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if let subtitle = artist.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .draggable(MusicDragItem.artist(artist))
            .contextMenu {
                ArtistMenuItems(artist: artist)
            }

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                HStack(spacing: 12) {
                    thumbnail(url: playlist.artworkURL, isCircle: false, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if showingType {
                            Text(playlist.author.map { "Playlist · \($0)" } ?? "Playlist")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if let author = playlist.author, !author.isEmpty {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .draggable(MusicDragItem.playlist(playlist))
            .contextMenu {
                PlaylistMenuItems(playlist: playlist)
            }
        }
    }

    @ViewBuilder
    private func thumbnail(url: URL?, isCircle: Bool, size: CGFloat = 48) -> some View {
        ArtworkTileView(url: url, cornerRadius: 8, isCircle: isCircle)
            .frame(width: size, height: size)
    }

    private var recentSearches: [String] {
        guard let data = recentSearchesData.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }

    private func recordRecentSearch(_ term: String) {
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        updated.insert(term, at: 0)
        if updated.count > 10 {
            updated = Array(updated.prefix(10))
        }
        if let encoded = try? JSONEncoder().encode(updated),
           let string = String(data: encoded, encoding: .utf8) {
            recentSearchesData = string
        }
    }

    private func clearRecentSearches() {
        recentSearchesData = "[]"
    }

    private func updateSuggestions(for newQuery: String) {
        suggestionTask?.cancel()
        let trimmed = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            suggestions = []
            featuredResult = nil
            results = []
            topArtists = []
            topAlbums = []
            topSongs = []
            topPlaylists = []
            searchError = nil
            submittedQuery = ""
            return
        }
        guard trimmed != submittedQuery else {
            suggestions = []
            return
        }

        suggestionTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            let fetched = try? await playbackStore.backend.fetchSearchSuggestions(query: trimmed)
            guard !Task.isCancelled else { return }
            suggestions = Array((fetched ?? []).prefix(8))
        }
    }

    private func submitSearchTerm(_ term: String) {
        query = term
        suggestions = []
        runSearch()
    }

    private func runSearchIfNonEmpty() {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            runSearch()
        }
    }

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            featuredResult = nil
            results = []
            topArtists = []
            topAlbums = []
            topSongs = []
            topPlaylists = []
            searchError = nil
            submittedQuery = ""
            suggestions = []
            return
        }

        suggestionTask?.cancel()
        suggestions = []
        submittedQuery = trimmed
        recordRecentSearch(trimmed)

        searchTask?.cancel()
        isSearching = true
        searchError = nil
        featuredResult = nil
        results = []
        topArtists = []
        topAlbums = []
        topSongs = []
        topPlaylists = []
        let activeCategory = scope
        let tracksOnly = audioTracksOnly

        searchTask = Task {
            do {
                if activeCategory == .topResults {
                    async let topTask = playbackStore.backend.searchTopResults(query: trimmed)
                    async let artistsTask = try? playbackStore.backend.search(query: trimmed, scope: .artists, audioTracksOnly: false)
                    async let albumsTask = try? playbackStore.backend.search(query: trimmed, scope: .albums, audioTracksOnly: false)
                    async let songsTask = try? playbackStore.backend.search(query: trimmed, scope: .songs, audioTracksOnly: tracksOnly)
                    async let playlistsTask = try? playbackStore.backend.search(query: trimmed, scope: .playlists, audioTracksOnly: false)

                    let topResults = try await topTask
                    let (fetchedArtists, fetchedAlbums, fetchedSongs, fetchedPlaylists) = await (artistsTask, albumsTask, songsTask, playlistsTask)
                    guard !Task.isCancelled else { return }

                    let allTopItems = uniqueItems(([topResults.featuredResult].compactMap { $0 }) + topResults.items)
                    let topOnlySongs = allTopItems.compactMap { item -> Track? in
                        guard case let .song(track) = item, track.contentKind != .ugc else { return nil }
                        return track
                    }
                    let scopedSongs = (fetchedSongs ?? []).compactMap { item -> Track? in
                        if case let .song(track) = item { return track }
                        return nil
                    }
                    let topOnlyArtists = allTopItems.compactMap { item -> ArtistSummary? in
                        if case let .artist(artist) = item { return artist }
                        return nil
                    }
                    let scopedArtists = (fetchedArtists ?? []).compactMap { item -> ArtistSummary? in
                        if case let .artist(artist) = item { return artist }
                        return nil
                    }
                    let topOnlyAlbums = allTopItems.compactMap { item -> AlbumSummary? in
                        if case let .album(album) = item { return album }
                        return nil
                    }
                    let scopedAlbums = (fetchedAlbums ?? []).compactMap { item -> AlbumSummary? in
                        if case let .album(album) = item { return album }
                        return nil
                    }
                    let topOnlyPlaylists = allTopItems.compactMap { item -> PlaylistSummary? in
                        if case let .playlist(playlist) = item { return playlist }
                        return nil
                    }
                    let scopedPlaylists = (fetchedPlaylists ?? []).compactMap { item -> PlaylistSummary? in
                        if case let .playlist(playlist) = item { return playlist }
                        return nil
                    }

                    featuredResult = topResults.featuredResult
                    results = topResults.items
                    topArtists = mergeUnique(topOnlyArtists, scopedArtists, id: \.id)
                    topAlbums = mergeUnique(topOnlyAlbums, scopedAlbums, id: \.id)
                    topSongs = mergeTracks(topSongs: topOnlySongs, scopedSongs: scopedSongs)
                    topPlaylists = mergeUnique(topOnlyPlaylists, scopedPlaylists, id: \.id)
                    isSearching = false
                } else if activeCategory == .songs {
                    async let scopedTask = playbackStore.backend.search(
                        query: trimmed,
                        scope: .songs,
                        audioTracksOnly: tracksOnly
                    )
                    async let topTask = try? playbackStore.backend.searchTopResults(query: trimmed)

                    let scopedItems = try await scopedTask
                    let topResults = await topTask
                    guard !Task.isCancelled else { return }

                    let allTopItems = ([topResults?.featuredResult].compactMap { $0 }) + (topResults?.items ?? [])
                    let topOnlySongs = allTopItems.compactMap { item -> Track? in
                        guard case let .song(track) = item,
                              !tracksOnly || track.contentKind != .ugc else {
                            return nil
                        }
                        return track
                    }
                    let scopedTracks = scopedItems.compactMap { item -> Track? in
                        if case let .song(track) = item { return track }
                        return nil
                    }
                    let merged = mergeTracks(topSongs: topOnlySongs, scopedSongs: scopedTracks)
                    featuredResult = nil
                    results = merged.map { .song($0) }
                    isSearching = false
                } else if let backendScope = activeCategory.backendScope {
                    let fetched = try await playbackStore.backend.search(
                        query: trimmed,
                        scope: backendScope,
                        audioTracksOnly: tracksOnly
                    )
                    guard !Task.isCancelled else { return }
                    featuredResult = nil
                    results = fetched
                    isSearching = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                searchError = error.localizedDescription
                isSearching = false
            }
        }
    }

    private var iosActiveResults: [BrowseItem] {
        scope == .topResults ? iosTopResultsItems : results
    }

    private var iosTopResultsItems: [BrowseItem] {
        var seenIDs = Set<String>()
        var output: [BrowseItem] = []

        func appendIfNew(_ item: BrowseItem) {
            if seenIDs.insert(item.id).inserted {
                output.append(item)
            }
        }

        if let featuredResult {
            appendIfNew(featuredResult)
        }
        for item in results {
            appendIfNew(item)
        }

        let songTail = topSongs.map { BrowseItem.song($0) }.filter { !seenIDs.contains($0.id) }
        let albumTail = topAlbums.map { BrowseItem.album($0) }.filter { !seenIDs.contains($0.id) }
        let playlistTail = topPlaylists.map { BrowseItem.playlist($0) }.filter { !seenIDs.contains($0.id) }
        let artistTail = topArtists.map { BrowseItem.artist($0) }.filter { !seenIDs.contains($0.id) }

        var songIdx = 0
        var albumIdx = 0
        var playlistIdx = 0
        var artistIdx = 0

        while songIdx < songTail.count || albumIdx < albumTail.count || playlistIdx < playlistTail.count || artistIdx < artistTail.count {
            for _ in 0..<3 where songIdx < songTail.count {
                appendIfNew(songTail[songIdx])
                songIdx += 1
            }
            if albumIdx < albumTail.count {
                appendIfNew(albumTail[albumIdx])
                albumIdx += 1
            }
            if playlistIdx < playlistTail.count {
                appendIfNew(playlistTail[playlistIdx])
                playlistIdx += 1
            }
            if artistIdx < artistTail.count {
                appendIfNew(artistTail[artistIdx])
                artistIdx += 1
            }
        }

        return output
    }

    private func uniqueItems(_ items: [BrowseItem]) -> [BrowseItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private func mergeUnique<T>(_ primary: [T], _ secondary: [T], id: (T) -> String) -> [T] {
        var seen = Set<String>()
        var output: [T] = []
        for item in primary + secondary where seen.insert(id(item)).inserted {
            output.append(item)
        }
        return output
    }

    private func mergeTracks(topSongs: [Track], scopedSongs: [Track]) -> [Track] {
        var indexByID: [String: Int] = [:]
        var seenKeys = Set<String>()
        var output: [Track] = []

        func normalizedKey(for track: Track) -> String {
            "\(track.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        }

        func hasKnownArtist(_ artist: String) -> Bool {
            let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed != "Unknown Artist"
        }

        for track in topSongs + scopedSongs {
            if let existingIndex = indexByID[track.id] {
                let existing = output[existingIndex]
                let mergedArtist = (!hasKnownArtist(existing.artist) && hasKnownArtist(track.artist))
                    ? track.artist
                    : existing.artist
                let upgraded = Track(
                    id: existing.id,
                    title: existing.title,
                    artist: mergedArtist,
                    album: existing.album ?? track.album,
                    duration: existing.duration ?? track.duration,
                    artworkURL: existing.artworkURL ?? track.artworkURL,
                    artistID: existing.artistID ?? track.artistID,
                    albumID: existing.albumID ?? track.albumID,
                    radioPlaylistID: existing.radioPlaylistID ?? track.radioPlaylistID,
                    isAudioTrack: existing.isAudioTrack ?? track.isAudioTrack,
                    contentKind: existing.contentKind ?? track.contentKind
                )
                output[existingIndex] = upgraded
                seenKeys.insert(normalizedKey(for: upgraded))
                continue
            }

            let normKey = normalizedKey(for: track)
            guard seenKeys.insert(normKey).inserted else { continue }
            indexByID[track.id] = output.count
            output.append(track)
        }
        return output
    }
}
