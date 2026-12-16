import KanagawaCore
import KanagawaDesign
import SwiftUI

struct NowPlayingSheet: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(LyricsTranslationStore.self) private var translationStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("scrubberStyle") private var scrubberStyleRaw: String = ScrubberStyle.apple.rawValue
    @AppStorage("scrubberEasterEggUnlocked") private var scrubberEasterEggUnlocked = false
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false

    var onDismiss: (() -> Void)? = nil
    var onOpenArtist: ((Track) -> Void)? = nil
    var onOpenAlbum: ((Track) -> Void)? = nil

    @Namespace private var modeNamespace
    @State private var previousMode: NowPlayingMode = .artwork
    @State private var dismissDragOffset: CGFloat = 0
    @State private var styleToggleCount = 0
    @State private var isEQPresented = false
    @State private var isMacVolumePresented = false
    @State private var hoveredMacControl: String?
    @State private var isLanguagePopoverPresented = false
    @State private var suppressNextTranslateTap = false

    private func closeSheet() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    private var activeScrubberStyle: ScrubberStyle {
        ScrubberStyle(rawValue: scrubberStyleRaw) ?? .apple
    }

    private var modeAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.state
    }

    private let ink: Color = .white

    var body: some View {
        let track = playbackStore.currentTrack
        let mode = playbackStore.activeNowPlayingMode

        ZStack {
            DreamyBackdrop(artworkURL: track?.artworkURL, isActive: true)

            GeometryReader { proxy in
                #if os(macOS)
                macFullscreenStage(track: track, mode: mode, size: proxy.size)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .animation(modeAnimation, value: mode)
                #else
                let isLandscape = proxy.size.width > proxy.size.height
                let isTallLandscape = isLandscape && proxy.size.height >= 560 && proxy.size.width >= 760

                Group {
                    if isTallLandscape {
                        ipadLandscapeStage(
                            track: track,
                            mode: mode,
                            size: proxy.size,
                            safeAreaInsets: proxy.safeAreaInsets
                        )
                    } else if isLandscape {
                        landscapeStage(
                            track: track,
                            mode: mode,
                            size: proxy.size,
                            safeAreaInsets: proxy.safeAreaInsets
                        )
                        .padding(.horizontal, 26)
                    } else {
                        portraitStage(track: track, mode: mode, size: proxy.size)
                            .padding(.horizontal, 26)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(modeAnimation, value: mode)
                #endif
            }

            #if os(macOS)
            VStack {
                HStack {
                    Button {
                        closeSheet()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.86))
                            .frame(width: 34, height: 34)
                            .background(ink.opacity(0.14), in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close Now Playing")

                    Spacer()
                }
                .padding(.top, 20)
                .padding(.leading, 18)

                Spacer()
            }
            #endif
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .offset(y: max(dismissDragOffset, -24))
        #if os(iOS)
        .simultaneousGesture(dismissDragGesture)
        #endif
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: styleToggleCount)
        .sheet(isPresented: $isEQPresented) {
            NavigationStack {
                EQSheetView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isEQPresented = false }
                        }
                    }
            }
        }
        .onChange(of: playbackStore.activeNowPlayingMode) { oldMode, _ in
            previousMode = oldMode
        }
    }

    private var grabberHeader: some View {
        #if os(iOS)
        HStack {
            Button("Dismiss Now Playing", systemImage: "chevron.down") {
                closeSheet()
            }
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.horizontal, 12)
        .overlay {
            Capsule()
                .fill(ink.opacity(0.38))
                .frame(width: 38, height: 5)
                .allowsHitTesting(false)
        }
        #else
        EmptyView()
        #endif
    }

    #if os(macOS)
    private func macFullscreenStage(track: Track?, mode: NowPlayingMode, size: CGSize) -> some View {
        let scale = min(max(min(size.width / 1440, size.height / 820), 0.85), 1.85)
        let horizontalPad = max(44, size.width * 0.06)
        let columnSpacing = max(52, size.width * 0.06)
        let usableWidth = max(320, size.width - horizontalPad * 2)
        let usableHeight = max(360, size.height - 96)
        let showsSidePanel = (mode == .lyrics || mode == .queue || mode == .dj)
        let controlsReserve = 155 * scale
        let maxArtWidth = usableWidth * (showsSidePanel ? 0.38 : 0.56)
        let artworkSide = max(240, min(usableHeight - controlsReserve, maxArtWidth, 800))
        let availableSideWidth = max(280, usableWidth - artworkSide - columnSpacing)
        let sidePanelWidth = min(availableSideWidth, 620 * scale)

        return HStack(alignment: .center, spacing: columnSpacing) {
            VStack(alignment: .leading, spacing: 14 * scale) {
                artworkImage(track: track)
                    .frame(width: artworkSide, height: artworkSide)
                    .contextMenu {
                        MacNowPlayingMoreMenuItems(isEQPresented: $isEQPresented)
                    }

                HStack(alignment: .center, spacing: 10 * scale) {
                    VStack(alignment: .leading, spacing: 2 * scale) {
                        MarqueeText(track?.title ?? "Not Playing", font: .system(size: 19 * scale, weight: .bold))
                            .foregroundStyle(ink)
                        Text(track?.artist ?? "")
                            .font(.system(size: 14.5 * scale, weight: .regular))
                            .foregroundStyle(ink.opacity(0.72))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let currentTrack = track {
                        let isDisliked = libraryStore.isTrackDisliked(currentTrack.id)
                        let isLiked = libraryStore.isTrackSaved(currentTrack.id)
                        let likeSide = 30 * scale
                        HStack(spacing: 4 * scale) {
                            Button {
                                libraryStore.toggleDislikeTrack(currentTrack)
                            } label: {
                                Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                    .font(.system(size: 14 * scale, weight: .semibold))
                                    .foregroundStyle(isDisliked ? Color.accentColor : ink.opacity(0.78))
                                    .frame(width: likeSide, height: likeSide)
                                    .background(hoveredMacControl == "dislike" ? ink.opacity(0.12) : .clear, in: .circle)
                                    .contentShape(.circle)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredMacControl = hovering ? "dislike" : (hoveredMacControl == "dislike" ? nil : hoveredMacControl)
                            }
                            .accessibilityLabel(isDisliked ? "Remove Dislike" : "Dislike")

                            Button {
                                libraryStore.toggleSaveTrack(currentTrack)
                            } label: {
                                Image(systemName: isLiked ? "heart.fill" : "heart")
                                    .font(.system(size: 15 * scale, weight: .semibold))
                                    .foregroundStyle(isLiked ? Color.accentColor : ink.opacity(0.78))
                                    .frame(width: likeSide, height: likeSide)
                                    .background(hoveredMacControl == "like" ? ink.opacity(0.12) : .clear, in: .circle)
                                    .contentShape(.circle)
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                hoveredMacControl = hovering ? "like" : (hoveredMacControl == "like" ? nil : hoveredMacControl)
                            }
                            .accessibilityLabel(isLiked ? "Remove from Library" : "Like")
                        }
                    }
                }

                MacNowPlayingScrubber(scale: scale, ink: ink)

                macFullscreenControlsRow(scale: scale)
            }
            .frame(width: artworkSide)

            if showsSidePanel {
                Group {
                    if mode == .lyrics {
                        lyricsStage(scale: scale, fadeOutPlayedLines: true)
                    } else if mode == .dj {
                        DJView()
                    } else {
                        QueueView()
                    }
                }
                .frame(width: sidePanelWidth, height: usableHeight)
                .clipped()
                .transition(.opacity)
            }
        }
        .padding(.horizontal, horizontalPad)
        .frame(width: size.width, height: size.height, alignment: .center)
    }

    private func macFullscreenControlsRow(scale: CGFloat) -> some View {
        @Bindable var store = playbackStore
        let secondaryFont = Font.system(size: 14.5 * scale, weight: .semibold)
        let secondarySide = 30 * scale

        return ZStack {
            HStack(spacing: 22 * scale) {
                Button("Previous Track", systemImage: "backward.fill") {
                    playbackStore.previousTrack()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 20 * scale, weight: .semibold))
                .buttonStyle(.tactile)

                Button(
                    playbackStore.isPlaying ? "Pause" : "Play",
                    systemImage: playbackStore.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    playbackStore.togglePlayPause()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 26 * scale, weight: .bold))
                .frame(width: 34 * scale, height: 34 * scale)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.tactile)

                Button("Next Track", systemImage: "forward.fill") {
                    playbackStore.nextTrack()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 20 * scale, weight: .semibold))
                .buttonStyle(.tactile)
            }
            .foregroundStyle(ink)

            HStack(spacing: 0) {
                Button {
                    isMacVolumePresented.toggle()
                } label: {
                    Image(systemName: macVolumeSymbol)
                        .font(secondaryFont)
                        .foregroundStyle(isMacVolumePresented ? ink : ink.opacity(0.78))
                        .frame(width: secondarySide, height: secondarySide)
                        .background(
                            (isMacVolumePresented || hoveredMacControl == "volume")
                                ? ink.opacity(isMacVolumePresented ? 0.22 : 0.12)
                                : .clear,
                            in: .circle
                        )
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredMacControl = hovering ? "volume" : (hoveredMacControl == "volume" ? nil : hoveredMacControl)
                }
                .popover(isPresented: $isMacVolumePresented, arrowEdge: .top) {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $store.volume, in: 0...1)
                            .frame(width: 140)
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Spacer()

                HStack(spacing: 6 * scale) {
                    if playbackStore.activeNowPlayingMode == .lyrics {
                        translationToggleButton(scale: scale)
                    }

                    modeToggleButton(
                        .lyrics,
                        label: "Lyrics",
                        systemImage: playbackStore.activeNowPlayingMode == .lyrics ? "quote.bubble.fill" : "quote.bubble",
                        scale: scale
                    )

                    if developerModeEnabled {
                        modeToggleButton(
                            .dj,
                            label: "DJ",
                            systemImage: "sparkles",
                            scale: scale
                        )
                    }

                    modeToggleButton(
                        .queue,
                        label: "Up Next",
                        systemImage: "list.bullet",
                        scale: scale
                    )
                }
            }
        }
        .padding(.top, 2)
    }

    private var macVolumeSymbol: String {
        let v = playbackStore.volume
        if v <= 0.01 { return "speaker.slash.fill" }
        if v < 0.34 { return "speaker.wave.1.fill" }
        if v < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
    #endif

    private func ipadLandscapeStage(
        track: Track?,
        mode: NowPlayingMode,
        size: CGSize,
        safeAreaInsets: EdgeInsets
    ) -> some View {
        let scale = min(max(min(size.width / 1180, size.height / 760), 0.85), 1.45)
        let horizontalPad = max(36, size.width * 0.055)
        let columnSpacing = max(40, size.width * 0.05)
        let targetVerticalMargin = max(28, safeAreaInsets.bottom + 8)
        let topPadding = max(18, targetVerticalMargin - safeAreaInsets.top)
        let bottomPadding = max(12, targetVerticalMargin - safeAreaInsets.bottom)
        let usableWidth = max(320, size.width - horizontalPad * 2)
        let usableHeight = max(360, size.height - topPadding - bottomPadding - 24)
        let showsSidePanel = (mode == .lyrics || mode == .queue || mode == .dj)
        let controlsReserve = 230 * scale
        let maxArtWidth = usableWidth * (showsSidePanel ? 0.38 : 0.52)
        let artworkSide = max(220, min(usableHeight - controlsReserve, maxArtWidth, 640))
        let availableSideWidth = max(260, usableWidth - artworkSide - columnSpacing)
        let sidePanelWidth = min(availableSideWidth, 560 * scale)

        return ZStack(alignment: .top) {
            HStack(alignment: .center, spacing: columnSpacing) {
                VStack(alignment: .leading, spacing: 12 * scale) {
                    artworkImage(track: track)
                        .frame(width: artworkSide, height: artworkSide)

                    metadataRow(track: track, scale: scale)

                    scrubberControl

                    transportControlsView(scale: min(scale, 1.12))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6 * scale)

                    volumeRow

                    bottomBarView(scale: scale, edgePadding: 0)
                        .padding(.top, 2)
                }
                .frame(width: artworkSide)

                if showsSidePanel {
                    Group {
                        if mode == .lyrics {
                            lyricsStage(scale: scale, fadeOutPlayedLines: true)
                        } else if mode == .dj {
                            DJView()
                        } else {
                            QueueView()
                        }
                    }
                    .frame(width: sidePanelWidth, height: usableHeight)
                    .clipped()
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(width: size.width, height: size.height, alignment: .center)

            grabberHeader
        }
    }

    private func landscapeStage(
        track: Track?,
        mode: NowPlayingMode,
        size: CGSize,
        safeAreaInsets: EdgeInsets
    ) -> some View {
        let targetVerticalMargin = max(28, safeAreaInsets.bottom + 8)
        let topPadding = max(0, targetVerticalMargin - safeAreaInsets.top)
        let bottomPadding = max(0, targetVerticalMargin - safeAreaInsets.bottom)

        return ZStack(alignment: .top) {
            HStack(alignment: .center, spacing: 36) {
                artworkImage(track: track)
                    .frame(maxWidth: min(size.width * 0.42, max(160, size.height - targetVerticalMargin * 2)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                VStack(spacing: 0) {
                    ZStack {
                        if mode == .artwork {
                            VStack(spacing: 0) {
                                Spacer(minLength: 4)
                                metadataRow(track: track)
                                scrubberControl
                                    .padding(.top, 14)
                                Spacer(minLength: 8)
                                transportControls
                                Spacer(minLength: 8)
                                volumeRow
                                Spacer(minLength: 4)
                            }
                            .transition(artworkControlsTransition)
                        } else if mode == .lyrics {
                            lyricsStage()
                                .transition(stageTransition(for: .lyrics))
                        } else if mode == .dj {
                            DJView()
                                .transition(stageTransition(for: .dj))
                        } else if mode == .queue {
                            QueueView()
                                .transition(stageTransition(for: .queue))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomBar
                        .padding(.top, 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            grabberHeader
        }
    }

    private func portraitStage(track: Track?, mode: NowPlayingMode, size: CGSize) -> some View {
        VStack(spacing: 0) {
            grabberHeader

            if mode == .artwork {
                VStack(spacing: 0) {
                    Spacer(minLength: 12)

                    artworkImage(track: track)
                        .frame(maxWidth: min(size.width - 52, 360))
                        .layoutPriority(1)

                    Spacer(minLength: 20)

                    metadataRow(track: track)

                    VStack(spacing: 0) {
                        scrubberControl
                            .padding(.top, 16)

                        transportControls
                            .padding(.vertical, 26)

                        volumeRow
                    }
                    .transition(artworkControlsTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                compactTrackHeader(track: track)

                ZStack {
                    if mode == .lyrics {
                        lyricsStage()
                            .transition(stageTransition(for: .lyrics))
                    } else if mode == .dj {
                        DJView()
                            .transition(stageTransition(for: .dj))
                    } else if mode == .queue {
                        QueueView()
                            .transition(stageTransition(for: .queue))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            bottomBar
                .padding(.top, mode == .artwork ? 18 : 10)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artworkImage(track: Track?) -> some View {
        let isPlaying = playbackStore.isPlaying

        return AsyncImage(url: track?.artworkURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ink.opacity(0.12)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .matchedIf(!reduceMotion, id: "np-artwork", in: modeNamespace)
        .shadow(
            color: .black.opacity(isPlaying ? 0.42 : 0.22),
            radius: isPlaying ? 28 : 12,
            y: isPlaying ? 14 : 6
        )
        .scaleEffect(isPlaying ? 1.0 : 0.84)
        .animation(
            reduceMotion ? nil : KanagawaSprings.state,
            value: isPlaying
        )
    }

    private func metadataRow(track: Track?, scale: CGFloat = 1.0) -> some View {
        let titleFont: Font = scale == 1.0 ? .title3.weight(.bold) : .system(size: 19 * scale, weight: .bold)
        let subtitleFont: Font = scale == 1.0 ? .body : .system(size: 14.5 * scale)
        let iconSide: CGFloat = scale == 1.0 ? 32 : max(30, 32 * scale)
        #if os(iOS)
        let hitSide: CGFloat = scale == 1.0 ? 44 : iconSide
        #else
        let hitSide = iconSide
        #endif

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                MarqueeText(track?.title ?? "Not Playing", font: titleFont)
                    .foregroundStyle(ink)

                subtitleLinks(track: track, font: subtitleFont)

                if let message = playbackStore.failureMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .matchedIf(!reduceMotion, id: "np-metadata", in: modeNamespace, properties: .position)

            if let track {
                let isDisliked = libraryStore.isTrackDisliked(track.id)
                Button {
                    libraryStore.toggleDislikeTrack(track)
                } label: {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .font(scale == 1.0 ? .title3.weight(.semibold) : .system(size: 14 * scale, weight: .semibold))
                        .foregroundStyle(isDisliked ? Color.accentColor : ink.opacity(0.86))
                        .frame(width: iconSide, height: iconSide)
                        .background(ink.opacity(0.14), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .frame(width: hitSide, height: hitSide)
                .contentShape(Rectangle())
                .accessibilityLabel(isDisliked ? "Remove Dislike" : "Dislike")

                let isLiked = libraryStore.isTrackSaved(track.id)
                Button {
                    libraryStore.toggleSaveTrack(track)
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(scale == 1.0 ? .title3.weight(.semibold) : .system(size: 15 * scale, weight: .semibold))
                        .foregroundStyle(isLiked ? Color.accentColor : ink.opacity(0.86))
                        .frame(width: iconSide, height: iconSide)
                        .background(ink.opacity(0.14), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .frame(width: hitSide, height: hitSide)
                .contentShape(Rectangle())
                .accessibilityLabel(isLiked ? "Remove from Library" : "Like")
            }

            moreMenu
                .matchedIf(!reduceMotion, id: "np-more", in: modeNamespace, properties: .position)
        }
    }

    @ViewBuilder
    private func subtitleLinks(track: Track?, font: Font) -> some View {
        if let track {
            let canOpenArtist = onOpenArtist != nil && !track.artist.isEmpty && track.artist != "Unknown Artist"
            let albumName = track.album.flatMap { $0.isEmpty ? nil : $0 }
            let canOpenAlbum = onOpenAlbum != nil && albumName != nil

            HStack(spacing: 4) {
                if canOpenArtist {
                    Button {
                        onOpenArtist?(track)
                    } label: {
                        Text(track.artist)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(track.artist)
                        .lineLimit(1)
                }

                if canOpenAlbum, let albumName {
                    Text("·")
                        .foregroundStyle(ink.opacity(0.45))

                    Button {
                        onOpenAlbum?(track)
                    } label: {
                        Text(albumName)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(font)
            .foregroundStyle(ink.opacity(0.68))
        } else {
            Text("")
                .font(font)
        }
    }

    private var moreMenu: some View {
        NowPlayingMoreMenu(
            ink: ink,
            isEQPresented: $isEQPresented,
            onOpenArtist: onOpenArtist,
            onOpenAlbum: onOpenAlbum
        )
    }

    private var scrubberControl: some View {
        NowPlayingScrubberControl(
            activeScrubberStyle: activeScrubberStyle,
            scrubberEasterEggUnlocked: scrubberEasterEggUnlocked,
            scrubberStyleRaw: $scrubberStyleRaw,
            styleToggleCount: $styleToggleCount
        )
    }

    private var transportControls: some View {
        transportControlsView(scale: 1.0)
    }

    private func transportControlsView(scale: CGFloat) -> some View {
        HStack(spacing: 44 * scale) {
            Button("Previous Track", systemImage: "backward.fill") {
                playbackStore.previousTrack()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 30 * scale, weight: .semibold))
            .frame(width: 44 * scale, height: 44 * scale)

            Button(
                playbackStore.isPlaying ? "Pause" : "Play",
                systemImage: playbackStore.isPlaying ? "pause.fill" : "play.fill"
            ) {
                playbackStore.togglePlayPause()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 48 * scale, weight: .bold))
            .frame(width: 56 * scale, height: 56 * scale)
            .contentTransition(.symbolEffect(.replace))

            Button("Next Track", systemImage: "forward.fill") {
                playbackStore.nextTrack()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 30 * scale, weight: .semibold))
            .frame(width: 44 * scale, height: 44 * scale)
        }
        .foregroundStyle(ink)
    }

    @ViewBuilder
    private var volumeRow: some View {
        #if os(iOS)
        SystemVolumeSlider()
        #endif
    }

    private func compactTrackHeader(track: Track?) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: track?.artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ink.opacity(0.15)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 8))
            .matchedIf(!reduceMotion, id: "np-artwork", in: modeNamespace)

            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(track?.title ?? "Not Playing", font: .headline.weight(.semibold))
                    .foregroundStyle(ink)
                subtitleLinks(track: track, font: .subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .matchedIf(!reduceMotion, id: "np-metadata", in: modeNamespace, properties: .position)

            if let track {
                let isDisliked = libraryStore.isTrackDisliked(track.id)
                Button {
                    libraryStore.toggleDislikeTrack(track)
                } label: {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(isDisliked ? Color.accentColor : ink.opacity(0.86))
                        .frame(width: 32, height: 32)
                        .background(ink.opacity(0.14), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(isDisliked ? "Remove Dislike" : "Dislike")

                let isLiked = libraryStore.isTrackSaved(track.id)
                Button {
                    libraryStore.toggleSaveTrack(track)
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(isLiked ? Color.accentColor : ink.opacity(0.86))
                        .frame(width: 32, height: 32)
                        .background(ink.opacity(0.14), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(isLiked ? "Remove from Library" : "Like")
            }

            moreMenu
                .matchedIf(!reduceMotion, id: "np-more", in: modeNamespace, properties: .position)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func lyricsStage(scale: CGFloat = 1.0, fadeOutPlayedLines: Bool = false) -> some View {
        if playbackStore.isLoadingLyrics {
            ProgressView("Loading Lyrics…")
                .tint(ink)
                .foregroundStyle(ink.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result = playbackStore.lyricsResult {
            if result.isSynced {
                NowPlayingSyncedLyricsView(
                    lines: result.lines,
                    scale: scale,
                    fadeOutPlayedLines: fadeOutPlayedLines,
                    attributionText: result.source.attributionText
                )
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20 * scale) {
                        Text(result.plainText)
                            .font(.system(size: 30 * scale, weight: .bold))
                            .lineSpacing(10 * scale)
                            .foregroundStyle(ink.opacity(0.88))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if let trackID = playbackStore.currentTrack?.id,
                           let translatedPlain = translationStore.plainTranslation(for: trackID),
                           !translatedPlain.isEmpty {
                            Divider()
                                .overlay(ink.opacity(0.2))

                            Text(translatedPlain)
                                .font(.system(size: 20 * scale, weight: .medium))
                                .lineSpacing(7 * scale)
                                .foregroundStyle(ink.opacity(0.7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let error = translationStore.lastErrorMessage, translationStore.config.isEnabled {
                            Text(error)
                                .font(.system(size: 12 * scale, weight: .regular))
                                .foregroundStyle(.red.opacity(0.9))
                        }

                        Text(result.source.attributionText)
                            .font(.system(size: 12 * scale, weight: .regular))
                            .foregroundStyle(ink.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 24 * scale)
                }
            }
        } else {
            ContentUnavailableView(
                "No Lyrics Found",
                systemImage: "quote.bubble",
                description: Text("Neither Apple Music, PetitLyrics, YouTube Music, nor LRCLIB had lyrics for this track.")
            )
            .foregroundStyle(ink)
        }
    }

    private var bottomBar: some View {
        bottomBarView(scale: 1.0, edgePadding: 18)
    }

    private func bottomBarView(scale: CGFloat, edgePadding: CGFloat) -> some View {
        ZStack(alignment: .top) {
            #if os(iOS)
            AirPlayRouteButton()
            #endif

            HStack {
                HStack(spacing: 10 * scale) {
                    modeToggleButton(
                        .lyrics,
                        label: "Lyrics",
                        systemImage: playbackStore.activeNowPlayingMode == .lyrics ? "quote.bubble.fill" : "quote.bubble",
                        scale: scale
                    )

                    if playbackStore.activeNowPlayingMode == .lyrics {
                        translationToggleButton(scale: scale)
                    }
                }
                .padding(.leading, edgePadding)

                Spacer()

                HStack(spacing: 10 * scale) {
                    if developerModeEnabled {
                        modeToggleButton(
                            .dj,
                            label: "DJ",
                            systemImage: "sparkles",
                            scale: scale
                        )
                    }

                    modeToggleButton(
                        .queue,
                        label: "Up Next",
                        systemImage: "list.bullet",
                        scale: scale
                    )
                }
                .padding(.trailing, edgePadding)
            }
        }
    }

    @ViewBuilder
    private func translationToggleButton(scale: CGFloat = 1.0) -> some View {
        let isActive = translationStore.config.isEnabled
        let side = (scale == 1.0 ? 31 : 25 * scale)
        #if os(iOS)
        let hitSide: CGFloat = scale == 1.0 ? 44 : side
        #else
        let hitSide = side
        #endif
        let hoverKey = "translate"
        let isHovered = scale != 1.0 && hoveredMacControl == hoverKey

        let labelView = Group {
            if translationStore.isTranslating {
                ProgressView()
                    .controlSize(.mini)
                    .tint(ink)
            } else {
                Image(systemName: "translate")
            }
        }
        .font(scale == 1.0 ? .system(size: 14.5, weight: .medium) : .system(size: 12 * scale, weight: .medium))
        .foregroundStyle(ink.opacity(isActive ? 0.68 : (scale == 1.0 ? 0.42 : 0.48)))
        .frame(width: side, height: side)
        .background(
            isActive
                ? AnyShapeStyle(ink.opacity(0.13))
                : (isHovered ? AnyShapeStyle(ink.opacity(0.08)) : AnyShapeStyle(.clear)),
            in: .circle
        )
        .contentShape(.circle)

        #if os(iOS)
        Menu {
            Section("Target Language") {
                ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                    Button {
                        withAnimation(modeAnimation) {
                            translationStore.selectTargetLanguage(lang.code)
                        }
                    } label: {
                        if lang.code == translationStore.config.targetLanguageCode {
                            Label(lang.label, systemImage: "checkmark")
                        } else {
                            Text(lang.label)
                        }
                    }
                }
            }
        } label: {
            labelView
        } primaryAction: {
            withAnimation(modeAnimation) {
                translationStore.toggleEnabled()
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: hitSide, height: hitSide)
        .contentShape(Rectangle())
        .accessibilityLabel("Translate Lyrics")
        .accessibilityHint("Long press to choose target language")
        #else
        Button {
            if suppressNextTranslateTap {
                suppressNextTranslateTap = false
                return
            }
            withAnimation(modeAnimation) {
                translationStore.toggleEnabled()
            }
        } label: {
            labelView
        }
        .buttonStyle(.tactile)
        .frame(width: hitSide, height: hitSide)
        .contentShape(Rectangle())
        .accessibilityLabel("Translate Lyrics")
        .accessibilityHint("Long press or right-click to choose target language")
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4)
                .onEnded { _ in
                    suppressNextTranslateTap = true
                    isLanguagePopoverPresented = true
                }
        )
        .popover(isPresented: $isLanguagePopoverPresented, arrowEdge: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Target Language")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)

                    ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                        Button {
                            withAnimation(modeAnimation) {
                                translationStore.selectTargetLanguage(lang.code)
                            }
                            isLanguagePopoverPresented = false
                        } label: {
                            HStack {
                                Text(lang.label)
                                Spacer()
                                if lang.code == translationStore.config.targetLanguageCode {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .frame(width: 210)
            .frame(maxHeight: 280)
        }
        .contextMenu {
            Section("Target Language") {
                ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                    Button {
                        withAnimation(modeAnimation) {
                            translationStore.selectTargetLanguage(lang.code)
                        }
                    } label: {
                        if lang.code == translationStore.config.targetLanguageCode {
                            Label(lang.label, systemImage: "checkmark")
                        } else {
                            Text(lang.label)
                        }
                    }
                }
            }
        }
        .onHover { hovering in
            guard scale != 1.0 else { return }
            hoveredMacControl = hovering ? hoverKey : (hoveredMacControl == hoverKey ? nil : hoveredMacControl)
        }
        #endif
    }

    private func modeToggleButton(
        _ mode: NowPlayingMode,
        label: String,
        systemImage: String,
        scale: CGFloat = 1.0
    ) -> some View {
        let isActive = playbackStore.activeNowPlayingMode == mode
        let side = (scale == 1.0 ? 38 : 30 * scale)
        #if os(iOS)
        let hitSide: CGFloat = scale == 1.0 ? 44 : side
        #else
        let hitSide = side
        #endif
        let hoverKey = "mode-\(mode)"
        let isHovered = scale != 1.0 && hoveredMacControl == hoverKey

        return Button(label, systemImage: systemImage) {
            let nextMode: NowPlayingMode = isActive ? .artwork : mode
            previousMode = playbackStore.activeNowPlayingMode
            withAnimation(modeAnimation) {
                playbackStore.activeNowPlayingMode = nextMode
            }
        }
        .labelStyle(.iconOnly)
        .font(scale == 1.0 ? .title3.weight(.medium) : .system(size: 14.5 * scale, weight: .medium))
        .foregroundStyle(ink.opacity(isActive ? 1.0 : (scale == 1.0 ? 0.62 : 0.72)))
        .frame(width: side, height: side)
        .background(
            isActive
                ? AnyShapeStyle(ink.opacity(0.22))
                : (isHovered ? AnyShapeStyle(ink.opacity(0.12)) : AnyShapeStyle(.clear)),
            in: .circle
        )
        .frame(width: hitSide, height: hitSide)
        .contentShape(Rectangle())
        .onHover { hovering in
            guard scale != 1.0 else { return }
            hoveredMacControl = hovering ? hoverKey : (hoveredMacControl == hoverKey ? nil : hoveredMacControl)
        }
        .buttonStyle(.tactile)
    }

    private var artworkControlsTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return AnyTransition(OffsetOpacityTransition(x: 0, y: 24, scale: 1.0))
    }

    private func stageTransition(for stageMode: NowPlayingMode) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let isLateralSwap =
            (previousMode == .lyrics && playbackStore.activeNowPlayingMode == .queue) ||
            (previousMode == .queue && playbackStore.activeNowPlayingMode == .lyrics)
        if isLateralSwap {
            let xOffset: CGFloat = stageMode == .lyrics ? -24 : 24
            return AnyTransition(OffsetOpacityTransition(x: xOffset, y: 0, scale: 1.0))
        }
        return AnyTransition(OffsetOpacityTransition(x: 0, y: 0, scale: 0.96))
    }

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard playbackStore.activeNowPlayingMode == .artwork,
                      abs(value.translation.height) > abs(value.translation.width) * 1.25 else {
                    return
                }
                let dy = value.translation.height
                if dy < 0 {
                    dismissDragOffset = RubberBand.offset(overshoot: dy, dimension: 320) * 0.25
                } else {
                    dismissDragOffset = dy
                }
            }
            .onEnded { value in
                guard dismissDragOffset != 0 else { return }
                let projected = VelocityProjection.projectedEndpoint(
                    current: dismissDragOffset,
                    velocity: value.velocity.height
                )
                if projected > 220 {
                    closeSheet()
                    dismissDragOffset = 0
                } else if reduceMotion {
                    dismissDragOffset = 0
                } else {
                    withAnimation(KanagawaSprings.momentum) {
                        dismissDragOffset = 0
                    }
                }
            }
    }
}

private struct NowPlayingMoreMenu: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(LyricsTranslationStore.self) private var translationStore

    let ink: Color
    @Binding var isEQPresented: Bool
    var onOpenArtist: ((Track) -> Void)?
    var onOpenAlbum: ((Track) -> Void)?

    var body: some View {
        @Bindable var store = playbackStore

        Menu {
            if let track = playbackStore.currentTrack {
                let isSaved = libraryStore.isTrackSaved(track.id)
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
                AddToPlaylistMenu(track: track)
                MusicShareLink(track: track)
                if let artistID = track.artistID, !track.artist.isEmpty, track.artist != "Unknown Artist" {
                    MusicShareLink(artist: ArtistSummary(id: artistID, name: track.artist))
                }
                if let albumID = track.albumID, let album = track.album, !album.isEmpty {
                    MusicShareLink(album: AlbumSummary(id: albumID, title: album, artist: track.artist))
                }

                if onOpenArtist != nil, !track.artist.isEmpty, track.artist != "Unknown Artist" {
                    Button("Go to Artist", systemImage: "person.crop.circle") {
                        onOpenArtist?(track)
                    }
                }
                if onOpenAlbum != nil, let album = track.album, !album.isEmpty {
                    Button("Go to Album", systemImage: "square.stack") {
                        onOpenAlbum?(track)
                    }
                }

                let isDownloaded = downloadStore.isDownloaded(track.id)
                let isActive = downloadStore.isDownloadingOrQueued(track.id)
                Button(
                    isDownloaded ? "Remove Download" : (isActive ? "Downloading…" : "Download for Offline"),
                    systemImage: isDownloaded ? "trash" : "arrow.down.circle"
                ) {
                    if isDownloaded {
                        downloadStore.removeDownload(trackID: track.id)
                    } else {
                        downloadStore.download(track: track)
                    }
                }
                .disabled(isActive)
            }

            Toggle(
                "Loudness Normalization",
                systemImage: "speaker.wave.2",
                isOn: $store.loudnessNormalizationEnabled
            )

            Button("Equalizer", systemImage: "slider.vertical.3") {
                isEQPresented = true
            }

            if let stream = playbackStore.activeStream {
                Divider()
                Section("Stream Info") {
                    Text("\(stream.container.displayName) • itag \(stream.itag)")
                    Text("\(stream.bitrate / 1000) kbps • \(stream.clientName)")
                    if let lufs = stream.loudnessDb {
                        Text("Loudness \(String(format: "%.1f", lufs)) LUFS")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink.opacity(0.86))
                .frame(width: 32, height: 32)
                .background(ink.opacity(0.14), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More Track Options")
    }
}

private struct NowPlayingScrubberControl: View {
    @Environment(PlaybackStore.self) private var playbackStore

    let activeScrubberStyle: ScrubberStyle
    let scrubberEasterEggUnlocked: Bool
    @Binding var scrubberStyleRaw: String
    @Binding var styleToggleCount: Int

    var body: some View {
        TactileScrubber(
            position: playbackStore.playbackState.position,
            duration: playbackStore.playbackState.duration,
            isPlaying: playbackStore.isPlaying,
            style: activeScrubberStyle,
            onSeek: { seconds in
                playbackStore.seek(to: seconds)
            },
            onLongPressElapsed: {
                if scrubberEasterEggUnlocked {
                    let next: ScrubberStyle = activeScrubberStyle == .apple ? .squiggly : .apple
                    scrubberStyleRaw = next.rawValue
                    styleToggleCount += 1
                }
            }
        )
    }
}

private struct NowPlayingSyncedLyricsView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LyricsTranslationStore.self) private var translationStore

    let lines: [LyricLine]
    let scale: CGFloat
    let fadeOutPlayedLines: Bool
    let attributionText: String?

    var body: some View {
        let translations = playbackStore.currentTrack.map {
            translationStore.syncedTranslations(for: $0.id)
        } ?? [:]

        KaraokeLyricsView(
            lines: lines,
            currentTime: playbackStore.playbackState.position,
            isPlaying: playbackStore.isPlaying,
            fontScale: Double(scale),
            fadeOutPlayedLines: fadeOutPlayedLines,
            attributionText: attributionText,
            translations: translations,
            onTapLine: { line in
                playbackStore.seek(to: line.startTime)
            }
        )
    }
}

#if os(macOS)
private struct MacNowPlayingMoreMenuItems: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(LyricsTranslationStore.self) private var translationStore

    @Binding var isEQPresented: Bool

    var body: some View {
        @Bindable var store = playbackStore

        if let track = playbackStore.currentTrack {
            let isSaved = libraryStore.isTrackSaved(track.id)
            let isDisliked = libraryStore.isTrackDisliked(track.id)
            Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                playbackStore.playRadio(for: track)
            }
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
            AddToPlaylistMenu(track: track)
            MusicShareLink(track: track)
            if let artistID = track.artistID, !track.artist.isEmpty, track.artist != "Unknown Artist" {
                MusicShareLink(artist: ArtistSummary(id: artistID, name: track.artist))
            }
            if let albumID = track.albumID, let album = track.album, !album.isEmpty {
                MusicShareLink(album: AlbumSummary(id: albumID, title: album, artist: track.artist))
            }

            let isDownloaded = downloadStore.isDownloaded(track.id)
            let isActive = downloadStore.isDownloadingOrQueued(track.id)
            Button(
                isDownloaded ? "Remove Download" : (isActive ? "Downloading…" : "Download for Offline"),
                systemImage: isDownloaded ? "trash" : "arrow.down.circle"
            ) {
                if isDownloaded {
                    downloadStore.removeDownload(trackID: track.id)
                } else {
                    downloadStore.download(track: track)
                }
            }
            .disabled(isActive)
        }

        Toggle(
            "Loudness Normalization",
            systemImage: "speaker.wave.2",
            isOn: $store.loudnessNormalizationEnabled
        )

        Button("Equalizer", systemImage: "slider.vertical.3") {
            isEQPresented = true
        }
    }
}

private struct MacNowPlayingScrubber: View {
    @Environment(PlaybackStore.self) private var playbackStore

    let scale: CGFloat
    let ink: Color

    @State private var isDragging = false
    @State private var dragProgress: Double = 0

    var body: some View {
        let duration = max(playbackStore.playbackState.duration, 0)
        let position = max(playbackStore.playbackState.position, 0)
        let progress = isDragging
            ? dragProgress
            : (duration > 0 ? min(max(position / duration, 0), 1) : 0)
        let elapsed = isDragging ? dragProgress * duration : position
        let remaining = max(0, duration - elapsed)
        let trackHeight = 4 * scale
        let thumbWidth = 4.5 * scale
        let thumbHeight = 11 * scale
        let scrubberHeight = max(16, 16 * scale)

        HStack(spacing: 8 * scale) {
            Text(formatTime(elapsed))
                .frame(width: 40 * scale, alignment: .leading)

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let fillWidth = max(thumbWidth, width * progress)
                let thumbOffset = min(max(fillWidth - (2.25 * scale), 0), max(0, width - thumbWidth))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ink.opacity(0.24))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(ink.opacity(isDragging ? 0.96 : 0.82))
                        .frame(width: fillWidth, height: trackHeight)

                    Capsule()
                        .fill(ink)
                        .frame(width: thumbWidth, height: thumbHeight)
                        .offset(x: thumbOffset)
                }
                .frame(height: scrubberHeight)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isDragging = true
                            dragProgress = min(max(Double(value.location.x / width), 0), 1)
                        }
                        .onEnded { value in
                            let finalProgress = min(max(Double(value.location.x / width), 0), 1)
                            isDragging = false
                            if duration > 0 {
                                playbackStore.seek(to: finalProgress * duration)
                            }
                        }
                )
            }
            .frame(height: scrubberHeight)

            Text("-\(formatTime(remaining))")
                .frame(width: 44 * scale, alignment: .trailing)
        }
        .font(.system(size: 11.5 * scale, weight: .medium).monospacedDigit())
        .foregroundStyle(ink.opacity(0.72))
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
#endif

private struct OffsetOpacityTransition: Transition {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat

    func body(content: Content, phase: TransitionPhase) -> some View {
        let factor: CGFloat = phase.isIdentity ? 0.0 : 1.0
        content
            .opacity(phase.isIdentity ? 1.0 : 0.0)
            .scaleEffect(phase.isIdentity ? 1.0 : scale)
            .offset(x: x * factor, y: y * factor)
    }
}

private extension View {
    @ViewBuilder
    func matchedIf(
        _ condition: Bool,
        id: String,
        in namespace: Namespace.ID,
        properties: MatchedGeometryProperties = .frame
    ) -> some View {
        if condition {
            self.matchedGeometryEffect(id: id, in: namespace, properties: properties)
        } else {
            self
        }
    }
}
