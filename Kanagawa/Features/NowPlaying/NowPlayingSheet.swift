import KanagawaCore
import KanagawaDesign
import SwiftUI

struct NowPlayingSheet: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @AppStorage("scrubberStyle") private var scrubberStyleRaw: String = ScrubberStyle.apple.rawValue
    @AppStorage("scrubberEasterEggUnlocked") private var scrubberEasterEggUnlocked = false

    var onDismiss: (() -> Void)? = nil

    @Namespace private var modeNamespace
    @State private var previousMode: NowPlayingMode = .artwork
    @State private var dismissDragOffset: CGFloat = 0
    @State private var styleToggleCount = 0
    @State private var isEQPresented = false
    @State private var isLightBackdrop = false
    @State private var isMacDraggingScrubber = false
    @State private var macDragProgress: Double = 0
    @State private var isMacVolumePresented = false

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

    private var effectiveLightBackdrop: Bool {
        isLightBackdrop && !reduceTransparency
    }

    private var activeColorScheme: ColorScheme {
        effectiveLightBackdrop ? .light : .dark
    }

    private var ink: Color {
        effectiveLightBackdrop ? .black : .white
    }

    var body: some View {
        let track = playbackStore.playbackState.currentTrack
        let mode = playbackStore.activeNowPlayingMode

        ZStack {
            DreamyBackdrop(artworkURL: track?.artworkURL, isActive: true)

            GeometryReader { proxy in
                #if os(macOS)
                macFullscreenStage(track: track, mode: mode, size: proxy.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(modeAnimation, value: mode)
                #else
                let isLandscape = proxy.size.width > proxy.size.height

                Group {
                    if isLandscape {
                        landscapeStage(
                            track: track,
                            mode: mode,
                            size: proxy.size,
                            safeAreaInsets: proxy.safeAreaInsets
                        )
                    } else {
                        portraitStage(track: track, mode: mode, size: proxy.size)
                    }
                }
                .padding(.horizontal, 26)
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
        .environment(\.colorScheme, activeColorScheme)
        .preferredColorScheme(activeColorScheme)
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
        .task(id: track?.artworkURL) {
            await refreshBackdropLuminance(for: track?.artworkURL)
        }
        .onChange(of: playbackStore.activeNowPlayingMode) { oldMode, _ in
            previousMode = oldMode
        }
    }

    private func refreshBackdropLuminance(for artworkURL: URL?) async {
        guard let artworkURL else {
            withAnimation(modeAnimation) {
                isLightBackdrop = false
            }
            return
        }

        let analysis = await ArtworkColorExtractor.shared.analyze(url: artworkURL)
        guard !Task.isCancelled else { return }
        withAnimation(modeAnimation) {
            isLightBackdrop = analysis?.isLightBackdrop ?? false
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
        let artworkSide = min(max(340, min(size.height * 0.56, size.width * 0.34)), 600)
        let columnSpacing = max(64, size.width * 0.065)
        let horizontalPad = max(56, size.width * 0.07)
        let showsSidePanel = (mode == .lyrics || mode == .queue)

        return HStack(alignment: .center, spacing: columnSpacing) {
            VStack(alignment: .leading, spacing: 18) {
                artworkImage(track: track)
                    .frame(width: artworkSide, height: artworkSide)

                VStack(alignment: .leading, spacing: 3) {
                    MarqueeText(track?.title ?? "Not Playing", font: .title3.weight(.bold))
                        .foregroundStyle(ink)
                    Text(track?.artist ?? "")
                        .font(.body)
                        .foregroundStyle(ink.opacity(0.72))
                        .lineLimit(1)
                }

                macInlineScrubber

                macFullscreenControlsRow
            }
            .frame(width: artworkSide)

            if showsSidePanel {
                Group {
                    if mode == .lyrics {
                        lyricsStage
                    } else {
                        QueueView()
                    }
                }
                .frame(maxWidth: min(760, size.width * 0.44), maxHeight: max(420, size.height - 96))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, horizontalPad)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var macInlineScrubber: some View {
        @Bindable var store = playbackStore
        let duration = max(store.playbackState.duration, 0)
        let position = max(store.playbackState.position, 0)
        let progress = isMacDraggingScrubber
            ? macDragProgress
            : (duration > 0 ? min(max(position / duration, 0), 1) : 0)
        let elapsed = isMacDraggingScrubber ? macDragProgress * duration : position
        let remaining = max(0, duration - elapsed)

        return HStack(spacing: 10) {
            Text(macFormatTime(elapsed))
                .frame(width: 44, alignment: .leading)

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let fillWidth = max(5, width * progress)
                let thumbOffset = min(max(fillWidth - 2.5, 0), max(0, width - 5))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ink.opacity(0.24))
                        .frame(height: 4.5)

                    Capsule()
                        .fill(ink.opacity(isMacDraggingScrubber ? 0.96 : 0.82))
                        .frame(width: fillWidth, height: 4.5)

                    Capsule()
                        .fill(ink)
                        .frame(width: 5, height: 13)
                        .offset(x: thumbOffset)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isMacDraggingScrubber = true
                            macDragProgress = min(max(Double(value.location.x / width), 0), 1)
                        }
                        .onEnded { value in
                            let finalProgress = min(max(Double(value.location.x / width), 0), 1)
                            isMacDraggingScrubber = false
                            if duration > 0 {
                                playbackStore.seek(to: finalProgress * duration)
                            }
                        }
                )
            }
            .frame(height: 18)

            Text("-\(macFormatTime(remaining))")
                .frame(width: 48, alignment: .trailing)
        }
        .font(.caption.weight(.medium).monospacedDigit())
        .foregroundStyle(ink.opacity(0.72))
    }

    private var macFullscreenControlsRow: some View {
        @Bindable var store = playbackStore

        return HStack(spacing: 0) {
            Menu {
                macMoreMenuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(ink.opacity(0.78))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel("More Track Options")

            Spacer()

            HStack(spacing: 28) {
                Button("Previous Track", systemImage: "backward.fill") {
                    playbackStore.previousTrack()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 26, weight: .semibold))
                .buttonStyle(.tactile)

                Button(
                    playbackStore.playbackState.isPlaying ? "Pause" : "Play",
                    systemImage: playbackStore.playbackState.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    playbackStore.togglePlayPause()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 34, weight: .bold))
                .frame(width: 40, height: 40)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.tactile)

                Button("Next Track", systemImage: "forward.fill") {
                    playbackStore.nextTrack()
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 26, weight: .semibold))
                .buttonStyle(.tactile)
            }
            .foregroundStyle(ink)

            Spacer()

            HStack(spacing: 8) {
                if let currentTrack = playbackStore.playbackState.currentTrack {
                    let isLiked = libraryStore.isTrackSaved(currentTrack.id)
                    Button {
                        libraryStore.toggleSaveTrack(currentTrack)
                    } label: {
                        Image(systemName: isLiked ? "heart.fill" : "heart")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isLiked ? Color.accentColor : ink.opacity(0.74))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLiked ? "Remove from Library" : "Like")
                }

                modeToggleButton(
                    .lyrics,
                    label: "Lyrics",
                    systemImage: playbackStore.activeNowPlayingMode == .lyrics ? "quote.bubble.fill" : "quote.bubble"
                )

                modeToggleButton(
                    .queue,
                    label: "Up Next",
                    systemImage: "list.bullet"
                )

                Button {
                    isMacVolumePresented.toggle()
                } label: {
                    Image(systemName: macVolumeSymbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.74))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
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
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var macMoreMenuItems: some View {
        @Bindable var store = playbackStore

        if let track = playbackStore.playbackState.currentTrack {
            let isSaved = libraryStore.isTrackSaved(track.id)
            Button(
                isSaved ? "Remove from Library" : "Add to Library",
                systemImage: isSaved ? "heart.fill" : "heart"
            ) {
                libraryStore.toggleSaveTrack(track)
            }
            AddToPlaylistMenu(track: track)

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

    private var macVolumeSymbol: String {
        let v = playbackStore.volume
        if v <= 0.01 { return "speaker.slash.fill" }
        if v < 0.34 { return "speaker.wave.1.fill" }
        if v < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func macFormatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    #endif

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
                            lyricsStage
                                .transition(stageTransition(for: .lyrics))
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
                        lyricsStage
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
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artworkImage(track: Track?) -> some View {
        let isPlaying = playbackStore.playbackState.isPlaying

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

    private func metadataRow(track: Track?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                MarqueeText(track?.title ?? "Not Playing", font: .title3.weight(.bold))
                    .foregroundStyle(ink)

                Text(track?.artist ?? "")
                    .font(.body)
                    .foregroundStyle(ink.opacity(0.68))
                    .lineLimit(1)

                if case let .failed(_, message) = playbackStore.playbackState {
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
    }

    private var moreMenu: some View {
        @Bindable var store = playbackStore

        return Menu {
            if let track = playbackStore.playbackState.currentTrack {
                let isSaved = libraryStore.isTrackSaved(track.id)
                Button(
                    isSaved ? "Remove from Library" : "Add to Library",
                    systemImage: isSaved ? "heart.fill" : "heart"
                ) {
                    libraryStore.toggleSaveTrack(track)
                }
                AddToPlaylistMenu(track: track)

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
                .contentShape(.circle)
        }
        .accessibilityLabel("More Track Options")
    }

    private var scrubberControl: some View {
        TactileScrubber(
            position: playbackStore.playbackState.position,
            duration: playbackStore.playbackState.duration,
            isPlaying: playbackStore.playbackState.isPlaying,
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

    private var transportControls: some View {
        HStack(spacing: 44) {
            Button("Previous Track", systemImage: "backward.fill") {
                playbackStore.previousTrack()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 30, weight: .semibold))

            Button(
                playbackStore.playbackState.isPlaying ? "Pause" : "Play",
                systemImage: playbackStore.playbackState.isPlaying ? "pause.fill" : "play.fill"
            ) {
                playbackStore.togglePlayPause()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 48, weight: .bold))
            .frame(width: 56, height: 56)
            .contentTransition(.symbolEffect(.replace))

            Button("Next Track", systemImage: "forward.fill") {
                playbackStore.nextTrack()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.tactile)
            .font(.system(size: 30, weight: .semibold))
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
                Text(track?.artist ?? "")
                    .font(.subheadline)
                    .foregroundStyle(ink.opacity(0.7))
                    .lineLimit(1)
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

    @ViewBuilder
    private var lyricsStage: some View {
        if playbackStore.isLoadingLyrics {
            ProgressView("Loading Lyrics…")
                .tint(ink)
                .foregroundStyle(ink.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result = playbackStore.lyricsResult {
            VStack(spacing: 8) {
                if result.isSynced {
                    KaraokeLyricsView(
                        lines: result.lines,
                        currentTime: playbackStore.playbackState.position,
                        isPlaying: playbackStore.playbackState.isPlaying,
                        onTapLine: { line in
                            playbackStore.seek(to: line.startTime)
                        }
                    )
                } else {
                    ScrollView(showsIndicators: false) {
                        Text(result.plainText)
                            .font(.system(size: 30, weight: .bold))
                            .lineSpacing(10)
                            .foregroundStyle(ink.opacity(0.88))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 24)
                    }
                }

                Text("Lyrics via \(result.source.rawValue)")
                    .font(.caption2)
                    .foregroundStyle(ink.opacity(0.55))
                    .padding(.bottom, 2)
            }
        } else {
            ContentUnavailableView(
                "No Lyrics Found",
                systemImage: "quote.bubble",
                description: Text("Neither PetitLyrics, YouTube Music, nor LRCLIB had lyrics for this track.")
            )
            .foregroundStyle(ink)
        }
    }

    private var bottomBar: some View {
        ZStack(alignment: .top) {
            #if os(iOS)
            AirPlayRouteButton()
            #endif

            HStack {
                modeToggleButton(
                    .lyrics,
                    label: "Lyrics",
                    systemImage: playbackStore.activeNowPlayingMode == .lyrics ? "quote.bubble.fill" : "quote.bubble"
                )
                .padding(.leading, 18)

                Spacer()

                modeToggleButton(
                    .queue,
                    label: "Up Next",
                    systemImage: "list.bullet"
                )
                .padding(.trailing, 18)
            }
        }
    }

    private func modeToggleButton(_ mode: NowPlayingMode, label: String, systemImage: String) -> some View {
        let isActive = playbackStore.activeNowPlayingMode == mode

        return Button(label, systemImage: systemImage) {
            let nextMode: NowPlayingMode = isActive ? .artwork : mode
            previousMode = playbackStore.activeNowPlayingMode
            withAnimation(modeAnimation) {
                playbackStore.activeNowPlayingMode = nextMode
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3.weight(.medium))
        .foregroundStyle(ink.opacity(isActive ? 1.0 : 0.62))
        .frame(width: 38, height: 38)
        .background(isActive ? AnyShapeStyle(ink.opacity(0.22)) : AnyShapeStyle(.clear), in: .circle)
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
