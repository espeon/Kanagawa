import KanagawaCore
import KanagawaDesign
import SwiftUI

struct ExploreView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kanagawaMetrics) private var metrics

    var navigationPath: Binding<NavigationPath>? = nil

    @State private var fallbackPath = NavigationPath()
    @State private var shelves: [BrowseShelf] = []
    @State private var categoryTiles: [BrowseCategoryTile] = []
    @State private var continuationToken: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var paginationErrorMessage: String?
    @State private var ambientColor = Color(red: 0.16, green: 0.24, blue: 0.48)

    var body: some View {
        NavigationStack(path: navigationPath ?? $fallbackPath) {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        ambientColor.opacity(0.36),
                        ambientColor.opacity(0.10),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 280)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: shelfSpacing) {
                        #if os(macOS)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Explore")
                                .font(.largeTitle.weight(.bold))
                                .tracking(-0.6)
                            Text("New releases, charts, and moods")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 28)
                        .padding(.top, 10)
                        #endif

                        if !categoryTiles.isEmpty {
                            categoryTilesStrip
                        }

                        if isLoading && shelves.isEmpty {
                            ProgressView("Loading Explore…")
                                .frame(maxWidth: .infinity, minHeight: 240)
                        } else if let errorMessage, shelves.isEmpty {
                            ContentUnavailableView {
                                Label("Couldn’t Load Explore", systemImage: "wifi.exclamationmark")
                            } description: {
                                Text(errorMessage)
                            } actions: {
                                Button("Retry") {
                                    Task { await loadFeed(force: true) }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        } else {
                            if let errorMessage {
                                HStack(spacing: 8) {
                                    Label(errorMessage, systemImage: "wifi.exclamationmark")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                    Button("Retry") {
                                        Task { await loadFeed(force: true) }
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .padding(.horizontal, metrics.horizontalPadding)
                            }

                            ForEach(shelves) { shelf in
                                BrowseShelfView(shelf: shelf)
                            }

                            if let token = continuationToken {
                                Color.clear
                                    .frame(height: 1)
                                    .id(token)
                                    .onAppear {
                                        guard paginationErrorMessage == nil else { return }
                                        Task { await loadMore(token: token) }
                                    }
                            }

                            if isLoadingMore {
                                HStack {
                                    Spacer()
                                    ProgressView()
                                    Spacer()
                                }
                                .padding(.vertical, 12)
                            }

                            if let paginationErrorMessage, let token = continuationToken {
                                VStack(spacing: 8) {
                                    Text(paginationErrorMessage)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("Retry Loading More") {
                                        Task { await loadMore(token: token) }
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            }
                        }
                    }
                    .padding(.top, isDesktop ? 12 : 16)
                    .padding(.bottom, metrics.isWide ? 116 : 100)
                }
            }
            .kanagawaAdaptiveContainer()
            .stabilizeTabBottomAccessory()
            #if os(iOS)
            .navigationTitle("Explore")
            .navigationBarTitleDisplayMode(.inline)
            #else
            .navigationTitle("")
            #endif
            .withBrowseDestinations()
            #if os(macOS)
            .toolbar {
                ToolbarItem(placement: .platformTrailing) {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await loadFeed(force: true) }
                    }
                    .disabled(isLoading)
                }
            }
            #endif
            .refreshable {
                await loadFeed(force: true)
            }
            .task {
                await loadFeed(force: false)
            }
            .task(id: playbackStore.currentTrack?.artworkURL) {
                guard let url = playbackStore.currentTrack?.artworkURL else { return }
                if let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : KanagawaSprings.state) {
                        ambientColor = extracted.color
                    }
                }
            }
        }
    }

    private func loadFeed(force: Bool) async {
        guard force || shelves.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        paginationErrorMessage = nil
        do {
            let page = try await playbackStore.backend.fetchExploreFeedPage(continuation: nil)
            shelves = page.shelves
            if !page.categoryTiles.isEmpty {
                categoryTiles = page.categoryTiles.filter {
                    $0.title.caseInsensitiveCompare("Podcasts") != .orderedSame
                }
            }
            continuationToken = page.continuation
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private var categoryTilesStrip: some View {
        let pad = metrics.horizontalPadding

        return ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(categoryTiles) { tile in
                        NavigationLink(
                            value: DiscographyRoute(
                                title: tile.title,
                                browseID: tile.browseID,
                                params: tile.params,
                                initialItems: []
                            )
                        ) {
                            Text(tile.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .glassEffect(glassStyle(for: tile), in: .capsule)
                        }
                        .buttonStyle(.tactile)
                    }
                }
            }
            .padding(.horizontal, pad)
            .padding(.vertical, 4)
        }
    }

    private func glassStyle(for tile: BrowseCategoryTile) -> Glass {
        if let accent = tileAccentColor(for: tile) {
            return .regular.tint(accent.opacity(0.38)).interactive()
        }
        return .regular.interactive()
    }

    private func tileAccentColor(for tile: BrowseCategoryTile) -> Color? {
        guard let argb = tile.accentColorARGB else {
            return nil
        }
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    private func loadMore(token: String) async {
        guard !isLoadingMore, continuationToken == token else { return }
        isLoadingMore = true
        paginationErrorMessage = nil
        defer { isLoadingMore = false }

        do {
            let page = try await playbackStore.backend.fetchExploreFeedPage(continuation: token)
            let existingTitles = Set(shelves.map(\.title))
            let existingIDs = Set(shelves.map(\.id))
            let additions = page.shelves.filter {
                !existingTitles.contains($0.title) && !existingIDs.contains($0.id)
            }
            shelves.append(contentsOf: additions)
            if let next = page.continuation, next != token, !additions.isEmpty {
                continuationToken = next
            } else {
                continuationToken = nil
            }
            paginationErrorMessage = nil
        } catch {
            paginationErrorMessage = error.localizedDescription
        }
    }

    private var isDesktop: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private var shelfSpacing: CGFloat {
        metrics.sectionSpacing
    }
}
