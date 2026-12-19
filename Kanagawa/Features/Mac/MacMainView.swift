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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false

    private var uiSpring: Animation {
        reduceMotion ? .easeInOut(duration: 0.16) : KanagawaSprings.state
    }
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
    @State private var isHoveringSettingsFooter = false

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
                NowPlayingSheet(
                    onDismiss: {
                        playbackStore.isNowPlayingPresented = false
                    },
                    onOpenArtist: { track in
                        playbackStore.isNowPlayingPresented = false
                        openArtist(for: track)
                    },
                    onOpenAlbum: { track in
                        playbackStore.isNowPlayingPresented = false
                        openAlbum(for: track)
                    }
                )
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
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kanagawa.navigateDestination"))) { notification in
            guard let target = notification.object as? String else { return }
            if playbackStore.isNowPlayingPresented {
                playbackStore.isNowPlayingPresented = false
            }
            switch target {
            case "listenNow": selection = .listenNow
            case "explore": selection = .explore
            case "recentlyAdded": selection = .recentlyAdded
            case "search": selection = .search
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kanagawa.toggleInspector"))) { notification in
            guard let modeName = notification.object as? String else { return }
            if modeName == "dj" && !developerModeEnabled { return }

            if playbackStore.isNowPlayingPresented {
                withAnimation(uiSpring) {
                    switch modeName {
                    case "lyrics":
                        playbackStore.isDJPagePresented = false
                        playbackStore.activeNowPlayingMode = playbackStore.activeNowPlayingMode == .lyrics ? .artwork : .lyrics
                    case "queue":
                        playbackStore.isDJPagePresented = false
                        playbackStore.activeNowPlayingMode = playbackStore.activeNowPlayingMode == .queue ? .artwork : .queue
                    case "dj":
                        playbackStore.isDJPagePresented.toggle()
                    default:
                        break
                    }
                }
                return
            }

            let targetMode: MacInspectorMode? = switch modeName {
            case "lyrics": .lyrics
            case "queue": .queue
            case "dj": .dj
            default: nil
            }
            guard let targetMode else { return }
            withAnimation(uiSpring) {
                inspectorMode = inspectorMode == targetMode ? nil : targetMode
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
                    .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "albums") { items in
                        libraryStore.saveDroppedItems(items, category: .albums, playbackStore: playbackStore)
                    })
                Label("Artists", systemImage: "music.mic")
                    .tag(MacSidebarDestination.category(.artists))
                    .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "artists") { items in
                        libraryStore.saveDroppedItems(items, category: .artists, playbackStore: playbackStore)
                    })
                Label("Tracks", systemImage: "music.note")
                    .tag(MacSidebarDestination.category(.tracks))
                    .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "tracks") { items in
                        libraryStore.saveDroppedItems(items, category: .tracks, playbackStore: playbackStore)
                    })
                Label("Downloads", systemImage: "arrow.down.circle")
                    .tag(MacSidebarDestination.category(.downloads))
                    .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "downloads") { items in
                        downloadStore.downloadDroppedItems(items, playbackStore: playbackStore)
                    })
                Label("History", systemImage: "clock.arrow.circlepath")
                    .tag(MacSidebarDestination.category(.history))
            }

            Section("Playlists") {
                Label("All Playlists", systemImage: "music.note.list")
                    .tag(MacSidebarDestination.category(.playlists))
                    .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "playlists") { items in
                        libraryStore.saveDroppedItems(items, category: .playlists, playbackStore: playbackStore)
                    })

                ForEach(savedPlaylists, id: \.browseID) { entity in
                    let summary = entity.asSummary
                    Label(entity.title, systemImage: "music.note.list")
                        .lineLimit(1)
                        .tag(MacSidebarDestination.playlist(summary))
                        .modifier(SidebarDropModifier(targetKey: $targetedSidebarDropKey, key: "playlist:\(entity.browseID)") { items in
                            libraryStore.addDroppedItems(items, toPlaylist: summary, playbackStore: playbackStore)
                        })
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

                    Image(systemName: "gearshape")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isHoveringSettingsFooter ? .primary : .secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    isHoveringSettingsFooter ? Color.primary.opacity(0.08) : Color.clear,
                    in: .rect(cornerRadius: 8)
                )
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.tactile)
            .onHover { hovering in
                isHoveringSettingsFooter = hovering
            }
            .help("Settings (⌘,)")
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
        VStack(spacing: 0) {
            inspectorHeader

            Group {
                switch inspectorMode ?? .lyrics {
                case .lyrics:
                    lyricsInspector
                case .queue:
                    QueueView()
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .padding(.bottom, 76)
                case .dj:
                    MacDJInspectorView(
                        onViewQueue: {
                            withAnimation(uiSpring) {
                                inspectorMode = .queue
                            }
                        }
                    )
                    .padding(.bottom, 76)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(uiSpring, value: inspectorMode)
        }
    }

    private var inspectorHeader: some View {
        HStack(spacing: 6) {
            inspectorTabPill(mode: .lyrics, title: "Lyrics", symbol: "quote.bubble")
            inspectorTabPill(mode: .queue, title: "Up Next", symbol: "list.bullet")
            if developerModeEnabled {
                inspectorTabPill(mode: .dj, title: "DJ", symbol: "sparkles")
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(uiSpring) {
                    inspectorMode = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(.circle)
                    .macBarHoverCircle()
            }
            .buttonStyle(.tactile)
            .help("Hide Inspector")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func inspectorTabPill(mode: MacInspectorMode, title: String, symbol: String) -> some View {
        let isSelected = (inspectorMode ?? .lyrics) == mode
        return Button {
            withAnimation(uiSpring) {
                inspectorMode = mode
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                in: .capsule
            )
            .contentShape(.capsule)
        }
        .buttonStyle(.tactile)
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
                            romanizations: translationStore.syncedRomanizations(for: trackID),
                            translations: translationStore.syncedTranslations(for: trackID),
                            onTapLine: { line in
                                playbackStore.seek(to: line.startTime)
                            }
                        )
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 16) {
                                PlainLyricsView(
                                    plainText: result.plainText,
                                    romanizations: translationStore.plainLineRomanizations(for: trackID),
                                    translations: translationStore.plainLineTranslations(for: trackID),
                                    originalFont: .title2.weight(.bold),
                                    originalLineSpacing: 8,
                                    originalColor: .primary,
                                    romanizationFont: .subheadline.weight(.medium),
                                    romanizationColor: .secondary.opacity(0.85),
                                    translationFont: .body.weight(.medium),
                                    translationColor: .secondary,
                                    translationLineSpacing: 6,
                                    stanzaSpacing: 12,
                                    lineStackSpacing: 10
                                )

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
                        Text(macTranslateBadgeText)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .foregroundStyle(translationStore.isAnyLyricsAssistActive ? Color.accentColor : .secondary)
                    .glassEffect(.regular, in: .capsule)
                    .opacity(translationStore.isAnyLyricsAssistActive ? 0.72 : 0.56)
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
                    LyricsTranslationPopoverContent {
                        isLanguagePopoverPresented = false
                    }
                }
                .contextMenu {
                    LyricsTranslationMenuContent()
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

    private var macTranslateBadgeText: String {
        if translationStore.config.isEnabled {
            return "Translated"
        }
        if translationStore.config.romanizeCJK {
            return "Romanized"
        }
        return "Translate"
    }

    private func openArtist(for track: Track) {
        pillNavigationTask?.cancel()
        if let id = track.artistID, !id.isEmpty {
            selection = .artist(ArtistSummary(id: id, name: track.artist))
            return
        }
        pillNavigationTask = Task {
            isResolvingPillLink = true
            defer { isResolvingPillLink = false }
            guard let summary = await playbackStore.resolveArtistSummary(for: track),
                  !Task.isCancelled else { return }
            selection = .artist(summary)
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
        pillNavigationTask = Task {
            isResolvingPillLink = true
            defer { isResolvingPillLink = false }
            guard let summary = await playbackStore.resolveAlbumSummary(for: track),
                  !Task.isCancelled else { return }
            selection = .album(summary)
        }
    }
}

private struct SidebarDropModifier: ViewModifier {
    @Binding var targetKey: String?
    let key: String
    let onDrop: ([MusicDragItem]) -> Bool

    func body(content: Content) -> some View {
        content
            .musicDropBorder(targetKey == key, cornerRadius: 6)
            .dropDestination(for: MusicDragItem.self) { items, _ in
                onDrop(items)
            } isTargeted: { targeted in
                targetKey = targeted ? key : (targetKey == key ? nil : targetKey)
            }
    }
}
#endif
