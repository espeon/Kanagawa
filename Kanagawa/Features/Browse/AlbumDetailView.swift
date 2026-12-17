import KanagawaCore
import KanagawaDesign
import SwiftUI

struct AlbumDetailView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore

    private let browseID: String
    private let initialTitle: String
    private let initialSubtitle: String
    private let initialArtworkURL: URL?
    private let isPlaylist: Bool

    @State private var detail: AlbumDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showsNavTitle = false
    @State private var isDescriptionExpanded = false
    @State private var containerSize: CGSize = KanagawaAdaptiveMetrics.defaultForCurrentPlatform.containerSize
    @State private var isPlaylistDropTargeted = false

    private var containerWidth: CGFloat {
        max(containerSize.width, 320)
    }

    private var metrics: KanagawaAdaptiveMetrics {
        KanagawaAdaptiveMetrics(containerSize: containerSize)
    }

    init(summary: AlbumSummary) {
        self.browseID = summary.id
        self.initialTitle = summary.title
        self.initialSubtitle = summary.artist
        self.initialArtworkURL = summary.artworkURL
        self.isPlaylist = false
    }

    init(playlist: PlaylistSummary) {
        self.browseID = playlist.id
        self.initialTitle = playlist.title
        self.initialSubtitle = playlist.author ?? "Playlist"
        self.initialArtworkURL = playlist.artworkURL
        self.isPlaylist = true
    }

    var body: some View {
        let title = detail?.title ?? initialTitle
        let subtitle = detail?.artist ?? initialSubtitle
        let artworkURL = detail?.artworkURL ?? initialArtworkURL
        let tracks = detail?.tracks ?? []
        let otherVersions = detail?.otherVersions ?? []
        let relatedShelves = detail?.relatedShelves ?? []
        let saved = isPlaylist
            ? libraryStore.isPlaylistSaved(browseID)
            : libraryStore.isAlbumSaved(browseID)
        let allDownloaded = !tracks.isEmpty && tracks.allSatisfy { downloadStore.isDownloaded($0.id) }
        let anyDownloading = tracks.contains { downloadStore.isDownloadingOrQueued($0.id) }

        ZStack {
            ArtworkAmbientBackdrop(artworkURL: artworkURL)

            if metrics.usesTwoPaneAlbumSplit {
                duoLandscapeSplitContent(
                    title: title,
                    subtitle: subtitle,
                    artistID: detail?.artistID,
                    year: detail?.year,
                    artworkURL: artworkURL,
                    tracks: tracks,
                    otherVersions: otherVersions,
                    relatedShelves: relatedShelves,
                    saved: saved
                )
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        heroHeader(
                            title: title,
                            subtitle: subtitle,
                            artistID: detail?.artistID,
                            year: detail?.year,
                            artworkURL: artworkURL,
                            tracks: tracks,
                            saved: saved
                        )

                        if !metrics.usesSideBySideAlbumHeader,
                           let description = detail?.description,
                           !description.isEmpty {
                            Button {
                                withAnimation(.snappy) {
                                    isDescriptionExpanded.toggle()
                                }
                            } label: {
                                Text(description)
                                    .font(.footnote)
                                    .foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(isDescriptionExpanded ? nil : 3)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, metrics.horizontalPadding)
                                    .padding(.bottom, 12)
                            }
                            .buttonStyle(.plain)
                        }

                        albumBodySections(
                            tracks: tracks,
                            otherVersions: otherVersions,
                            relatedShelves: relatedShelves
                        )
                    }
                    .padding(.bottom, metrics.isWide ? 116 : 108)
                }
                #if os(macOS)
                .ignoresSafeArea(edges: .top)
                #else
                .ignoresSafeArea(edges: isPlaylist ? .top : [])
                #endif
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y > (isPlaylist ? 280 : 240)
                } action: { _, passed in
                    showsNavTitle = passed
                }
            }
        }
        .environment(\.kanagawaMetrics, metrics)
        .musicDropBorder(isPlaylist && isPlaylistDropTargeted, cornerRadius: 12)
        .dropDestination(for: MusicDragItem.self) { items, _ in
            guard isPlaylist else { return false }
            let playlist = PlaylistSummary(
                id: browseID,
                title: title,
                author: subtitle,
                artworkURL: artworkURL
            )
            return libraryStore.addDroppedItems(items, toPlaylist: playlist, playbackStore: playbackStore) {
                Task { await load() }
            }
        } isTargeted: { targeted in
            isPlaylistDropTargeted = isPlaylist && targeted
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            geometry.size
        } action: { _, size in
            guard size.width > 0, size.height > 0 else { return }
            if abs(containerSize.width - size.width) > 1 || abs(containerSize.height - size.height) > 1 {
                containerSize = size
            }
        }
        .preferredColorScheme(.dark)
        .navigationTitle(showsNavTitle ? title : "")
        #if os(macOS)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .platformTrailing) {
                Button(
                    allDownloaded ? "Downloaded" : "Download",
                    systemImage: allDownloaded ? "checkmark.circle.fill" : "arrow.down.circle"
                ) {
                    downloadStore.download(tracks: tracks)
                }
                .disabled(tracks.isEmpty || allDownloaded || anyDownloading)

                Menu {
                    if !isPlaylist {
                        MusicShareLink(
                            album: AlbumSummary(
                                id: browseID,
                                title: title,
                                artist: subtitle,
                                year: detail?.year,
                                artworkURL: artworkURL
                            )
                        )
                    }

                    Button(
                        saved ? "Remove from Library" : "Save to Library",
                        systemImage: saved ? "checkmark.circle.fill" : "plus.circle"
                    ) {
                        toggleSave(title: title, subtitle: subtitle, year: detail?.year, artworkURL: artworkURL)
                    }

                    if !tracks.isEmpty {
                        Button(
                            allDownloaded ? "Downloaded Offline" : "Download All",
                            systemImage: allDownloaded ? "checkmark.circle.fill" : "arrow.down.circle"
                        ) {
                            downloadStore.download(tracks: tracks)
                        }
                        .disabled(allDownloaded || anyDownloading)

                        Button("Shuffle", systemImage: "shuffle") {
                            let shuffled = tracks.shuffled()
                            playbackStore.play(track: shuffled[0], fromQueue: shuffled, startingAt: 0)
                        }

                        if let firstTrack = tracks.first {
                            Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                                playbackStore.playRadio(for: firstTrack)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .task(id: browseID) {
            await load()
        }
    }

    @ViewBuilder
    private func albumBodySections(
        tracks: [Track],
        otherVersions: [AlbumSummary],
        relatedShelves: [BrowseShelf]
    ) -> some View {
        if isLoading {
            ProgressView()
                .tint(.white)
                .padding(.vertical, 40)
        } else if let errorMessage {
            Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(.red)
                .padding(.horizontal, metrics.horizontalPadding)
                .padding(.vertical, 24)
        } else {
            trackList(tracks: tracks)
                .padding(.top, 12)

            if !otherVersions.isEmpty || !relatedShelves.isEmpty {
                VStack(alignment: .leading, spacing: 26) {
                    if !otherVersions.isEmpty {
                        BrowseShelfView(
                            shelf: BrowseShelf(
                                id: "album_versions_\(browseID)",
                                title: "Other Versions",
                                items: otherVersions.map { .album($0) }
                            )
                        )
                    }

                    ForEach(relatedShelves) { shelf in
                        BrowseShelfView(shelf: shelf)
                    }
                }
                .padding(.top, 28)
            }
        }
    }

    private func duoLandscapeSplitContent(
        title: String,
        subtitle: String,
        artistID: String?,
        year: String?,
        artworkURL: URL?,
        tracks: [Track],
        otherVersions: [AlbumSummary],
        relatedShelves: [BrowseShelf],
        saved: Bool
    ) -> some View {
        let metadataLine = formattedMetadataLine(year: year, tracks: tracks)
        let leftPaneWidth = max(260, min(containerWidth * 0.42, 360))
        let coverSide = min(210, max(150, containerSize.height * 0.37))

        return HStack(alignment: .top, spacing: 18) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    AsyncImage(url: artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.12)
                        }
                    }
                    .frame(width: coverSide, height: coverSide)
                    .clipShape(.rect(cornerRadius: 12))
                    .glassEffect(.clear, in: .rect(cornerRadius: 12))
                    .draggable(
                        isPlaylist
                            ? MusicDragItem.playlist(PlaylistSummary(id: browseID, title: title, author: subtitle, artworkURL: artworkURL))
                            : MusicDragItem.album(AlbumSummary(id: browseID, title: title, artist: subtitle, year: year, artworkURL: artworkURL))
                    )

                    VStack(spacing: 4) {
                        Text(title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        artistSubtitleView(subtitle: subtitle, artistID: artistID)

                        if let metadataLine {
                            Text(metadataLine)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.58))
                                .multilineTextAlignment(.center)
                        }
                    }

                    actionTrio(
                        title: title,
                        subtitle: subtitle,
                        year: year,
                        artworkURL: artworkURL,
                        tracks: tracks,
                        saved: saved,
                        compact: true
                    )

                    if let description = detail?.description, !description.isEmpty {
                        Button {
                            withAnimation(.snappy) {
                                isDescriptionExpanded.toggle()
                            }
                        } label: {
                            Text(description)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(isDescriptionExpanded ? nil : 3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 108)
            }
            .frame(width: leftPaneWidth)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    albumBodySections(
                        tracks: tracks,
                        otherVersions: otherVersions,
                        relatedShelves: relatedShelves
                    )
                }
                .padding(.bottom, 108)
            }
            .frame(maxWidth: .infinity)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > 40
            } action: { _, passed in
                showsNavTitle = passed
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
    }

    @ViewBuilder
    private func heroHeader(
        title: String,
        subtitle: String,
        artistID: String?,
        year: String?,
        artworkURL: URL?,
        tracks: [Track],
        saved: Bool
    ) -> some View {
        let metadataLine = formattedMetadataLine(year: year, tracks: tracks)

        if metrics.usesSideBySideAlbumHeader {
            let coverSide: CGFloat = containerWidth < 580 ? 180 : 240
            let heroLayout = containerWidth < 520
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                : AnyLayout(HStackLayout(alignment: .bottom, spacing: 26))

            heroLayout {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.12)
                    }
                }
                .frame(width: coverSide, height: coverSide)
                .clipShape(.rect(cornerRadius: 12))
                .glassEffect(.clear, in: .rect(cornerRadius: 12))
                .draggable(
                    isPlaylist
                        ? MusicDragItem.playlist(PlaylistSummary(id: browseID, title: title, author: subtitle, artworkURL: artworkURL))
                        : MusicDragItem.album(AlbumSummary(id: browseID, title: title, artist: subtitle, year: year, artworkURL: artworkURL))
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    wideArtistSubtitleView(subtitle: subtitle, artistID: artistID)

                    if let metadataLine {
                        Text(metadataLine)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.62))
                    }

                    if let description = detail?.description, !description.isEmpty {
                        Button {
                            withAnimation(.snappy) {
                                isDescriptionExpanded.toggle()
                            }
                        } label: {
                            Text(description)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.74))
                                .lineLimit(isDescriptionExpanded ? nil : 3)
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }

                    HStack(spacing: 12) {
                        Button {
                            guard !tracks.isEmpty else { return }
                            playbackStore.play(track: tracks[0], fromQueue: tracks, startingAt: 0)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 26)
                                .frame(height: 36)
                                .background(.white.opacity(0.14), in: .capsule)
                        }
                        .tint(Color.accentColor)
                        .buttonStyle(.plain)
                        .disabled(tracks.isEmpty)

                        Button {
                            guard !tracks.isEmpty else { return }
                            let shuffled = tracks.shuffled()
                            playbackStore.play(track: shuffled[0], fromQueue: shuffled, startingAt: 0)
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 22)
                                .frame(height: 36)
                                .background(.white.opacity(0.14), in: .capsule)
                        }
                        .tint(Color.accentColor)
                        .buttonStyle(.plain)
                        .disabled(tracks.isEmpty)

                        Button(
                            saved ? "In Library" : "Add",
                            systemImage: saved ? "checkmark" : "plus"
                        ) {
                            toggleSave(title: title, subtitle: subtitle, year: year, artworkURL: artworkURL)
                        }
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.14), in: .circle)
                        .buttonStyle(.plain)

                        Menu {
                            if !tracks.isEmpty {
                                Button("Queue Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                    playbackStore.enqueueNext(contentsOf: tracks)
                                }
                                Button("Queue Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                                    playbackStore.enqueueLast(contentsOf: tracks)
                                }
                                Divider()
                            }
                            if isPlaylist {
                                MusicShareLink(
                                    playlist: PlaylistSummary(
                                        id: browseID,
                                        title: title,
                                        author: subtitle,
                                        artworkURL: artworkURL
                                    )
                                )
                            } else {
                                MusicShareLink(
                                    album: AlbumSummary(
                                        id: browseID,
                                        title: title,
                                        artist: subtitle,
                                        year: year,
                                        artworkURL: artworkURL
                                    )
                                )
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.white.opacity(0.14), in: .circle)
                        }
                        #if os(macOS)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        #endif
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.top, isDesktopLayout ? 56 : 16)
            .padding(.bottom, 22)
        } else if isPlaylist {
            VStack(spacing: 16) {
                ZStack(alignment: .bottom) {
                    Color.clear
                        .frame(height: 360)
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
                                .init(color: .black, location: 0.58),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    VStack(spacing: 4) {
                        Text(title)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        artistSubtitleView(subtitle: subtitle, artistID: artistID)
                        if let metadataLine {
                            Text(metadataLine)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.white.opacity(0.56))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
                }

                actionTrio(
                    title: title,
                    subtitle: subtitle,
                    year: year,
                    artworkURL: artworkURL,
                    tracks: tracks,
                    saved: saved
                )
            }
            .padding(.bottom, 12)
        } else {
            VStack(spacing: 16) {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.12)
                    }
                }
                .frame(width: 256, height: 256)
                .clipShape(.rect(cornerRadius: 12))
                .glassEffect(.clear, in: .rect(cornerRadius: 12))
                .padding(.top, 10)

                VStack(spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    artistSubtitleView(subtitle: subtitle, artistID: artistID)
                    if let metadataLine {
                        Text(metadataLine)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.56))
                    }
                }
                .padding(.horizontal, 24)

                actionTrio(
                    title: title,
                    subtitle: subtitle,
                    year: year,
                    artworkURL: artworkURL,
                    tracks: tracks,
                    saved: saved
                )
            }
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private func wideArtistSubtitleView(subtitle: String, artistID: String?) -> some View {
        if let artistID, !artistID.isEmpty, !isPlaylist {
            NavigationLink(value: ArtistSummary(id: artistID, name: subtitle)) {
                HStack(spacing: 4) {
                    Text(subtitle)
                        .font(.title2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor.opacity(0.8))
                }
            }
            .buttonStyle(.plain)
        } else {
            Text(subtitle)
                .font(.title2.weight(.medium))
                .foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder
    private func artistSubtitleView(subtitle: String, artistID: String?) -> some View {
        if let artistID, !artistID.isEmpty, !isPlaylist {
            NavigationLink(value: ArtistSummary(id: artistID, name: subtitle)) {
                HStack(spacing: 4) {
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.84))
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }
            .buttonStyle(.plain)
        } else {
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.76))
                .multilineTextAlignment(.center)
        }
    }

    private func formattedMetadataLine(year: String?, tracks: [Track]) -> String? {
        var parts: [String] = []
        if let year, !year.isEmpty {
            parts.append(year)
        }
        if !tracks.isEmpty {
            parts.append("\(tracks.count) \(tracks.count == 1 ? "song" : "songs")")
            let totalSeconds = Int(tracks.compactMap(\.duration).reduce(0, +))
            if totalSeconds >= 60 {
                let hours = totalSeconds / 3600
                let minutes = (totalSeconds % 3600) / 60
                if hours > 0 {
                    parts.append("\(hours) hr \(minutes) min")
                } else {
                    parts.append("\(minutes) min")
                }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private func actionTrio(
        title: String,
        subtitle: String,
        year: String?,
        artworkURL: URL?,
        tracks: [Track],
        saved: Bool,
        compact: Bool = false
    ) -> some View {
        let buttonSide: CGFloat = compact ? 42 : 48
        let playMinWidth: CGFloat = compact ? 116 : 156

        return GlassEffectContainer(spacing: compact ? 12 : 16) {
            HStack(spacing: compact ? 12 : 16) {
                Button("Shuffle", systemImage: "shuffle") {
                    guard !tracks.isEmpty else { return }
                    let shuffled = tracks.shuffled()
                    playbackStore.play(track: shuffled[0], fromQueue: shuffled, startingAt: 0)
                }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: buttonSide, height: buttonSide)
                .glassEffect(.regular.interactive(), in: .circle)
                .buttonStyle(.tactile)
                .disabled(tracks.isEmpty)

                Button {
                    guard !tracks.isEmpty else { return }
                    playbackStore.play(track: tracks[0], fromQueue: tracks, startingAt: 0)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(minWidth: playMinWidth, minHeight: buttonSide)
                        .background(.white, in: .capsule)
                }
                .buttonStyle(.tactile)
                .disabled(tracks.isEmpty)

                Button(
                    saved ? "Saved to Library" : "Save to Library",
                    systemImage: saved ? "checkmark" : "plus"
                ) {
                    toggleSave(title: title, subtitle: subtitle, year: year, artworkURL: artworkURL)
                }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: buttonSide, height: buttonSide)
                .glassEffect(.regular.interactive(), in: .circle)
                .buttonStyle(.tactile)
            }
        }
    }

    private func trackList(tracks: [Track]) -> some View {
        let trackRowWidth = metrics.usesTwoPaneAlbumSplit ? max(280, containerWidth * 0.56) : containerWidth
        let showsWideTable = metrics.usesWideAlbumTrackTable
        let horizontalPad = metrics.usesTwoPaneAlbumSplit ? 8.0 : metrics.horizontalPadding

        return LazyVStack(spacing: 0) {
            if showsWideTable && isPlaylist && !tracks.isEmpty {
                let showsArtistColumn = trackRowWidth >= 520
                let showsAlbumColumn = trackRowWidth >= 660
                let artistColumnWidth = min(160, trackRowWidth * 0.24)
                let albumColumnWidth = min(180, trackRowWidth * 0.24)

                HStack(spacing: 12) {
                    Text("Song")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showsArtistColumn {
                        Text("Artist")
                            .frame(width: artistColumnWidth, alignment: .leading)
                    }
                    if showsAlbumColumn {
                        Text("Album")
                            .frame(width: albumColumnWidth, alignment: .leading)
                    }
                    Text("Time")
                        .frame(width: 48, alignment: .trailing)
                    Spacer()
                        .frame(width: 48)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, horizontalPad)
                .padding(.bottom, 8)

                Divider()
                    .overlay(.white.opacity(0.14))
                    .padding(.horizontal, horizontalPad)
            }

            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                trackRow(
                    track: track,
                    index: index,
                    tracks: tracks,
                    rowWidth: trackRowWidth,
                    showsWideTable: showsWideTable,
                    horizontalPad: horizontalPad
                )

                if index < tracks.count - 1 {
                    Divider()
                        .overlay(.white.opacity(0.12))
                        .padding(.leading, showsWideTable ? horizontalPad : horizontalPad + (isPlaylist ? 56 : 32))
                        .padding(.trailing, horizontalPad)
                }
            }

            if (showsWideTable || metrics.usesTwoPaneAlbumSplit),
               let summaryLine = formattedMetadataLine(year: nil, tracks: tracks) {
                Text(summaryLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.52))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPad)
                    .padding(.top, 18)
            }
        }
    }

    private func trackRow(
        track: Track,
        index: Int,
        tracks: [Track],
        rowWidth: CGFloat,
        showsWideTable: Bool,
        horizontalPad: CGFloat
    ) -> some View {
        let isDownloaded = downloadStore.isDownloaded(track.id)
        let isActiveTrack = playbackStore.currentTrack?.id == track.id

        return HStack(spacing: 12) {
            if showsWideTable {
                let showsArtistColumn = rowWidth >= 520
                let showsAlbumColumn = rowWidth >= 660
                let artistColumnWidth = min(160, rowWidth * 0.24)
                let albumColumnWidth = min(180, rowWidth * 0.24)

                if isPlaylist {
                    ZStack {
                        AsyncImage(url: track.artworkURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Color.white.opacity(0.12)
                            }
                        }
                        .frame(width: 38, height: 38)
                        .clipShape(.rect(cornerRadius: 6))

                        if isActiveTrack {
                            Color.black.opacity(0.48)
                                .frame(width: 38, height: 38)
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

                        if !showsArtistColumn {
                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if showsArtistColumn {
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                            .frame(width: artistColumnWidth, alignment: .leading)
                    }

                    if showsAlbumColumn {
                        Text(track.album ?? "")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                            .frame(width: albumColumnWidth, alignment: .leading)
                    }
                } else {
                    if isActiveTrack {
                        NowPlayingBarsIndicator(
                            isPlaying: playbackStore.isPlaying,
                            barColor: .accentColor
                        )
                        .frame(width: 24, alignment: .center)
                    } else {
                        Text("\(index + 1)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 24, alignment: .center)
                    }

                    Text(track.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isActiveTrack ? Color.accentColor : Color.white)
                        .lineLimit(1)

                    Spacer(minLength: 8)
                }

                if let trackDuration = track.duration, trackDuration > 0 {
                    Text(formatDuration(trackDuration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.56))
                        .frame(width: 48, alignment: .trailing)
                }
            } else {
                if isPlaylist {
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
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(1)
                    }
                } else {
                    if isActiveTrack {
                        NowPlayingBarsIndicator(
                            isPlaying: playbackStore.isPlaying,
                            barColor: .accentColor
                        )
                        .frame(width: 24, alignment: .center)
                    } else {
                        Text("\(index + 1)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 24, alignment: .center)
                    }

                    Text(track.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isActiveTrack ? Color.accentColor : Color.white)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if metrics.isWide, let trackDuration = track.duration, trackDuration > 0 {
                    Text(formatDuration(trackDuration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.56))
                }
            }

            if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }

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
        .padding(.horizontal, horizontalPad)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            playbackStore.play(track: track, fromQueue: tracks, startingAt: index)
        }
        .draggable(MusicDragItem.track(track))
        .contextMenu {
            TrackMenuItems(track: track)
        }
    }

    private var isDesktopLayout: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func toggleSave(title: String, subtitle: String, year: String?, artworkURL: URL?) {
        if isPlaylist {
            libraryStore.toggleSavePlaylist(
                PlaylistSummary(id: browseID, title: title, author: subtitle, artworkURL: artworkURL)
            )
        } else {
            libraryStore.toggleSaveAlbum(
                AlbumSummary(id: browseID, title: title, artist: subtitle, year: year, artworkURL: artworkURL)
            )
        }
    }

    private func load() async {
        recordVisit(
            title: initialTitle,
            subtitle: initialSubtitle,
            year: nil,
            artworkURL: initialArtworkURL
        )

        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await playbackStore.backend.fetchAlbum(browseID: browseID)
            detail = loaded
            recordVisit(
                title: loaded.title,
                subtitle: loaded.artist,
                year: loaded.year,
                artworkURL: loaded.artworkURL ?? initialArtworkURL
            )
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func recordVisit(title: String, subtitle: String, year: String?, artworkURL: URL?) {
        if isPlaylist {
            libraryStore.recordView(
                playlist: PlaylistSummary(
                    id: browseID,
                    title: title,
                    author: subtitle,
                    artworkURL: artworkURL
                )
            )
        } else {
            libraryStore.recordView(
                album: AlbumSummary(
                    id: browseID,
                    title: title,
                    artist: subtitle,
                    year: year,
                    artworkURL: artworkURL
                )
            )
        }
    }
}
