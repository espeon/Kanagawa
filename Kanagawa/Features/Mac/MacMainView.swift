#if os(macOS)
import AppKit
import KanagawaCore
import KanagawaDesign
import SwiftData
import SwiftUI

enum MacSidebarDestination: Hashable {
    case search
    case listenNow
    case explore
    case recentlyAdded
    case category(CollectionCategory)
    case playlist(PlaylistSummary)
    case artist(ArtistSummary)
    case album(AlbumSummary)
}

struct MacMainView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(LyricsTranslationStore.self) private var translationStore
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false
    @State private var targetedSidebarDropKey: String?

    @Query(sort: \SavedPlaylistEntity.savedAt, order: .reverse)
    private var savedPlaylists: [SavedPlaylistEntity]

    @State private var selection: MacSidebarDestination? = .listenNow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var inspectorMode: MacInspectorMode? = .lyrics
    @State private var isSettingsPresented = false
    @State private var enteredNativeFullScreenForPlayer = false
    @State private var preFullScreenFrame: NSRect?
    @State private var pillNavigationTask: Task<Void, Never>?
    @State private var isResolvingPillLink = false
    @State private var isLanguagePopoverPresented = false
    @State private var suppressNextTranslateTap = false

    private var activeDestination: MacSidebarDestination {
        selection ?? .listenNow
    }

    private var dynamicMinWidth: CGFloat {
        let sidebarMin: CGFloat = columnVisibility == .detailOnly ? 0 : 200
        let inspectorMin: CGFloat = inspectorMode != nil ? 280 : 0
        let detailMin: CGFloat = 480
        return sidebarMin + inspectorMin + detailMin
    }

    private var inspectorPresentedBinding: Binding<Bool> {
        Binding(
            get: { inspectorMode != nil },
            set: { isPresented in
                if !isPresented {
                    inspectorMode = nil
                } else if inspectorMode == nil {
                    inspectorMode = .lyrics
                }
            }
        )
    }

    var body: some View {
        ZStack {
            if playbackStore.isNowPlayingPresented {
                NowPlayingSheet(onDismiss: {
                    playbackStore.isNowPlayingPresented = false
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarContent
                } detail: {
                    detailContent
                        .frame(minWidth: 480)
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .inspector(isPresented: inspectorPresentedBinding) {
                    inspectorContent
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
                }
                .overlay(alignment: .bottom) {
                    MacPlayerBarView(
                        inspectorMode: $inspectorMode,
                        isResolvingLink: isResolvingPillLink,
                        onOpenArtist: { openArtist(for: $0) },
                        onOpenAlbum: { openAlbum(for: $0) }
                    )
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)
                }
                .frame(minWidth: dynamicMinWidth, minHeight: 540)
            }
        }
        .onChange(of: playbackStore.isNowPlayingPresented) { _, presented in
            let window = NSApp.keyWindow ?? NSApp.mainWindow
            if presented {
                if playbackStore.activeNowPlayingMode == .artwork {
                    playbackStore.activeNowPlayingMode = .lyrics
                }
                window?.toolbar?.isVisible = false
                if let window, !window.styleMask.contains(.fullScreen) {
                    preFullScreenFrame = window.frame
                    enteredNativeFullScreenForPlayer = true
                    window.toggleFullScreen(nil)
                }
            } else {
                window?.toolbar?.isVisible = true
                if enteredNativeFullScreenForPlayer {
                    enteredNativeFullScreenForPlayer = false
                    if let window, window.styleMask.contains(.fullScreen) {
                        window.toggleFullScreen(nil)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            guard enteredNativeFullScreenForPlayer, playbackStore.isNowPlayingPresented else {
                return
            }
            enteredNativeFullScreenForPlayer = false
            (NSApp.keyWindow ?? NSApp.mainWindow)?.toolbar?.isVisible = true
            playbackStore.isNowPlayingPresented = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { notification in
            guard let saved = preFullScreenFrame else { return }
            preFullScreenFrame = nil
            let targetWindow = (notification.object as? NSWindow) ?? NSApp.keyWindow ?? NSApp.mainWindow
            DispatchQueue.main.async {
                targetWindow?.setFrame(saved, display: true, animate: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kanagawa.focusSearch"))) { _ in
            if playbackStore.isNowPlayingPresented {
                playbackStore.isNowPlayingPresented = false
            }
            selection = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kanagawa.openDJInspector"))) { _ in
            guard developerModeEnabled else { return }
            if playbackStore.isNowPlayingPresented {
                playbackStore.activeNowPlayingMode = .dj
            } else {
                withAnimation(.snappy(duration: 0.2)) {
                    inspectorMode = .dj
                }
            }
        }
        .onChange(of: developerModeEnabled) { _, enabled in
            if !enabled && inspectorMode == .dj {
                inspectorMode = nil
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView()
        }
    }

    private var sidebarContent: some View {
        List(selection: $selection) {
            Section {
                Label("Search", systemImage: "magnifyingglass")
                    .tag(MacSidebarDestination.search)
                Label("Listen Now", systemImage: "play.circle")
                    .tag(MacSidebarDestination.listenNow)
                Label("Explore", systemImage: "square.grid.2x2")
                    .tag(MacSidebarDestination.explore)
            }

            Section("Library") {
                Label("Recently Added", systemImage: "clock")
                    .tag(MacSidebarDestination.recentlyAdded)
                Label("Albums", systemImage: "opticaldisc")
                    .tag(MacSidebarDestination.category(.albums))
                    .musicDropBorder(targetedSidebarDropKey == "albums", cornerRadius: 6)
                    .dropDestination(for: MusicDragItem.self) { items, _ in
                        libraryStore.saveDroppedItems(items, category: .albums, playbackStore: playbackStore)
                    } isTargeted: { targeted in
                        targetedSidebarDropKey = targeted ? "albums" : (targetedSidebarDropKey == "albums" ? nil : targetedSidebarDropKey)
                    }
                Label("Artists", systemImage: "music.mic")
                    .tag(MacSidebarDestination.category(.artists))
                    .musicDropBorder(targetedSidebarDropKey == "artists", cornerRadius: 6)
                    .dropDestination(for: MusicDragItem.self) { items, _ in
                        libraryStore.saveDroppedItems(items, category: .artists, playbackStore: playbackStore)
                    } isTargeted: { targeted in
                        targetedSidebarDropKey = targeted ? "artists" : (targetedSidebarDropKey == "artists" ? nil : targetedSidebarDropKey)
                    }
                Label("Tracks", systemImage: "music.note")
                    .tag(MacSidebarDestination.category(.tracks))
                    .musicDropBorder(targetedSidebarDropKey == "tracks", cornerRadius: 6)
                    .dropDestination(for: MusicDragItem.self) { items, _ in
                        libraryStore.saveDroppedItems(items, category: .tracks, playbackStore: playbackStore)
                    } isTargeted: { targeted in
                        targetedSidebarDropKey = targeted ? "tracks" : (targetedSidebarDropKey == "tracks" ? nil : targetedSidebarDropKey)
                    }
                Label("Downloads", systemImage: "arrow.down.circle")
                    .tag(MacSidebarDestination.category(.downloads))
                    .musicDropBorder(targetedSidebarDropKey == "downloads", cornerRadius: 6)
                    .dropDestination(for: MusicDragItem.self) { items, _ in
                        downloadStore.downloadDroppedItems(items, playbackStore: playbackStore)
                    } isTargeted: { targeted in
                        targetedSidebarDropKey = targeted ? "downloads" : (targetedSidebarDropKey == "downloads" ? nil : targetedSidebarDropKey)
                    }
                Label("History", systemImage: "clock.arrow.circlepath")
                    .tag(MacSidebarDestination.category(.history))
            }

            Section("Playlists") {
                Label("All Playlists", systemImage: "music.note.list")
                    .tag(MacSidebarDestination.category(.playlists))
                    .musicDropBorder(targetedSidebarDropKey == "playlists", cornerRadius: 6)
                    .dropDestination(for: MusicDragItem.self) { items, _ in
                        libraryStore.saveDroppedItems(items, category: .playlists, playbackStore: playbackStore)
                    } isTargeted: { targeted in
                        targetedSidebarDropKey = targeted ? "playlists" : (targetedSidebarDropKey == "playlists" ? nil : targetedSidebarDropKey)
                    }

                ForEach(savedPlaylists, id: \.browseID) { entity in
                    let summary = entity.asSummary
                    let dropKey = "playlist:\(entity.browseID)"
                    Label(entity.title, systemImage: "music.note.list")
                        .lineLimit(1)
                        .tag(MacSidebarDestination.playlist(summary))
                        .musicDropBorder(targetedSidebarDropKey == dropKey, cornerRadius: 6)
                        .dropDestination(for: MusicDragItem.self) { items, _ in
                            libraryStore.addDroppedItems(items, toPlaylist: summary, playbackStore: playbackStore)
                        } isTargeted: { targeted in
                            targetedSidebarDropKey = targeted ? dropKey : (targetedSidebarDropKey == dropKey ? nil : targetedSidebarDropKey)
                        }
                        .draggable(MusicDragItem.playlist(summary))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        .safeAreaInset(edge: .bottom) {
            Button {
                isSettingsPresented = true
            } label: {
                HStack(spacing: 10) {
                    if let avatarURL = playbackStore.account?.avatarURL {
                        AsyncImage(url: avatarURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 26, height: 26)
                        .clipShape(.circle)
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                    }

                    Text(playbackStore.account?.name ?? "Settings")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.bar)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch activeDestination {
        case .search:
            SearchView()
        case .listenNow:
            ListenNowView()
        case .explore:
            ExploreView()
        case .recentlyAdded:
            LibraryView()
        case let .category(category):
            NavigationStack {
                CollectionDetailListView(category: category)
                    .withBrowseDestinations()
            }
            .id(category)
        case let .playlist(summary):
            NavigationStack {
                AlbumDetailView(playlist: summary)
                    .withBrowseDestinations()
            }
            .id(summary.id)
        case let .artist(summary):
            NavigationStack {
                ArtistDetailView(summary: summary)
                    .withBrowseDestinations()
            }
            .id(summary.id)
        case let .album(summary):
            NavigationStack {
                AlbumDetailView(summary: summary)
                    .withBrowseDestinations()
            }
            .id(summary.id)
        }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        switch inspectorMode ?? .lyrics {
        case .lyrics:
            lyricsInspector
        case .queue:
            QueueView()
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 76)
        case .dj:
            DJView()
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 76)
        }
    }

    @ViewBuilder
    private var lyricsInspector: some View {
        if playbackStore.playbackState.currentTrack == nil {
            Text("Play a song to see lyrics here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if playbackStore.isLoadingLyrics {
            ProgressView("Loading Lyrics…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result = playbackStore.lyricsResult {
            let trackID = playbackStore.currentTrack?.id ?? ""
            ZStack(alignment: .topTrailing) {
                Group {
                    if result.isSynced {
                        KaraokeLyricsView(
                            lines: result.lines,
                            currentTime: playbackStore.playbackState.position,
                            isPlaying: playbackStore.playbackState.isPlaying,
                            attributionText: result.source.attributionText,
                            translations: translationStore.syncedTranslations(for: trackID),
                            onTapLine: { line in
                                playbackStore.seek(to: line.startTime)
                            }
                        )
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 16) {
                                Text(result.plainText)
                                    .font(.title2.weight(.bold))
                                    .lineSpacing(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                if let translatedPlain = translationStore.plainTranslation(for: trackID),
                                   !translatedPlain.isEmpty {
                                    Divider()
                                    Text(translatedPlain)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineSpacing(6)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                if let error = translationStore.lastErrorMessage, translationStore.config.isEnabled {
                                    Text(error)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }

                                Text(result.source.attributionText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 20)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 76)

                Button {
                    if suppressNextTranslateTap {
                        suppressNextTranslateTap = false
                        return
                    }
                    translationStore.toggleEnabled()
                } label: {
                    HStack(spacing: 3.5) {
                        if translationStore.isTranslating {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "translate")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        Text(translationStore.config.isEnabled ? "Translated" : "Translate")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .foregroundStyle(translationStore.config.isEnabled ? Color.accentColor : .secondary)
                    .glassEffect(.regular, in: .capsule)
                    .opacity(translationStore.config.isEnabled ? 0.72 : 0.56)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.4)
                        .onEnded { _ in
                            suppressNextTranslateTap = true
                            isLanguagePopoverPresented = true
                        }
                )
                .popover(isPresented: $isLanguagePopoverPresented, arrowEdge: .top) {
                    macLanguagePopoverContent
                }
                .contextMenu {
                    Section("Target Language") {
                        ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                            Button {
                                translationStore.selectTargetLanguage(lang.code)
                            } label: {
                                if lang.code == translationStore.config.targetLanguageCode {
                                    Label(lang.label, systemImage: "checkmark")
                                } else {
                                    Text(lang.label)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.trailing, 18)
                .help("Click to toggle translation · Hold or right-click to choose language")
            }
        } else {
            Text("No lyrics available for this track.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var macLanguagePopoverContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Target Language")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                    Button {
                        translationStore.selectTargetLanguage(lang.code)
                        isLanguagePopoverPresented = false
                    } label: {
                        HStack {
                            Text(lang.label)
                            Spacer()
                            if lang.code == translationStore.config.targetLanguageCode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .frame(width: 210)
        .frame(maxHeight: 280)
    }

    private func openArtist(for track: Track) {
        pillNavigationTask?.cancel()
        if let id = track.artistID, !id.isEmpty {
            selection = .artist(ArtistSummary(id: id, name: track.artist))
            return
        }
        guard !track.artist.isEmpty, track.artist != "Unknown Artist" else { return }

        let artistName = track.artist
        pillNavigationTask = Task {
            isResolvingPillLink = true
            defer { isResolvingPillLink = false }
            let results = try? await playbackStore.backend.search(
                query: artistName,
                scope: .artists,
                audioTracksOnly: false
            )
            guard !Task.isCancelled else { return }
            let artists = (results ?? []).compactMap { item -> ArtistSummary? in
                if case let .artist(summary) = item { return summary }
                return nil
            }
            if let match = artists.first(where: { $0.name.caseInsensitiveCompare(artistName) == .orderedSame })
                ?? artists.first {
                selection = .artist(match)
            }
        }
    }

    private func openAlbum(for track: Track) {
        pillNavigationTask?.cancel()
        if let id = track.albumID, !id.isEmpty {
            selection = .album(
                AlbumSummary(
                    id: id,
                    title: track.album ?? track.title,
                    artist: track.artist,
                    artworkURL: track.artworkURL
                )
            )
            return
        }
        guard let album = track.album, !album.isEmpty else { return }

        let artistName = track.artist
        pillNavigationTask = Task {
            isResolvingPillLink = true
            defer { isResolvingPillLink = false }
            let results = try? await playbackStore.backend.search(
                query: "\(album) \(artistName)",
                scope: .albums,
                audioTracksOnly: false
            )
            guard !Task.isCancelled else { return }
            let albums = (results ?? []).compactMap { item -> AlbumSummary? in
                if case let .album(summary) = item { return summary }
                return nil
            }
            if let match = albums.first(where: { $0.title.caseInsensitiveCompare(album) == .orderedSame })
                ?? albums.first {
                selection = .album(match)
            }
        }
    }
}
#endif
