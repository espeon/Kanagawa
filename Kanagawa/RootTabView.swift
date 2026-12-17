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
    case libraryCategory(CollectionCategory)
}

struct RootTabView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @State private var selectedTab: AppTab = .listenNow
    @State private var listenNowPath = NavigationPath()
    @State private var explorePath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var libraryCategoryPaths: [CollectionCategory: NavigationPath] = [:]
    @State private var resolveNavigationTask: Task<Void, Never>?
    @Namespace private var nowPlayingNamespace
    #if os(iOS)
    @State private var accessoryMetrics = TabBottomAccessoryMetrics()
    #endif

    var body: some View {
        #if os(iOS)
        @Bindable var store = playbackStore
        let isPad = UIDevice.current.userInterfaceIdiom == .pad

        Group {
            if isPad {
                iosTabView(isPad: true)
                    .tabViewStyle(.sidebarAdaptable)
            } else {
                // Keep iPhone Duo on bottom tabs even when unfolded (.regular horizontalSizeClass).
                iosTabView(isPad: false)
                    .tabViewStyle(.tabBarOnly)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewSearchActivation(.searchTabSelection)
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
    private func iosTabView(isPad: Bool) -> some View {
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

            if isPad {
                TabSection("Library") {
                    ForEach(CollectionCategory.allCases) { category in
                        Tab(category.title, systemImage: category.systemImage, value: AppTab.libraryCategory(category)) {
                            NavigationStack(path: pathBinding(for: category)) {
                                CollectionDetailListView(category: category)
                                    .withBrowseDestinations()
                            }
                        }
                    }
                }
                .tabPlacement(.sidebarOnly)
            }

            Tab(value: .search, role: .search) {
                SearchView(navigationPath: $searchPath)
            }
        }
    }

    private func pathBinding(for category: CollectionCategory) -> Binding<NavigationPath> {
        Binding(
            get: { libraryCategoryPaths[category] ?? NavigationPath() },
            set: { libraryCategoryPaths[category] = $0 }
        )
    }

    private func pushToActiveTab<Value: Hashable>(_ value: Value) {
        playbackStore.isNowPlayingPresented = false
        switch selectedTab {
        case .listenNow: listenNowPath.append(value)
        case .explore: explorePath.append(value)
        case .library: libraryPath.append(value)
        case .search: searchPath.append(value)
        case let .libraryCategory(category):
            var path = libraryCategoryPaths[category] ?? NavigationPath()
            path.append(value)
            libraryCategoryPaths[category] = path
        }
    }

    private func openArtist(for track: Track) {
        resolveNavigationTask?.cancel()
        resolveNavigationTask = Task {
            guard let summary = await playbackStore.resolveArtistSummary(for: track),
                  !Task.isCancelled else { return }
            pushToActiveTab(summary)
        }
    }

    private func openAlbum(for track: Track) {
        resolveNavigationTask?.cancel()
        resolveNavigationTask = Task {
            guard let summary = await playbackStore.resolveAlbumSummary(for: track),
                  !Task.isCancelled else { return }
            pushToActiveTab(summary)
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
    @State private var isAwaitingAccessoryTeardown = false

    private var sizeKey: String {
        let v = verticalSizeClass == .compact ? "C" : "R"
        let h = horizontalSizeClass == .compact ? "C" : "R"
        return "\(v)-\(h)"
    }

    func body(content: Content) -> some View {
        let isActive = playbackStore.currentTrack != nil
        let isInline = accessoryMetrics?.isInline ?? false
        let baseline = exactBaselineBySize[sizeKey] ?? estimatedBaselineBySize[sizeKey]
        let maxAccessoryInset = max((accessoryMetrics?.measuredHeight ?? 56) + 44, 100)
        let rawDelta: CGFloat = !isKeyboardVisible
            ? max(0, outerBottom - (baseline ?? outerBottom))
            : 0
        let delta = min(rawDelta, maxAccessoryInset)

        content
            .padding(.bottom, -delta)
            .animation(nil, value: delta)
            .onChange(of: isActive && !isInline, initial: true) { oldValue, newValue in
                if oldValue && !newValue && exactBaselineBySize[sizeKey] != nil {
                    isAwaitingAccessoryTeardown = true
                } else if newValue {
                    isAwaitingAccessoryTeardown = false
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.bottom
            } action: { _, newBottom in
                outerBottom = newBottom
                guard !isKeyboardVisible else { return }
                let expectsExpandedAccessory = isActive && !isInline
                if !expectsExpandedAccessory {
                    guard newBottom <= 125 else { return }
                    if isAwaitingAccessoryTeardown, let existing = exactBaselineBySize[sizeKey] {
                        // During UIKit's accessory dismiss animation, keep the resting baseline fixed until insets settle back.
                        if newBottom <= existing + 2 {
                            exactBaselineBySize[sizeKey] = newBottom
                            isAwaitingAccessoryTeardown = false
                        }
                    } else {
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
