#if os(macOS)
import KanagawaCore
import KanagawaDesign
import SwiftUI

enum MacInspectorMode: Hashable {
    case lyrics
    case queue
    case dj
}

struct MacPlayerBarView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false
    @Binding var inspectorMode: MacInspectorMode?
    var isResolvingLink: Bool = false
    var onOpenArtist: (Track) -> Void = { _ in }
    var onOpenAlbum: (Track) -> Void = { _ in }

    @State private var isHoveringArtwork = false
    @State private var isHoveringTitle = false
    @State private var isHoveringArtist = false
    @State private var isHoveringAlbum = false
    @State private var isHoveringScrubber = false
    @State private var isDraggingScrubber = false
    @State private var dragProgress: Double = 0
    @State private var isVolumePresented = false
    @State private var isDropTargeted = false

    private var currentTrack: Track? {
        playbackStore.playbackState.currentTrack
    }

    private var duration: TimeInterval {
        max(playbackStore.playbackState.duration, 0)
    }

    private var position: TimeInterval {
        max(playbackStore.playbackState.position, 0)
    }

    private var progress: Double {
        if isDraggingScrubber {
            return dragProgress
        }
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    private var displayedSeconds: TimeInterval {
        isDraggingScrubber ? dragProgress * duration : position
    }

    private var isResolvingOrBuffering: Bool {
        switch playbackStore.playbackState {
        case .resolving, .buffering: true
        default: false
        }
    }

    private var isScrubberExpanded: Bool {
        currentTrack != nil && (isHoveringScrubber || isDraggingScrubber)
    }

    var body: some View {
        HStack(spacing: 14) {
            transportCluster
            centerTrackArea
            utilityCluster
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .frame(maxWidth: 740)
        .background {
            Capsule()
                .fill(.clear)
                .contentShape(.capsule)
                .onTapGesture {}
        }
        .contentShape(.capsule)
        .glassEffect(.regular, in: .capsule)
        .overlay {
            if isDropTargeted {
                Capsule()
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(0.12), in: .capsule)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: MusicDragItem.self) { items, _ in
            playbackStore.enqueue(dragItems: items, placement: .next)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }

    private var transportCluster: some View {
        let repeatMode = playbackStore.queueState.repeatMode
        let repeatActive = repeatMode != .off
        let repeatSymbol = repeatMode == .one ? "repeat.1" : "repeat"
        let hasUpNext = !playbackStore.queueState.upNext.isEmpty

        return HStack(spacing: 12) {
            Button {
                playbackStore.shuffleUpNext()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hasUpNext ? .primary : .tertiary)
            }
            .buttonStyle(.plain)
            .disabled(!hasUpNext)
            .help("Shuffle Up Next")

            Button {
                playbackStore.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentTrack == nil)
            .help("Previous Track")

            Group {
                if isResolvingOrBuffering {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 24, height: 24)
                } else {
                    Button {
                        playbackStore.togglePlayPause()
                    } label: {
                        Image(systemName: playbackStore.playbackState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 24, height: 24)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .disabled(currentTrack == nil)
                    .help(playbackStore.playbackState.isPlaying ? "Pause" : "Play")
                }
            }

            Button {
                playbackStore.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentTrack == nil)
            .help("Next Track")

            Button {
                playbackStore.cycleRepeatMode()
            } label: {
                Image(systemName: repeatSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(repeatActive ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Repeat Mode")
        }
    }

    @ViewBuilder
    private var centerTrackArea: some View {
        if let track = currentTrack {
            ZStack(alignment: .bottom) {
                HStack(alignment: .center, spacing: 10) {
                    Button {
                        playbackStore.isNowPlayingPresented = true
                    } label: {
                        ZStack {
                            AsyncImage(url: track.artworkURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFill()
                                } else {
                                    Color.secondary.opacity(0.25)
                                }
                            }

                            if isHoveringArtwork {
                                Color.black.opacity(0.35)
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .clipShape(.rect(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringArtwork = hovering
                    }
                    .help("Open Full Player")
                    .draggable(MusicDragItem.track(track))

                    VStack(alignment: .leading, spacing: 1) {
                        Button {
                            playbackStore.isNowPlayingPresented = true
                        } label: {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .underline(isHoveringTitle)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            isHoveringTitle = hovering
                        }
                        .help("Open Full Player")
                    .draggable(MusicDragItem.track(track))

                        if let error = playbackStore.failureMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(1)
                                .help(error)
                        } else {
                            HStack(spacing: 0) {
                                Button {
                                    onOpenArtist(track)
                                } label: {
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(isHoveringArtist ? .primary : .secondary)
                                        .underline(isHoveringArtist)
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    isHoveringArtist = hovering
                                }
                                .help("Go to Artist")

                                if let album = track.album, !album.isEmpty {
                                    Text(" — ")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)

                                    Button {
                                        onOpenAlbum(track)
                                    } label: {
                                        Text(album)
                                            .font(.caption)
                                            .foregroundStyle(isHoveringAlbum ? .primary : .secondary)
                                            .underline(isHoveringAlbum)
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                    .onHover { hovering in
                                        isHoveringAlbum = hovering
                                    }
                                    .help("Go to Album")
                                }
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if isScrubberExpanded {
                        Text("\(formatTime(displayedSeconds)) / \(formatTime(duration))")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if isResolvingLink {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                scrubberBar
                    .padding(.bottom, 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Not Playing")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: 48)
        }
    }

    private var scrubberBar: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let trackHeight: CGFloat = isScrubberExpanded ? 4 : 2.5
            let minFillWidth: CGFloat = isScrubberExpanded ? 6 : 2.5
            let fillWidth = max(minFillWidth, width * progress)
            let thumbOffset = min(max(fillWidth - 4.5, 0), max(0, width - 9))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.primary.opacity(isScrubberExpanded ? 0.22 : 0.16))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(.primary.opacity(isScrubberExpanded ? 0.92 : 0.75))
                    .frame(width: fillWidth, height: trackHeight)

                if isScrubberExpanded {
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .frame(width: 9, height: 9)
                        .offset(x: thumbOffset)
                }
            }
            .frame(height: 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDraggingScrubber = true
                        dragProgress = min(max(Double(value.location.x / width), 0), 1)
                    }
                    .onEnded { value in
                        let finalProgress = min(max(Double(value.location.x / width), 0), 1)
                        isDraggingScrubber = false
                        if duration > 0 {
                            playbackStore.seek(to: finalProgress * duration)
                        }
                    }
            )
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.14)) {
                    isHoveringScrubber = hovering
                }
            }
        }
        .frame(height: 8)
    }

    private var utilityCluster: some View {
        HStack(spacing: 8) {
            if currentTrack != nil || developerModeEnabled {
                Menu {
                    if let track = currentTrack {
                        let isDisliked = libraryStore.isTrackDisliked(track.id)
                        Button(
                            isDisliked ? "Remove Dislike" : "Dislike",
                            systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                        ) {
                            libraryStore.toggleDislikeTrack(track)
                        }
                    }

                    if developerModeEnabled {
                        if currentTrack != nil {
                            Divider()
                        }
                        Button(
                            inspectorMode == .dj ? "Hide Kanagawa DJ" : "Kanagawa DJ",
                            systemImage: "sparkles"
                        ) {
                            withAnimation(.snappy(duration: 0.2)) {
                                inspectorMode = inspectorMode == .dj ? nil : .dj
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(inspectorMode == .dj ? Color.accentColor : Color.primary.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            }

            if let track = currentTrack {
                let isLiked = libraryStore.isTrackSaved(track.id)
                Button {
                    libraryStore.toggleSaveTrack(track)
                } label: {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isLiked ? Color.accentColor : Color.primary.opacity(0.84))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(isLiked ? "Remove from Library" : "Like")
            }

            inspectorButton(
                mode: .lyrics,
                label: "Lyrics",
                symbol: inspectorMode == .lyrics ? "quote.bubble.fill" : "quote.bubble"
            )

            inspectorButton(
                mode: .queue,
                label: "Playing Next",
                symbol: "list.bullet"
            )

            Button {
                isVolumePresented.toggle()
            } label: {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.84))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Volume")
            .popover(isPresented: $isVolumePresented, arrowEdge: .top) {
                volumePopoverContent
            }
        }
    }

    private func inspectorButton(mode: MacInspectorMode, label: String, symbol: String) -> some View {
        let isActive = inspectorMode == mode

        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                inspectorMode = isActive ? nil : mode
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.84))
                .frame(width: 28, height: 28)
                .background(
                    isActive ? Color.accentColor.opacity(0.18) : Color.clear,
                    in: .circle
                )
        }
        .buttonStyle(.plain)
        .help(label)
    }

    private var volumeSymbol: String {
        let v = playbackStore.volume
        if v <= 0.01 { return "speaker.slash.fill" }
        if v < 0.34 { return "speaker.wave.1.fill" }
        if v < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var volumePopoverContent: some View {
        @Bindable var store = playbackStore

        return HStack(spacing: 10) {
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

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
#endif
