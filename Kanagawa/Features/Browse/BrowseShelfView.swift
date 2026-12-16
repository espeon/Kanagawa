import KanagawaCore
import KanagawaDesign
import SwiftUI

struct BrowseShelfView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore

    let shelf: BrowseShelf

    @State private var hoveredQuickPickID: String?

    private var horizontalPad: CGFloat {
        #if os(macOS)
        28
        #else
        20
        #endif
    }

    private var cardSpacing: CGFloat {
        #if os(macOS)
        18
        #else
        14
        #endif
    }

    private var squareSize: CGFloat {
        #if os(macOS)
        176
        #else
        152
        #endif
    }

    private var circleSize: CGFloat {
        #if os(macOS)
        156
        #else
        140
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                if quickPickTracks != nil {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        #if os(macOS)
                        .font(.title3.weight(.semibold))
                        #else
                        .font(.headline.weight(.semibold))
                        #endif
                        .foregroundStyle(.primary)
                }

                Text(shelf.title)
                    #if os(macOS)
                    .font(.title2.weight(.bold))
                    .tracking(-0.4)
                    #else
                    .font(.title3.weight(.bold))
                    #endif
            }
            .padding(.horizontal, horizontalPad)

            if let tracks = quickPickTracks {
                quickPicksGrid(tracks: tracks)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: cardSpacing) {
                        ForEach(shelf.items) { item in
                            browseCard(for: item)
                        }
                    }
                    .padding(.horizontal, horizontalPad)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private var isVideoOrUGCShelf: Bool {
        let normalized = shelf.title.lowercased()
        if normalized.contains("video") || normalized.contains("live performance") {
            return true
        }
        let songs = shelf.items.compactMap { item -> Track? in
            if case let .song(track) = item { return track }
            return nil
        }
        if !songs.isEmpty && songs.filter(\.isVideoOrUGC).count * 2 >= songs.count {
            return true
        }
        return false
    }

    private var quickPickTracks: [Track]? {
        guard !isVideoOrUGCShelf else { return nil }
        let songs = shelf.items.compactMap { item -> Track? in
            if case let .song(track) = item { return track }
            return nil
        }
        let normalized = shelf.title.lowercased()
        let isQuickPicksTitle = normalized.contains("quick picks") || normalized.contains("start radio")
        if songs.count == shelf.items.count, (songs.count >= 8 || (isQuickPicksTitle && songs.count >= 6)) {
            return songs
        }
        return nil
    }

    private func quickPicksGrid(tracks: [Track]) -> some View {
        #if os(macOS)
        let rowCount = 4
        let tileWidth: CGFloat = 310
        #else
        let rowCount = 3
        let tileWidth: CGFloat = 280
        #endif
        let rows = Array(repeating: GridItem(.fixed(60), spacing: 8), count: rowCount)

        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: rows, spacing: 14) {
                ForEach(tracks) { track in
                    let isHovered = hoveredQuickPickID == track.id
                    let isSaved = libraryStore.isTrackSaved(track.id)

                    Button {
                        playbackStore.playRadio(for: track)
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                AsyncImage(url: track.artworkURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Color.secondary.opacity(0.2)
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(.rect(cornerRadius: 7))

                                if isHovered {
                                    Color.black.opacity(0.45)
                                        .clipShape(.rect(cornerRadius: 7))
                                    Image(systemName: "play.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 48, height: 48)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Text(track.album.map { "\(track.artist) • \($0)" } ?? track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(width: tileWidth, alignment: .leading)
                        .background(
                            isHovered ? Color.primary.opacity(0.08) : Color.clear,
                            in: .rect(cornerRadius: 10)
                        )
                    }
                    .buttonStyle(.tactile)
                    .onHover { hovering in
                        hoveredQuickPickID = hovering ? track.id : (hoveredQuickPickID == track.id ? nil : hoveredQuickPickID)
                    }
                    .contextMenu {
                        let isDisliked = libraryStore.isTrackDisliked(track.id)
                        Button(
                            isSaved ? "Remove from Library" : "Add to Library",
                            systemImage: isSaved ? "heart.fill" : "heart"
                        ) {
                            libraryStore.toggleSaveTrack(track)
                        }
                        Button(
                            isDisliked ? "Remove Dislike" : "Dislike",
                            systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                        ) {
                            libraryStore.toggleDislikeTrack(track)
                        }
                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                            playbackStore.enqueueNext(track)
                        }
                        MusicShareLink(track: track)
                    }
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func browseCard(for item: BrowseItem) -> some View {
        switch item {
        case let .song(track):
            Button {
                if isVideoOrUGCShelf || track.isVideoOrUGC {
                    let shelfSongs = shelf.items.compactMap { entry -> Track? in
                        if case let .song(candidate) = entry { return candidate }
                        return nil
                    }
                    if shelfSongs.count > 1 {
                        let index = shelfSongs.firstIndex(of: track) ?? 0
                        playbackStore.play(track: track, fromQueue: shelfSongs, startingAt: index, startRadio: false)
                    } else {
                        playbackStore.play(track: track, startRadio: false)
                    }
                } else {
                    playbackStore.playRadio(for: track)
                }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    artworkImage(url: track.artworkURL, isCircle: false)
                        .macHoverCard(showsPlayBadge: true)
                    Text(track.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: squareSize, alignment: .leading)
            }
            .buttonStyle(.tactile)
            .contextMenu {
                MusicShareLink(track: track)
            }

        case let .album(album):
            NavigationLink(value: album) {
                VStack(alignment: .leading, spacing: 7) {
                    artworkImage(url: album.artworkURL, isCircle: false)
                        .macHoverCard()
                    Text(album.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(album.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: squareSize, alignment: .leading)
            }
            .buttonStyle(.tactile)
            .contextMenu {
                MusicShareLink(album: album)
            }

        case let .artist(artist):
            let isArtistSaved = libraryStore.isArtistSaved(artist.id)
            NavigationLink(value: artist) {
                VStack(alignment: .center, spacing: 7) {
                    artworkImage(url: artist.artworkURL, isCircle: true)
                        .macHoverCard(isCircle: true)
                    Text(artist.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle = artist.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: circleSize)
            }
            .buttonStyle(.tactile)
            .contextMenu {
                Button(
                    isArtistSaved ? "Remove Artist from Library" : "Like Artist",
                    systemImage: isArtistSaved ? "heart.fill" : "heart"
                ) {
                    libraryStore.toggleSaveArtist(artist)
                }
                MusicShareLink(artist: artist)
            }

        case let .playlist(playlist):
            NavigationLink(value: playlist) {
                VStack(alignment: .leading, spacing: 7) {
                    artworkImage(url: playlist.artworkURL, isCircle: false)
                        .macHoverCard()
                    Text(playlist.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let author = playlist.author, !author.isEmpty {
                        Text(author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: squareSize, alignment: .leading)
            }
            .buttonStyle(.tactile)
        }
    }

    @ViewBuilder
    private func artworkImage(url: URL?, isCircle: Bool) -> some View {
        let size: CGFloat = isCircle ? circleSize : squareSize
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
        .glassEffect(.clear, in: isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
    }
}

private struct MacHoverCardModifier: ViewModifier {
    let showsPlayBadge: Bool
    let isCircle: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .overlay(alignment: .bottomLeading) {
                if showsPlayBadge && isHovered {
                    Image(systemName: "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(10)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .shadow(
                color: .black.opacity(isHovered ? 0.30 : 0.10),
                radius: isHovered ? 12 : 4,
                y: isHovered ? 6 : 2
            )
            .scaleEffect(isHovered ? 1.025 : 1.0)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : KanagawaSprings.state, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
        #else
        content
        #endif
    }
}

extension View {
    func macHoverCard(showsPlayBadge: Bool = false, isCircle: Bool = false) -> some View {
        modifier(MacHoverCardModifier(showsPlayBadge: showsPlayBadge, isCircle: isCircle))
    }

    func withBrowseDestinations() -> some View {
        navigationDestination(for: AlbumSummary.self) { album in
            AlbumDetailView(summary: album)
        }
        .navigationDestination(for: PlaylistSummary.self) { playlist in
            AlbumDetailView(playlist: playlist)
        }
        .navigationDestination(for: ArtistSummary.self) { artist in
            ArtistDetailView(summary: artist)
        }
        .navigationDestination(for: DiscographyRoute.self) { route in
            DiscographyGridView(route: route)
        }
    }
}
