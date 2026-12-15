import KanagawaCore
import KanagawaDesign
import SwiftUI

struct SearchView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore

    @AppStorage("kanagawa.recentSearches") private var recentSearchesData = "[]"

    var navigationPath: Binding<NavigationPath>? = nil

    @State private var fallbackPath = NavigationPath()
    @State private var query = ""
    @State private var scope: SearchScope = .songs
    @State private var audioTracksOnly = true
    @State private var results: [BrowseItem] = []
    @State private var suggestions: [String] = []
    @State private var submittedQuery = ""
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var suggestionTask: Task<Void, Never>?
    @State private var hoveredSongID: String?

    var body: some View {
        NavigationStack(path: navigationPath ?? $fallbackPath) {
            #if os(macOS)
            macDesktopBody
                .navigationTitle("")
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
            #else
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            List {
                Section {
                    Picker("Scope", selection: $scope) {
                        ForEach(SearchScope.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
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

                ForEach(results) { item in
                    resultRow(for: item)
                }
            }
            .listStyle(.plain)
            .overlay {
                if results.isEmpty && !isSearching && searchError == nil
                    && (trimmedQuery.isEmpty ? recentSearches.isEmpty : suggestions.isEmpty) {
                    ContentUnavailableView.search(text: query)
                }
            }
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

    #if os(macOS)
    private var macDesktopBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 20) {
                        Text("Search")
                            .font(.largeTitle.weight(.bold))
                            .tracking(-0.6)

                        Spacer()

                        Picker("Scope", selection: $scope) {
                            ForEach(SearchScope.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 380)
                    }

                    Divider()
                }
                .padding(.horizontal, 28)
                .padding(.top, 12)

                if let searchError {
                    Text(searchError)
                        .foregroundStyle(.red)
                        .font(.footnote)
                        .padding(.horizontal, 28)
                }

                let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

                if !trimmedQuery.isEmpty && trimmedQuery != submittedQuery && !suggestions.isEmpty {
                    macSuggestionsSection
                }

                if isSearching {
                    ProgressView("Searching…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if results.isEmpty && searchError == nil {
                    if trimmedQuery.isEmpty && !recentSearches.isEmpty {
                        macRecentSearchesSection
                    } else if suggestions.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .frame(maxWidth: .infinity, minHeight: 280)
                    }
                } else if scope == .songs {
                    macSongResultsList
                } else {
                    macGridResults
                }
            }
            .padding(.bottom, 110)
        }
    }

    private var macSuggestionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Suggestions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 2) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        submitSearchTerm(suggestion)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(suggestion)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 8))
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
                    Button {
                        submitSearchTerm(term)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                            Text(term)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 8))
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
    }

    private var macSongResultsList: some View {
        LazyVStack(spacing: 2) {
            ForEach(results) { item in
                if case let .song(track) = item {
                    let isHovered = hoveredSongID == track.id
                    let isCurrent = playbackStore.currentTrack?.id == track.id
                    let isSaved = libraryStore.isTrackSaved(track.id)
                    let isDownloaded = downloadStore.isDownloaded(track.id)

                    HStack(spacing: 12) {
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
                        .frame(width: 44, height: 44)
                        .clipShape(.rect(cornerRadius: 7))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                                .lineLimit(1)
                            Text(track.album.map { "\(track.artist) • \($0)" } ?? track.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 12)

                        if let duration = track.duration, duration > 0 {
                            Text(formatDuration(duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                            playbackStore.enqueueNext(track)
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.tactile)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        isHovered ? Color.primary.opacity(0.06) : Color.clear,
                        in: .rect(cornerRadius: 8)
                    )
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredSongID = hovering ? track.id : (hoveredSongID == track.id ? nil : hoveredSongID)
                    }
                    .onTapGesture {
                        playbackStore.play(track: track)
                    }
                    .contextMenu {
                        let isDisliked = libraryStore.isTrackDisliked(track.id)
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
                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                            playbackStore.enqueueNext(track)
                        }
                        AddToPlaylistMenu(track: track)
                        Button(
                            isDownloaded ? "Remove Download" : "Download",
                            systemImage: isDownloaded ? "trash" : "arrow.down.circle"
                        ) {
                            if isDownloaded {
                                downloadStore.removeDownload(trackID: track.id)
                            } else {
                                downloadStore.download(track: track)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var macGridResults: some View {
        let columns = [GridItem(.adaptive(minimum: 168, maximum: 210), spacing: 20)]

        return LazyVGrid(columns: columns, spacing: 22) {
            ForEach(results) { item in
                macGridCard(for: item)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func macGridCard(for item: BrowseItem) -> some View {
        switch item {
        case let .album(album):
            NavigationLink(value: album) {
                VStack(alignment: .leading, spacing: 7) {
                    macGridArtwork(url: album.artworkURL, isCircle: false)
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

        case let .artist(artist):
            let isArtistSaved = libraryStore.isArtistSaved(artist.id)
            NavigationLink(value: artist) {
                VStack(alignment: .center, spacing: 7) {
                    macGridArtwork(url: artist.artworkURL, isCircle: true)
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
            .contextMenu {
                Button(
                    isArtistSaved ? "Remove Artist from Library" : "Like Artist",
                    systemImage: isArtistSaved ? "heart.fill" : "heart"
                ) {
                    libraryStore.toggleSaveArtist(artist)
                }
            }

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                VStack(alignment: .leading, spacing: 7) {
                    macGridArtwork(url: playlist.artworkURL, isCircle: false)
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

        case .song:
            EmptyView()
        }
    }

    private func macGridArtwork(url: URL?, isCircle: Bool) -> some View {
        AsyncImage(url: url) { phase in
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
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    #endif

    @ViewBuilder
    private func resultRow(for item: BrowseItem) -> some View {
        switch item {
        case let .song(track):
            let isCurrent = playbackStore.currentTrack?.id == track.id
            let isSaved = libraryStore.isTrackSaved(track.id)
            let isDownloaded = downloadStore.isDownloaded(track.id)

            HStack(spacing: 12) {
                ZStack {
                    thumbnail(url: track.artworkURL, isCircle: false)
                    if isCurrent {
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
                    Text(track.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                        .lineLimit(1)
                    Text(track.album.map { "\(track.artist) • \($0)" } ?? track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    playbackStore.enqueueNext(track)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.tactile)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                let songs = results.compactMap { entry -> Track? in
                    if case let .song(t) = entry { return t }
                    return nil
                }
                let startIndex = songs.firstIndex(of: track) ?? 0
                playbackStore.play(track: track, fromQueue: songs, startingAt: startIndex)
            }
            .contextMenu {
                let isDisliked = libraryStore.isTrackDisliked(track.id)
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
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    playbackStore.enqueueNext(track)
                }
                AddToPlaylistMenu(track: track)
                Button(
                    isDownloaded ? "Remove Download" : "Download",
                    systemImage: isDownloaded ? "trash" : "arrow.down.circle"
                ) {
                    if isDownloaded {
                        downloadStore.removeDownload(trackID: track.id)
                    } else {
                        downloadStore.download(track: track)
                    }
                }
            }

        case let .album(album):
            NavigationLink(value: album) {
                HStack(spacing: 12) {
                    thumbnail(url: album.artworkURL, isCircle: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        Text(album.year.map { "\(album.artist) • \($0)" } ?? album.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

        case let .artist(artist):
            let isArtistSaved = libraryStore.isArtistSaved(artist.id)
            NavigationLink(value: artist) {
                HStack(spacing: 12) {
                    thumbnail(url: artist.artworkURL, isCircle: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if let subtitle = artist.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .contextMenu {
                Button(
                    isArtistSaved ? "Remove Artist from Library" : "Like Artist",
                    systemImage: isArtistSaved ? "heart.fill" : "heart"
                ) {
                    libraryStore.toggleSaveArtist(artist)
                }
            }

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                HStack(spacing: 12) {
                    thumbnail(url: playlist.artworkURL, isCircle: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        if let author = playlist.author, !author.isEmpty {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func thumbnail(url: URL?, isCircle: Bool) -> some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))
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
            results = []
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
            results = []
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
        let activeScope = scope
        let tracksOnly = audioTracksOnly

        searchTask = Task {
            do {
                let fetched = try await playbackStore.backend.search(
                    query: trimmed,
                    scope: activeScope,
                    audioTracksOnly: tracksOnly
                )
                guard !Task.isCancelled else { return }
                results = fetched
                isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                searchError = error.localizedDescription
                isSearching = false
            }
        }
    }
}
