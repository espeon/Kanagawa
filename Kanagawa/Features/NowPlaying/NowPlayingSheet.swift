import KanagawaCore
import KanagawaDesign
import SwiftUI

struct NowPlayingSheet: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(LyricsTranslationStore.self) private var translationStore
    @Environment(DJStore.self) private var djStore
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
    @State private var djShockwave: DJBackdropShockwave?
    @State private var coverRingFrame: CGRect = .zero
    @State private var djPageDragOffset: CGFloat = 0
    @State private var artworkSwipeOffset: CGFloat = 0
    @State private var trackSkipTrigger = 0
    @State private var pendingDJReplyRequestID: UUID?
    @State private var pendingDJMicRequestID: UUID?

    private static let stageCoordinateSpaceName = "kanagawaNowPlayingStage"
    private static let coverArtworkCoordinateSpaceName = "kanagawaCoverArtworkStage"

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
            DreamyBackdrop(
                artworkURL: track?.artworkURL,
                isActive: true,
                shockwave: playbackStore.isDJPagePresented ? djShockwave : nil,
                stageCoordinateSpaceName: Self.stageCoordinateSpaceName
            )

            GeometryReader { proxy in
                let pageHeight = max(proxy.size.height, 1)
                let isDJAvailable = djStore.isActive || playbackStore.isDJPagePresented
                let pageOffset = (playbackStore.isDJPagePresented ? -pageHeight : 0) + djPageDragOffset

                ZStack(alignment: .top) {
                    Group {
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
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .offset(y: pageOffset)

                    if isDJAvailable {
                        djPageContainer(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .offset(y: pageHeight + pageOffset)
                            .simultaneousGesture(djDismissDragGesture(pageHeight: pageHeight))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .clipped()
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
        .coordinateSpace(name: Self.stageCoordinateSpaceName)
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
        .onChange(of: djStore.isActive) { _, isActive in
            if !isActive {
                djPageDragOffset = 0
                if playbackStore.isDJPagePresented {
                    withAnimation(modeAnimation) {
                        playbackStore.isDJPagePresented = false
                    }
                }
            }
        }
        .onChange(of: isEQPresented) { _, eqOpen in
            djStore.isPlayerMenuOpen = eqOpen || isMacVolumePresented
        }
        .onChange(of: isMacVolumePresented) { _, volOpen in
            djStore.isPlayerMenuOpen = isEQPresented || volOpen
        }
        .onDisappear {
            djPageDragOffset = 0
            playbackStore.isDJPagePresented = false
            playbackStore.isAdjustingPlayerControls = false
            djStore.isPlayerMenuOpen = false
        }
    }

    private var grabberHeader: some View {
        #if os(iOS)
        Capsule()
            .fill(ink.opacity(0.38))
            .frame(width: 38, height: 5)
            .padding(.top, 6)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                closeSheet()
            }
            .accessibilityLabel("Dismiss Now Playing")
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
        let showsSidePanel = (mode == .lyrics || mode == .queue)
        let controlsReserve = (155 * scale) + (djStore.isActive ? 44 : 0)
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
                        let isLiked = libraryStore.isTrackSaved(currentTrack.id)
                        let likeSide = 30 * scale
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

                MacNowPlayingScrubber(scale: scale, ink: ink)

                macFullscreenControlsRow(scale: scale)

                if djStore.isActive {
                    djPeekPocket(pageHeight: size.height)
                }
            }
            .frame(width: artworkSide)

            if showsSidePanel {
                Group {
                    if mode == .lyrics {
                        lyricsStage(scale: scale, fadeOutPlayedLines: true)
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
        let showsSidePanel = (mode == .lyrics || mode == .queue)
        let controlsReserve = (230 * scale) + (djStore.isActive ? 42 : 0)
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

                    if djStore.isActive {
                        djPeekPocket(pageHeight: size.height)
                    }
                }
                .frame(width: artworkSide)

                if showsSidePanel {
                    Group {
                        if mode == .lyrics {
                            lyricsStage(scale: scale, fadeOutPlayedLines: true)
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
                        } else if mode == .queue {
                            QueueView()
                                .transition(stageTransition(for: .queue))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomBar
                        .padding(.top, 12)

                    if djStore.isActive {
                        djPeekPocket(pageHeight: size.height)
                        
                    }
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
                    } else if mode == .queue {
                        QueueView()
                            .transition(stageTransition(for: .queue))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            bottomBar
                .padding(.top, mode == .artwork ? 18 : 10)
                .padding(.bottom, djStore.isActive ? 4 : 8)

            if djStore.isActive {
                djPeekPocket(pageHeight: size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artworkImage(track: Track?) -> some View {
        let isPlaying = playbackStore.isPlaying
        let activeTakeover = djStore.activeTakeover
        let isTakeoverActive = activeTakeover != nil

        return ZStack {
            TakeoverCoverArtworkView(
                artworkURL: track?.artworkURL,
                ink: ink,
                isTakeoverActive: isTakeoverActive,
                ringFrame: coverRingFrame
            )

            if let activeTakeover {
                DJPlayerTakeoverOverlay(
                    takeover: activeTakeover,
                    stageCoordinateSpaceName: Self.stageCoordinateSpaceName,
                    coverCoordinateSpaceName: Self.coverArtworkCoordinateSpaceName,
                    onMarkGeometryChange: { shockwave in
                        djShockwave = shockwave
                    },
                    onCoverMarkGeometryChange: { frame in
                        coverRingFrame = frame
                    },
                    onOpenReplyPage: { activateMic in
                        openDJPage(activateReply: !activateMic, activateMic: activateMic)
                    },
                    onQuickSteer: { prompt in
                        Task {
                            await djStore.sendMessage(prompt)
                        }
                    }
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .scale(scale: 0.96)).animation(KanagawaSprings.state)
                )
            }
        }
        .coordinateSpace(name: Self.coverArtworkCoordinateSpaceName)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .matchedIf(!reduceMotion, id: "np-artwork", in: modeNamespace)
        .shadow(
            color: .black.opacity(isPlaying ? 0.42 : 0.22),
            radius: isPlaying ? 28 : 12,
            y: isPlaying ? 14 : 6
        )
        .scaleEffect(isPlaying ? 1.0 : 0.84)
        .offset(x: artworkSwipeOffset * 0.34)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.65), trigger: trackSkipTrigger)
        .gesture(artworkSwipeGesture)
        .animation(
            reduceMotion ? nil : KanagawaSprings.state,
            value: isPlaying
        )
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.state,
            value: isTakeoverActive
        )
    }

    private var artworkSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard playbackStore.currentTrack != nil,
                      playbackStore.activeNowPlayingMode == .artwork,
                      abs(value.translation.width) > abs(value.translation.height) * 1.35 else {
                    return
                }
                artworkSwipeOffset = RubberBand.offset(overshoot: value.translation.width, dimension: 220)
            }
            .onEnded { value in
                guard artworkSwipeOffset != 0 else { return }
                let projected = VelocityProjection.projectedEndpoint(
                    current: artworkSwipeOffset,
                    velocity: value.velocity.width
                )
                if projected < -95 || artworkSwipeOffset < -75 {
                    trackSkipTrigger += 1
                    playbackStore.nextTrack()
                } else if projected > 95 || artworkSwipeOffset > 75 {
                    trackSkipTrigger += 1
                    playbackStore.previousTrack()
                }
                if reduceMotion {
                    artworkSwipeOffset = 0
                } else {
                    withAnimation(KanagawaSprings.momentum) {
                        artworkSwipeOffset = 0
                    }
                }
            }
    }

    private func metadataRow(track: Track?, scale: CGFloat = 1.0) -> some View {
        let titleFont: Font = scale == 1.0 ? .title3.weight(.bold) : .system(size: 19 * scale, weight: .bold)
        let subtitleFont: Font = scale == 1.0 ? .body : .system(size: 14.5 * scale)
        let iconSide: CGFloat = scale == 1.0 ? 32 : max(30, 32 * scale)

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
        }
        .foregroundStyle(ink)
    }

    @ViewBuilder
    private var volumeRow: some View {
        #if os(iOS)
        SystemVolumeSlider { isDragging in
            playbackStore.isAdjustingPlayerControls = isDragging
            if !isDragging {
                djStore.notifyPlayerControlsIdleIfNeeded()
            }
        }
        #endif
    }

    private func compactTrackHeader(track: Track?) -> some View {
        HStack(spacing: 12) {
            Button {
                previousMode = playbackStore.activeNowPlayingMode
                withAnimation(modeAnimation) {
                    playbackStore.activeNowPlayingMode = .artwork
                }
            } label: {
                AsyncImage(url: track?.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ink.opacity(0.15)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .matchedIf(!reduceMotion, id: "np-artwork", in: modeNamespace)
            .accessibilityLabel("Show Album Artwork")

            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(track?.title ?? "Not Playing", font: .headline.weight(.semibold))
                    .foregroundStyle(ink)
                subtitleLinks(track: track, font: .subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .matchedIf(!reduceMotion, id: "np-metadata", in: modeNamespace, properties: .position)

            if let track {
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
                .accessibilityLabel(isLiked ? "Remove from Library" : "Like")
            }

            moreMenu
                .matchedIf(!reduceMotion, id: "np-more", in: modeNamespace, properties: .position)
        }
        .padding(.vertical, 8)
    }

    private func djScrollProgress(pageHeight: CGFloat) -> CGFloat {
        let baseOffset = playbackStore.isDJPagePresented ? pageHeight : 0
        return min(max((baseOffset - djPageDragOffset) / max(pageHeight, 1), 0), 1)
    }

    private func djPeekPocket(pageHeight: CGFloat) -> some View {
        DJPeekHandle(
            scrollProgress: djScrollProgress(pageHeight: pageHeight),
            onOpenDJPage: {
                openDJPage(activateReply: false, activateMic: false)
            },
            onDragChanged: { dy in
                djPageDragOffset = min(0, max(-pageHeight, dy))
            },
            onDragEnded: { dy, vy in
                let projected = VelocityProjection.projectedEndpoint(current: dy, velocity: vy)
                let threshold = min(160, pageHeight * 0.22)
                if projected < -threshold || dy < -threshold {
                    openDJPage(activateReply: false, activateMic: false)
                } else if reduceMotion {
                    djPageDragOffset = 0
                } else {
                    withAnimation(KanagawaSprings.momentum) {
                        djPageDragOffset = 0
                    }
                }
            }
        )
    }

    private func djPageContainer(size: CGSize, safeAreaInsets: EdgeInsets) -> some View {
        let horizontalPadding: CGFloat = size.width >= 760 ? max(44, (size.width - 620) * 0.5) : 26
        return DJView(
            isEmbeddedBelowPlayer: true,
            scrollProgress: djScrollProgress(pageHeight: size.height),
            stageCoordinateSpaceName: Self.stageCoordinateSpaceName,
            onMarkGeometryChange: { shockwave in
                djShockwave = shockwave
            },
            onDismissToPlayer: {
                closeDJPage()
            },
            onViewQueue: {
                closeDJPage(switchMode: .queue)
            },
            onOpenArtist: onOpenArtist,
            onOpenAlbum: onOpenAlbum,
            pendingReplyRequestID: pendingDJReplyRequestID,
            pendingMicRequestID: pendingDJMicRequestID
        )
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, max(6, safeAreaInsets.bottom * 0.25))
    }

    private func openDJPage(activateReply: Bool, activateMic: Bool) {
        djStore.dismissTakeover(byUser: false)
        if activateReply {
            pendingDJReplyRequestID = UUID()
        }
        if activateMic {
            pendingDJMicRequestID = UUID()
        }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.momentum) {
            djPageDragOffset = 0
            playbackStore.isDJPagePresented = true
        }
    }

    private func closeDJPage(switchMode: NowPlayingMode? = nil) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.momentum) {
            djPageDragOffset = 0
            playbackStore.isDJPagePresented = false
            if let switchMode {
                playbackStore.activeNowPlayingMode = switchMode
            }
        }
    }

    private func djDismissDragGesture(pageHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 22)
            .onChanged { value in
                guard playbackStore.isDJPagePresented,
                      !djStore.isUserReplyingOrTyping,
                      value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.25 else {
                    return
                }
                djPageDragOffset = min(pageHeight, value.translation.height)
            }
            .onEnded { value in
                guard playbackStore.isDJPagePresented, djPageDragOffset > 0 else { return }
                let projected = VelocityProjection.projectedEndpoint(
                    current: djPageDragOffset,
                    velocity: value.velocity.height
                )
                let threshold = min(180, pageHeight * 0.24)
                if projected > threshold || djPageDragOffset > threshold {
                    closeDJPage()
                } else if reduceMotion {
                    djPageDragOffset = 0
                } else {
                    withAnimation(KanagawaSprings.momentum) {
                        djPageDragOffset = 0
                    }
                }
            }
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
                    let trackID = playbackStore.currentTrack?.id
                    let plainRomanizations = trackID.map { translationStore.plainLineRomanizations(for: $0) } ?? [:]
                    let plainTranslations = trackID.map { translationStore.plainLineTranslations(for: $0) } ?? [:]

                    VStack(alignment: .leading, spacing: 20 * scale) {
                        PlainLyricsView(
                            plainText: result.plainText,
                            romanizations: plainRomanizations,
                            translations: plainTranslations,
                            originalFont: .system(size: 30 * scale, weight: .bold),
                            originalLineSpacing: 10 * scale,
                            originalColor: ink.opacity(0.88),
                            romanizationFont: .system(size: 16 * scale, weight: .medium),
                            romanizationColor: ink.opacity(0.58),
                            translationFont: .system(size: 20 * scale, weight: .medium),
                            translationColor: ink.opacity(0.7),
                            translationLineSpacing: 7 * scale,
                            stanzaSpacing: 16 * scale,
                            lineStackSpacing: 14 * scale
                        )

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
        let isActive = translationStore.isAnyLyricsAssistActive
        let side = (scale == 1.0 ? 31 : 25 * scale)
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
            LyricsTranslationMenuContent(animation: modeAnimation)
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
            LyricsTranslationPopoverContent(animation: modeAnimation) {
                isLanguagePopoverPresented = false
            }
        }
        .contextMenu {
            LyricsTranslationMenuContent(animation: modeAnimation)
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
        .contentShape(.circle)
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
                      !playbackStore.isDJPagePresented,
                      !playbackStore.isAdjustingPlayerControls,
                      djPageDragOffset == 0,
                      !(djStore.isActive && value.translation.height < 0),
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
    let ink: Color
    @Binding var isEQPresented: Bool
    var onOpenArtist: ((Track) -> Void)?
    var onOpenAlbum: ((Track) -> Void)?

    var body: some View {
        Menu {
            NowPlayingTrackMenuContent(
                onOpenEQ: { isEQPresented = true },
                onOpenArtist: onOpenArtist,
                onOpenAlbum: onOpenAlbum
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink.opacity(0.86))
                .frame(width: 32, height: 32)
                .background(ink.opacity(0.14), in: .circle)
                .contentShape(.circle)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More Track Options")
    }
}

struct NowPlayingTrackMenuContent: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(DJStore.self) private var djStore
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false

    var onOpenEQ: (() -> Void)? = nil
    var onOpenArtist: ((Track) -> Void)? = nil
    var onOpenAlbum: ((Track) -> Void)? = nil
    var onOpenHistory: (() -> Void)? = nil
    var onAfterEndDJ: (() -> Void)? = nil

    var body: some View {
        @Bindable var store = playbackStore

        if let track = playbackStore.currentTrack {
            let isDisliked = libraryStore.isTrackDisliked(track.id)
            let isDownloaded = downloadStore.isDownloaded(track.id)
            let isDownloadActive = downloadStore.isDownloadingOrQueued(track.id)
            let canOpenArtist = onOpenArtist != nil && !track.artist.isEmpty && track.artist != "Unknown Artist"
            let canOpenAlbum = onOpenAlbum != nil && track.album.map { !$0.isEmpty } ?? false
            let hasShareArtist = track.artistID != nil && !track.artist.isEmpty && track.artist != "Unknown Artist"
            let hasShareAlbum = track.albumID != nil && track.album.map { !$0.isEmpty } ?? false

            Section {
                Button(
                    isDisliked ? "Remove Dislike" : "Dislike",
                    systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                ) {
                    libraryStore.toggleDislikeTrack(track)
                }

                AddToPlaylistMenu(track: track)

                Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                    playbackStore.playRadio(for: track)
                }

                Button(
                    isDownloaded ? "Remove Download" : (isDownloadActive ? "Downloading…" : "Download"),
                    systemImage: isDownloaded ? "trash" : "arrow.down.circle"
                ) {
                    if isDownloaded {
                        downloadStore.removeDownload(trackID: track.id)
                    } else {
                        downloadStore.download(track: track)
                    }
                }
                .disabled(isDownloadActive)
            }

            Section {
                if hasShareArtist || hasShareAlbum {
                    Menu("Share", systemImage: "square.and.arrow.up") {
                        MusicShareLink(track: track)
                        if let artistID = track.artistID, !track.artist.isEmpty, track.artist != "Unknown Artist" {
                            MusicShareLink(artist: ArtistSummary(id: artistID, name: track.artist))
                        }
                        if let albumID = track.albumID, let album = track.album, !album.isEmpty {
                            MusicShareLink(album: AlbumSummary(id: albumID, title: album, artist: track.artist))
                        }
                    }
                } else {
                    MusicShareLink(track: track)
                }

                if canOpenArtist && canOpenAlbum {
                    Menu("Go to", systemImage: "arrow.up.forward.app") {
                        Button("Artist", systemImage: "person.crop.circle") {
                            onOpenArtist?(track)
                        }
                        Button("Album", systemImage: "square.stack") {
                            onOpenAlbum?(track)
                        }
                    }
                } else if canOpenArtist {
                    Button("Go to Artist", systemImage: "person.crop.circle") {
                        onOpenArtist?(track)
                    }
                } else if canOpenAlbum {
                    Button("Go to Album", systemImage: "square.stack") {
                        onOpenAlbum?(track)
                    }
                }

                audioMenu(store: $store)
            }
        } else {
            audioMenu(store: $store)
        }

        if djStore.isActive {
            Section {
                if let onOpenHistory {
                    Button("Session History", systemImage: "clock", action: onOpenHistory)
                }
                Button("End DJ", systemImage: "stop.circle", role: .destructive) {
                    djStore.stopSession()
                    onAfterEndDJ?()
                }
            }
        } else if developerModeEnabled {
            Section {
                Button("Start DJ", systemImage: "sparkles") {
                    Task { await djStore.startSession() }
                }
            }
        }
    }

    private func audioMenu(store: Bindable<PlaybackStore>) -> some View {
        Menu("Audio", systemImage: "slider.vertical.3") {
            if let onOpenEQ {
                Button("Equalizer", systemImage: "slider.vertical.3", action: onOpenEQ)
            }

            Toggle(
                "Normalize Audio",
                systemImage: "speaker.wave.2",
                isOn: store.loudnessNormalizationEnabled
            )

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
        }
    }
}

private struct NowPlayingScrubberControl: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(DJStore.self) private var djStore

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
            },
            onDragStateChange: { isDragging in
                playbackStore.isAdjustingPlayerControls = isDragging
                if !isDragging {
                    djStore.notifyPlayerControlsIdleIfNeeded()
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
        let romanizations = playbackStore.currentTrack.map {
            translationStore.syncedRomanizations(for: $0.id)
        } ?? [:]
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
            romanizations: romanizations,
            translations: translations,
            onTapLine: { line in
                playbackStore.seek(to: line.startTime)
            }
        )
    }
}

#if os(macOS)
private struct MacNowPlayingMoreMenuItems: View {
    @Binding var isEQPresented: Bool

    var body: some View {
        NowPlayingTrackMenuContent(
            onOpenEQ: { isEQPresented = true }
        )
    }
}

private struct MacNowPlayingScrubber: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(DJStore.self) private var djStore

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
                            if !isDragging {
                                playbackStore.isAdjustingPlayerControls = true
                            }
                            isDragging = true
                            dragProgress = min(max(Double(value.location.x / width), 0), 1)
                        }
                        .onEnded { value in
                            let finalProgress = min(max(Double(value.location.x / width), 0), 1)
                            isDragging = false
                            playbackStore.isAdjustingPlayerControls = false
                            djStore.notifyPlayerControlsIdleIfNeeded()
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

private struct TakeoverCoverArtworkView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let artworkURL: URL?
    let ink: Color
    let isTakeoverActive: Bool
    let ringFrame: CGRect

    @State private var startDate = Date()

    var body: some View {
        let shouldAnimate = isTakeoverActive && scenePhase == .active && !reduceMotion
        let intensity = djStore.isSpeaking
            ? min(1.0, 0.36 + djStore.speechAudioLevel * 0.64)
            : (djStore.isWorking ? 0.42 : 0.30)

        GeometryReader { proxy in
            let ringCenter = ringFrame.width > 0
                ? CGPoint(x: ringFrame.midX, y: ringFrame.midY)
                : CGPoint(x: proxy.size.width * 0.5, y: proxy.size.height * 0.40)
            let ringRadius = ringFrame.width > 0 ? ringFrame.width * 0.5 : 38
            let rawCover = AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ink.opacity(0.12)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()

            let composedCover = ZStack {
                rawCover

                rawCover
                    .blur(radius: 12, opaque: true)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.32),
                                .init(color: .black.opacity(0.65), location: 0.58),
                                .init(color: .black, location: 0.82)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .opacity(isTakeoverActive ? 1.0 : 0.0)
            }
            .scaleEffect(isTakeoverActive ? 1.02 : 1.0)
            .animation(
                reduceMotion ? .easeInOut(duration: 0.22) : KanagawaSprings.state,
                value: isTakeoverActive
            )

            if shouldAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    let elapsed = context.date.timeIntervalSince(startDate)
                    composedCover
                        .djArtworkShockwave(
                            isEnabled: true,
                            ringCenter: ringCenter,
                            ringRadius: ringRadius,
                            time: elapsed,
                            intensity: intensity
                        )
                }
            } else {
                composedCover
            }
        }
    }
}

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
