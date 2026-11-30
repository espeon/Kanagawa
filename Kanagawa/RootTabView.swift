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
    @Namespace private var nowPlayingNamespace

    var body: some View {
        #if os(iOS)
        @Bindable var store = playbackStore

        TabView(selection: $selectedTab) {
            Tab("Listen Now", systemImage: "play.circle", value: .listenNow) {
                ListenNowView()
            }

            Tab("Explore", systemImage: "square.grid.2x2", value: .explore) {
                ExploreView()
            }

            Tab("Library", systemImage: "music.note.list", value: .library) {
                LibraryView()
            }

            Tab(value: .search, role: .search) {
                SearchView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: playbackStore.playbackState != .idle) {
            MiniPlayerView(namespace: nowPlayingNamespace)
        }
        .fullScreenCover(isPresented: $store.isNowPlayingPresented) {
            NowPlayingSheet()
                .navigationTransition(.zoom(sourceID: "now-playing", in: nowPlayingNamespace))
        }
        #else
        MacMainView()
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
