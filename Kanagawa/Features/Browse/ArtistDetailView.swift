import KanagawaCore
import KanagawaDesign
import SwiftUI

struct ArtistDetailView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore

    let summary: ArtistSummary

    @State private var detail: ArtistDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var isBioPresented = false
    @State private var showsNavTitle = false
    @State private var containerSize: CGSize = KanagawaAdaptiveMetrics.defaultForCurrentPlatform.containerSize

    private var containerWidth: CGFloat {
        max(containerSize.width, 320)
    }

    private var metrics: KanagawaAdaptiveMetrics {
        KanagawaAdaptiveMetrics(containerSize: containerSize)
    }

    var body: some View {
        let name = detail?.name ?? summary.name
        let artworkURL = detail?.artworkURL ?? summary.artworkURL
        let songs = detail?.topSongs ?? []
        let albums = detail?.albums ?? []
        let singles = detail?.singles ?? []
        let featuredPlaylists = detail?.featuredPlaylists ?? []
        let relatedArtists = detail?.relatedArtists ?? []

        ZStack {
            ArtworkAmbientBackdrop(artworkURL: artworkURL)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    heroHeader(
                        name: name,
                        artworkURL: artworkURL,
                        songs: songs,
                        hasBio: !(detail?.description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    )

                    if isLoading {
                        ProgressView()
                            .tint(.white)
                            .frame(maxWidth: .infinity)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 20)
                    }

                    if metrics.isWide && containerWidth >= 560 {
                        if (albums.first ?? singles.first) != nil || !songs.isEmpty {
                            overviewSection(
                                latestRelease: albums.first ?? singles.first,
                                songs: songs
                            )
                        }
                    } else {
                        if let latestRelease = albums.first ?? singles.first {
                            featuredReleaseCard(latestRelease)
                                .padding(.horizontal, metrics.horizontalPadding)
                        }

                        if !songs.isEmpty {
                            topSongsSection(songs: songs)
                        }
                    }

                    if !albums.isEmpty {
                        discographySection(
                            title: "Albums",
                            artistName: name,
                            albums: albums,
                            link: detail?.albumsLink
                        )
                    }

                    if !singles.isEmpty {
                        discographySection(
                            title: "Singles & EPs",
                            artistName: name,
                            albums: singles,
                            link: detail?.singlesLink
                        )
                    }

                    if !featuredPlaylists.isEmpty {
                        BrowseShelfView(
                            shelf: BrowseShelf(
                                id: "artist_featured_\(summary.id)",
                                title: "Featured On",
                                items: featuredPlaylists.map { .playlist($0) }
                            )
                        )
                    }

                    if !relatedArtists.isEmpty {
                        BrowseShelfView(
                            shelf: BrowseShelf(
                                id: "artist_similar_\(summary.id)",
                                title: "Fans Might Also Like",
                                items: relatedArtists.map { .artist($0) }
                            )
                        )
                    }
                }
                .padding(.bottom, metrics.isWide ? 116 : 108)
            }
            .ignoresSafeArea(edges: .top)
            .onGeometryChange(for: CGSize.self) { geometry in
                geometry.size
            } action: { _, size in
                guard size.width > 0, size.height > 0 else { return }
                if abs(containerSize.width - size.width) > 1 || abs(containerSize.height - size.height) > 1 {
                    containerSize = size
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > (metrics.formFactor == .duoLandscape ? 180 : 300)
            } action: { _, passed in
                showsNavTitle = passed
            }
        }
        .environment(\.kanagawaMetrics, metrics)
        .preferredColorScheme(.dark)
        .navigationTitle(showsNavTitle ? name : "")
        #if os(macOS)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .platformTrailing) {
                let isSaved = libraryStore.isArtistSaved(summary.id)
                let artistSummary = ArtistSummary(
                    id: summary.id,
                    name: name,
                    subtitle: summary.subtitle,
                    artworkURL: artworkURL
                )
                Button(
                    isSaved ? "Remove Artist from Library" : "Like Artist",
                    systemImage: isSaved ? "heart.fill" : "heart"
                ) {
                    libraryStore.toggleSaveArtist(artistSummary, channelID: detail?.effectiveChannelID)
                }
                .tint(isSaved ? Color.accentColor : .white)

                MusicShareLink(artist: artistSummary)
            }
        }
        .sheet(isPresented: $isBioPresented) {
            NavigationStack {
                ScrollView {
                    Text(detail?.description ?? "")
                        .font(.body)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle(name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { isBioPresented = false }
                    }
                }
            }
        }
        .task(id: summary.id) {
            await load()
        }
    }

    private func heroHeader(name: String, artworkURL: URL?, songs: [Track], hasBio: Bool) -> some View {
        let usesWideEditorialHero = metrics.formFactor == .desktop || (metrics.isPad && containerWidth >= 600)
        let centeredHeroHeight: CGFloat = metrics.formFactor == .duoLandscape ? 245 : 380

        return Group {
            if usesWideEditorialHero {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .frame(height: metrics.formFactor == .desktop ? 360 : 340)
                        .overlay {
                            AsyncImage(url: artworkURL) { phase in
                                if let image = phase.image {
                                    image
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Color.white.opacity(0.1)
                                }
                            }
                        }
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 0.56),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    HStack(spacing: 14) {
                        Button("Play Top Songs", systemImage: "play.fill") {
                            guard !songs.isEmpty else { return }
                            playbackStore.play(track: songs[0], fromQueue: songs, startingAt: 0)
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.accentColor, in: .circle)
                        .buttonStyle(.tactile)
                        .disabled(songs.isEmpty)

                        Text(name)
                            .font(.system(size: 38, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        let isArtistSaved = libraryStore.isArtistSaved(summary.id)
                        let artistSummary = ArtistSummary(
                            id: summary.id,
                            name: name,
                            subtitle: summary.subtitle,
                            artworkURL: artworkURL
                        )
                        Button(
                            isArtistSaved ? "Remove Artist from Library" : "Like Artist",
                            systemImage: isArtistSaved ? "heart.fill" : "heart"
                        ) {
                            libraryStore.toggleSaveArtist(artistSummary, channelID: detail?.effectiveChannelID)
                        }
                        .labelStyle(.iconOnly)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isArtistSaved ? Color.accentColor : .white.opacity(0.85))
                        .frame(width: 30, height: 30)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .buttonStyle(.tactile)
                        .help(isArtistSaved ? "Remove Artist from Library" : "Like Artist")

                        if hasBio {
                            Button("Artist Info", systemImage: "info") {
                                isBioPresented = true
                            }
                            .labelStyle(.iconOnly)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .buttonStyle(.tactile)
                        }

                        Spacer()
                    }
                    .padding(.horizontal, metrics.horizontalPadding)
                    .padding(.bottom, 18)
                }
            } else {
                VStack(spacing: metrics.formFactor == .duoLandscape ? 12 : 16) {
                    ZStack(alignment: .bottom) {
                        Color.clear
                            .frame(height: centeredHeroHeight)
                            .overlay {
                                AsyncImage(url: artworkURL) { phase in
                                    if let image = phase.image {
                                        image
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Color.white.opacity(0.1)
                                    }
                                }
                            }
                            .clipped()
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .black, location: 0),
                                        .init(color: .black, location: 0.62),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                        Text(name)
                            .font(.system(size: metrics.formFactor == .duoLandscape ? 28 : 34, weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 4)
                    }

                    GlassEffectContainer(spacing: 24) {
                        HStack(spacing: 24) {
                            Button("Artist Info", systemImage: "info") {
                                isBioPresented = true
                            }
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white.opacity(hasBio ? 0.92 : 0.42))
                            .frame(width: 46, height: 46)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .buttonStyle(.tactile)
                            .disabled(!hasBio)

                            Button("Play Top Songs", systemImage: "play.fill") {
                                guard !songs.isEmpty else { return }
                                playbackStore.play(track: songs[0], fromQueue: songs, startingAt: 0)
                            }
                            .labelStyle(.iconOnly)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 60, height: 60)
                            .background(.white, in: .circle)
                            .buttonStyle(.tactile)
                            .disabled(songs.isEmpty)

                            Button("Shuffle Top Songs", systemImage: "shuffle") {
                                guard !songs.isEmpty else { return }
                                let shuffled = songs.shuffled()
                                playbackStore.play(track: shuffled[0], fromQueue: shuffled, startingAt: 0)
                            }
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .buttonStyle(.tactile)
                            .disabled(songs.isEmpty)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func featuredReleaseCard(_ album: AlbumSummary) -> some View {
        NavigationLink(value: album) {
            HStack(spacing: 14) {
                AsyncImage(url: album.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.12)
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(.rect(cornerRadius: 10))
                .glassEffect(.clear, in: .rect(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 4) {
                    if let year = album.year {
                        Text(year)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.68))
                    } else {
                        Text("Featured Release")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.68))
                    }

                    Text(album.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(album.artist)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(14)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.tactile)
        .draggable(MusicDragItem.album(album))
        .contextMenu {
            AlbumMenuItems(album: album)
        }
    }

    private func topSongsSection(songs: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Top Songs")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)

            LazyVStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                    let isDownloaded = downloadStore.isDownloaded(track.id)
                    let isActiveTrack = playbackStore.currentTrack?.id == track.id

                    HStack(spacing: 12) {
                        ZStack {
                            AsyncImage(url: track.artworkURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Color.white.opacity(0.12)
                                }
                            }
                            .frame(width: 48, height: 48)
                            .clipShape(.rect(cornerRadius: 6))

                            if isActiveTrack {
                                Color.black.opacity(0.45)
                                    .frame(width: 48, height: 48)
                                    .clipShape(.rect(cornerRadius: 6))
                                NowPlayingBarsIndicator(
                                    isPlaying: playbackStore.isPlaying,
                                    barColor: .white
                                )
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(isActiveTrack ? Color.accentColor : Color.white)
                                .lineLimit(1)
                            Text(track.album ?? track.artist)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.66))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if isDownloaded {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                        }

                        trackMenu(track: track)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        playbackStore.play(track: track, fromQueue: songs, startingAt: index)
                    }
                    .draggable(MusicDragItem.track(track))
                    .contextMenu {
                        TrackMenuItems(track: track)
                    }

                    if index < songs.count - 1 {
                        Divider()
                            .overlay(.white.opacity(0.12))
                            .padding(.leading, 80)
                            .padding(.trailing, 20)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewSection(latestRelease: AlbumSummary?, songs: [Track]) -> some View {
        let isSideBySide = containerWidth >= 680

        if isSideBySide {
            HStack(alignment: .top, spacing: 28) {
                if let latestRelease {
                    latestReleaseColumn(latestRelease)
                        .frame(width: min(290, containerWidth * 0.36), alignment: .leading)
                }

                if !songs.isEmpty {
                    topSongsColumn(songs: songs, columns: 2)
                }
            }
            .padding(.horizontal, metrics.horizontalPadding)
        } else {
            VStack(alignment: .leading, spacing: 22) {
                if let latestRelease {
                    latestReleaseColumn(latestRelease)
                }

                if !songs.isEmpty {
                    topSongsColumn(songs: songs, columns: containerWidth >= 520 ? 2 : 1)
                }
            }
            .padding(.horizontal, metrics.horizontalPadding)
        }
    }

    private func latestReleaseColumn(_ latestRelease: AlbumSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Latest Release")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            NavigationLink(value: latestRelease) {
                HStack(spacing: 14) {
                    AsyncImage(url: latestRelease.artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.12)
                        }
                    }
                    .frame(width: 132, height: 132)
                    .clipShape(.rect(cornerRadius: 10))
                    .glassEffect(.clear, in: .rect(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(latestRelease.year ?? "Latest")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.62))
                        Text(latestRelease.title)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(latestRelease.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.tactile)
        }
    }

    private func topSongsColumn(songs: [Track], columns: Int) -> some View {
        let visibleSongs = Array(songs.prefix(6))
        let gridColumns = Array(
            repeating: GridItem(.flexible(), spacing: 18),
            count: max(columns, 1)
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("Top Songs")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            LazyVGrid(columns: gridColumns, spacing: 8) {
                ForEach(Array(visibleSongs.enumerated()), id: \.element.id) { index, track in
                    let isActiveTrack = playbackStore.currentTrack?.id == track.id

                    HStack(spacing: 10) {
                        ZStack {
                            AsyncImage(url: track.artworkURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Color.white.opacity(0.12)
                                }
                            }
                            .frame(width: 40, height: 40)
                            .clipShape(.rect(cornerRadius: 6))

                            if isActiveTrack {
                                Color.black.opacity(0.48)
                                    .frame(width: 40, height: 40)
                                    .clipShape(.rect(cornerRadius: 6))
                                NowPlayingBarsIndicator(
                                    isPlaying: playbackStore.isPlaying,
                                    barColor: .white
                                )
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(isActiveTrack ? Color.accentColor : Color.white)
                                .lineLimit(1)
                            Text(track.album ?? track.artist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        trackMenu(track: track)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        playbackStore.play(track: track, fromQueue: songs, startingAt: index)
                    }
                    .draggable(MusicDragItem.track(track))
                    .contextMenu {
                        TrackMenuItems(track: track)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trackMenu(track: Track) -> some View {
        Menu {
            TrackMenuItems(track: track)
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.74))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #endif
    }

    private func discographySection(
        title: String,
        artistName: String,
        albums: [AlbumSummary],
        link: BrowseDestinationLink?
    ) -> some View {
        let route = DiscographyRoute(
            title: "\(artistName) • \(title)",
            browseID: link?.browseID ?? "",
            params: link?.params,
            initialItems: albums
        )
        let pad = metrics.horizontalPadding
        let cardSide = metrics.squareCardSize

        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: route) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(metrics.isDesktopStyle ? .title2.weight(.bold) : .title3.weight(.bold))
                        .foregroundStyle(.white)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, pad)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: metrics.shelfSpacing) {
                    ForEach(albums) { album in
                        NavigationLink(value: album) {
                            VStack(alignment: .leading, spacing: 6) {
                                AsyncImage(url: album.artworkURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Color.secondary.opacity(0.2)
                                    }
                                }
                                .frame(width: cardSide, height: cardSide)
                                .clipShape(.rect(cornerRadius: 10))
                                .glassEffect(.clear, in: .rect(cornerRadius: 10))

                                Text(album.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                Text(album.year ?? album.artist)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.66))
                                    .lineLimit(1)
                            }
                            .frame(width: cardSide, alignment: .leading)
                        }
                        .buttonStyle(.tactile)
                        .draggable(MusicDragItem.album(album))
                        .contextMenu {
                            AlbumMenuItems(album: album)
                        }
                    }
                }
                .padding(.horizontal, pad)
            }
        }
    }

    private func load() async {
        libraryStore.recordView(artist: summary)

        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await playbackStore.backend.fetchArtist(browseID: summary.id)
            detail = loaded
            let loadedSummary = ArtistSummary(
                id: loaded.id,
                name: loaded.name,
                subtitle: summary.subtitle,
                artworkURL: loaded.artworkURL ?? summary.artworkURL
            )
            libraryStore.recordView(artist: loadedSummary)
            if let remoteSubscribed = loaded.isSubscribed {
                libraryStore.reconcileArtistSubscription(
                    summary: loadedSummary,
                    channelID: loaded.effectiveChannelID,
                    isSubscribed: remoteSubscribed
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
