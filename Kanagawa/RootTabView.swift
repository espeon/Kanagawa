import KanagawaCore
import SwiftUI

enum AppTab: Hashable {
    case listenNow
    case explore
    case library
    case search
}

struct RootTabView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var selectedTab: AppTab = .listenNow
    @State private var listenNowPath = NavigationPath()
    @State private var explorePath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var resolveNavigationTask: Task<Void, Never>?
    @Namespace private var nowPlayingNamespace

    var body: some View {
        #if os(iOS)
        @Bindable var store = playbackStore

        TabView(selection: $selectedTab) {
            Tab("Listen Now", systemImage: "play.circle", value: .listenNow) {
                ListenNowView(navigationPath: $listenNowPath)
            }

            Tab("Explore", systemImage: "square.grid.2x2", value: .explore) {
                ExploreView(navigationPath: $explorePath)
            }

            Tab("Library", systemImage: "music.note.list", value: .library) {
                LibraryView(navigationPath: $libraryPath)
            }

            Tab(value: .search, role: .search) {
                SearchView(navigationPath: $searchPath)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: playbackStore.playbackState != .idle) {
            MiniPlayerView(namespace: nowPlayingNamespace)
        }
        .fullScreenCover(isPresented: $store.isNowPlayingPresented) {
            NowPlayingSheet(
                onOpenArtist: { openArtist(for: $0) },
                onOpenAlbum: { openAlbum(for: $0) }
            )
            .navigationTransition(.zoom(sourceID: "now-playing", in: nowPlayingNamespace))
        }
        #else
        MacMainView()
        #endif
    }

    #if os(iOS)
    private func pushToActiveTab<Value: Hashable>(_ value: Value) {
        playbackStore.isNowPlayingPresented = false
        switch selectedTab {
        case .listenNow: listenNowPath.append(value)
        case .explore: explorePath.append(value)
        case .library: libraryPath.append(value)
        case .search: searchPath.append(value)
        }
    }

    private func openArtist(for track: Track) {
        resolveNavigationTask?.cancel()
        if let id = track.artistID, !id.isEmpty {
            pushToActiveTab(ArtistSummary(id: id, name: track.artist))
            return
        }
        guard !track.artist.isEmpty, track.artist != "Unknown Artist" else { return }

        let artistName = track.artist
        resolveNavigationTask = Task {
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
                pushToActiveTab(match)
            }
        }
    }

    private func openAlbum(for track: Track) {
        resolveNavigationTask?.cancel()
        if let id = track.albumID, !id.isEmpty {
            pushToActiveTab(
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
        resolveNavigationTask = Task {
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
                pushToActiveTab(match)
            }
        }
    }
    #endif
}

extension ToolbarItemPlacement {
    static var platformTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}
