import KanagawaCore
import KanagawaDesign
import SwiftData
import SwiftUI

struct ListenNowView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(DJStore.self) private var djStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kanagawaMetrics) private var metrics
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false

    @Query(sort: \PlayHistoryEntity.lastPlayedAt, order: .reverse)
    private var playHistory: [PlayHistoryEntity]

    @Query(sort: \RecentlyViewedEntity.viewedAt, order: .reverse)
    private var recentlyViewed: [RecentlyViewedEntity]

    var navigationPath: Binding<NavigationPath>? = nil

    @State private var fallbackPath = NavigationPath()
    @State private var shelves: [BrowseShelf] = []
    @State private var chips: [BrowseMoodChip] = []
    @State private var selectedChip: BrowseMoodChip?
    @State private var continuationToken: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var paginationErrorMessage: String?
    @State private var isSettingsPresented = false
    @State private var isDJSheetPresented = false
    @State private var ambientColor = Color(red: 0.52, green: 0.14, blue: 0.22)
    // seed is based on the specific hour of day + day
    @State private var greetingSeed: UInt64 = UInt64(Date().timeIntervalSince1970 / (60 * 60)) % UInt64.max

    private var ambientArtworkURL: URL? {
        playbackStore.currentTrack?.artworkURL ?? playHistory.first?.asTrack.artworkURL
    }

    private var horizontalPad: CGFloat {
        metrics.horizontalPadding
    }

    var body: some View {
        NavigationStack(path: navigationPath ?? $fallbackPath) {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        ambientColor.opacity(0.82),
                        ambientColor.opacity(0.34),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 320)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: shelfSpacing) {
                        personalHeader

                        if !chips.isEmpty {
                            moodChipsStrip
                        }

                        if selectedChip == nil && !jumpBackInItems.isEmpty {
                            jumpBackInStrip
                        }

                        if isLoading && shelves.isEmpty {
                            ProgressView("Loading Listen Now…")
                                .frame(maxWidth: .infinity, minHeight: 240)
                        } else if let errorMessage, shelves.isEmpty {
                            ContentUnavailableView {
                                Label("Couldn’t Load Listen Now", systemImage: "wifi.exclamationmark")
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
                                .padding(.horizontal, horizontalPad)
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
                    .padding(.top, isDesktop ? 16 : 12)
                    .padding(.bottom, metrics.isWide ? 116 : 100)
                }
            }
            .kanagawaAdaptiveContainer()
            .stabilizeTabBottomAccessory()
            #if os(iOS)
            .navigationTitle(metrics.isPad ? "" : "Listen Now")
            .navigationBarTitleDisplayMode(.inline)
            #else
            .navigationTitle("")
            #endif
            .withBrowseDestinations()
            .toolbar {
                if developerModeEnabled {
                    ToolbarItem(placement: .platformTrailing) {
                        Button {
                            #if os(macOS)
                            NotificationCenter.default.post(name: Notification.Name("kanagawa.toggleInspector"), object: "dj")
                            #else
                            isDJSheetPresented = true
                            #endif
                        } label: {
                            Image(systemName: "sparkles")
                                .foregroundStyle(djStore.isActive ? Color.accentColor : Color.primary)
                        }
                        .help("Kanagawa DJ")
                    }
                }

                ToolbarItem(placement: .platformTrailing) {
                    #if os(macOS)
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await loadFeed(force: true) }
                    }
                    .disabled(isLoading)
                    #else
                    Button(
                        "Settings",
                        systemImage: playbackStore.account == nil ? "person.crop.circle" : "person.crop.circle.fill"
                    ) {
                        isSettingsPresented = true
                    }
                    #endif
                }
            }
            .sheet(isPresented: $isSettingsPresented) {
                SettingsView()
            }
            .sheet(isPresented: $isDJSheetPresented) {
                NavigationStack {
                    DJView()
                        .padding(.horizontal, 16)
                        .navigationTitle("Kanagawa DJ")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { isDJSheetPresented = false }
                            }
                        }
                }
            }
            .refreshable {
                await loadFeed(force: true)
            }
            .task {
                await loadFeed(force: false)
            }
            .task(id: ambientArtworkURL) {
                await updateAmbientColor(for: ambientArtworkURL)
            }
            .onChange(of: playbackStore.account) {
                selectedChip = nil
                Task { await loadFeed(force: true) }
            }
        }
    }

    private var personalHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greetingTitle)
                    .font(metrics.isDesktopStyle ? .largeTitle.weight(.medium).pointSize(32) : .title.weight(.medium))
            }

            Spacer()
        }
        .padding(.horizontal, horizontalPad)
    }

    private var greetingTitle: String {
        GreetingCatalog.greeting(
            accountName: playbackStore.account?.name,
            seed: greetingSeed
        )
    }

    private var moodChipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(chips) { chip in
                    let isSelected = selectedChip?.id == chip.id

                    Button {
                        let nextChip: BrowseMoodChip? = isSelected ? nil : chip
                        selectedChip = nextChip
                        Task { await loadFeed(force: true) }
                    } label: {
                        Text(chip.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isSelected ? (colorScheme == .dark ? Color.black : Color.white) : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    Capsule().fill(Color.primary)
                                } else {
                                    Capsule().fill(.clear)
                                        .glassEffect(.regular.interactive(), in: .capsule)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.vertical, 2)
        }
    }

    private var jumpBackInItems: [BrowseItem] {
        var seen = Set<String>()
        var items: [BrowseItem] = []

        for entity in playHistory.prefix(5) {
            let item = BrowseItem.song(entity.asTrack)
            if seen.insert(item.id).inserted {
                items.append(item)
            }
        }
        for entity in recentlyViewed.prefix(5) {
            let item = entity.asBrowseItem
            if seen.insert(item.id).inserted {
                items.append(item)
            }
        }
        return Array(items.prefix(8))
    }

    private var jumpBackInStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Jump back in")
                .font(metrics.isDesktopStyle ? .title2.weight(.bold) : .title3.weight(.bold))
                .tracking(-0.3)
                .padding(.horizontal, horizontalPad)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(jumpBackInItems) { item in
                        jumpBackInCard(for: item)
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func jumpBackInCard(for item: BrowseItem) -> some View {
        switch item {
        case let .song(track):
            Button {
                playbackStore.play(track: track)
            } label: {
                jumpBackInLabel(
                    artworkURL: track.artworkURL,
                    title: track.title,
                    subtitle: track.artist,
                    isCircle: false
                )
            }
            .buttonStyle(.tactile)

        case let .album(album):
            NavigationLink(value: album) {
                jumpBackInLabel(
                    artworkURL: album.artworkURL,
                    title: album.title,
                    subtitle: album.artist,
                    isCircle: false
                )
            }
            .buttonStyle(.tactile)

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                jumpBackInLabel(
                    artworkURL: playlist.artworkURL,
                    title: playlist.title,
                    subtitle: playlist.author ?? "Playlist",
                    isCircle: false
                )
            }
            .buttonStyle(.tactile)

        case let .artist(artist):
            NavigationLink(value: artist) {
                jumpBackInLabel(
                    artworkURL: artist.artworkURL,
                    title: artist.name,
                    subtitle: artist.subtitle ?? "Artist",
                    isCircle: true
                )
            }
            .buttonStyle(.tactile)
        }
    }

    private func jumpBackInLabel(artworkURL: URL?, title: String, subtitle: String, isCircle: Bool) -> some View {
        HStack(spacing: 10) {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.22)
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(8)
        .frame(width: metrics.jumpBackInCardWidth)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
    }

    private func updateAmbientColor(for url: URL?) async {
        guard let url else { return }
        if let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : KanagawaSprings.state) {
                ambientColor = extracted.color
            }
        }
    }

    private func loadFeed(force: Bool) async {
        guard force || shelves.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        paginationErrorMessage = nil
        do {
            let activeParams = selectedChip?.params
            let page = try await playbackStore.backend.fetchHomeFeedPage(
                params: activeParams,
                continuation: nil
            )
            shelves = page.shelves
            if activeParams == nil && !page.chips.isEmpty {
                chips = page.chips
            }
            continuationToken = page.continuation
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadMore(token: String) async {
        guard !isLoadingMore, continuationToken == token else { return }
        isLoadingMore = true
        paginationErrorMessage = nil
        defer { isLoadingMore = false }

        do {
            let page = try await playbackStore.backend.fetchHomeFeedPage(continuation: token)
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
