import KanagawaCore
import SwiftUI
#if os(iOS)
import Observation
import UIKit
#endif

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
    #if os(iOS)
    @State private var accessoryMetrics = TabBottomAccessoryMetrics()
    #endif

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
        .tabViewBottomAccessory(isEnabled: playbackStore.currentTrack != nil) {
            MiniPlayerView(namespace: nowPlayingNamespace)
                .background {
                    TabBottomAccessoryProbe(metrics: accessoryMetrics)
                }
        }
        .environment(accessoryMetrics)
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

#if os(iOS)
@Observable
@MainActor
final class TabBottomAccessoryMetrics {
    var isInline = false
    var measuredHeight: CGFloat = 56
}

struct TabBottomAccessoryProbe: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let metrics: TabBottomAccessoryMetrics

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: placement == .inline, initial: true) { _, inline in
                metrics.isInline = inline
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, height in
                if height > 1, !metrics.isInline {
                    metrics.measuredHeight = height
                }
            }
    }
}

private struct StabilizeTabBottomAccessoryModifier: ViewModifier {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(TabBottomAccessoryMetrics.self) private var accessoryMetrics: TabBottomAccessoryMetrics?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var outerBottom: CGFloat = 0
    @State private var exactBaselineBySize: [String: CGFloat] = [:]
    @State private var estimatedBaselineBySize: [String: CGFloat] = [:]
    @State private var isKeyboardVisible = false

    private var sizeKey: String {
        let v = verticalSizeClass == .compact ? "C" : "R"
        let h = horizontalSizeClass == .compact ? "C" : "R"
        return "\(v)-\(h)"
    }

    func body(content: Content) -> some View {
        let isActive = playbackStore.currentTrack != nil
        let isInline = accessoryMetrics?.isInline ?? false
        let baseline = exactBaselineBySize[sizeKey] ?? estimatedBaselineBySize[sizeKey]
        let maxAccessoryInset = max((accessoryMetrics?.measuredHeight ?? 56) + 16, 72)
        let rawDelta: CGFloat = (isActive && !isKeyboardVisible)
            ? max(0, outerBottom - (baseline ?? outerBottom))
            : 0
        let delta = min(rawDelta, maxAccessoryInset)

        content
            .padding(.bottom, -delta)
            .animation(nil, value: delta)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.bottom
            } action: { _, newBottom in
                outerBottom = newBottom
                guard !isKeyboardVisible else { return }
                let expectsExpandedAccessory = isActive && !isInline
                if !expectsExpandedAccessory {
                    // Guard against transient keyboard-dismissal frames inflating the tab baseline.
                    if newBottom <= 125 {
                        exactBaselineBySize[sizeKey] = newBottom
                    }
                } else if exactBaselineBySize[sizeKey] == nil {
                    let reserved = accessoryMetrics?.measuredHeight ?? 56
                    estimatedBaselineBySize[sizeKey] = max(0, newBottom - reserved)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
    }
}
#endif

extension View {
    @ViewBuilder
    func stabilizeTabBottomAccessory() -> some View {
        #if os(iOS)
        modifier(StabilizeTabBottomAccessoryModifier())
        #else
        self
        #endif
    }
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
