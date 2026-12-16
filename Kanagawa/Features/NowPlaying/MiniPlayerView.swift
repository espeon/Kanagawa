import KanagawaCore
import KanagawaDesign
import SwiftUI

struct MiniPlayerView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    #if os(iOS)
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let namespace: Namespace.ID

    @State private var swipeOffset: CGFloat = 0
    @State private var skipHapticTrigger = 0
    @State private var isDropTargeted = false

    private var isLoadingTrack: Bool {
        switch playbackStore.playbackState {
        case .resolving, .buffering: true
        default: false
        }
    }

    var body: some View {
        let track = playbackStore.playbackState.currentTrack
        #if os(iOS)
        let isInline = (placement == .inline)
        #else
        let isInline = false
        #endif

        HStack(spacing: 10) {
            Button {
                playbackStore.isNowPlayingPresented = true
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: track?.artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            Color.secondary.opacity(0.25)
                        }
                    }
                    .frame(width: isInline ? 28 : 38, height: isInline ? 28 : 38)
                    .clipShape(.rect(cornerRadius: isInline ? 6 : 8))

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(track?.title ?? "Not Playing")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)

                            if isInline, playbackStore.failureMessage != nil {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }

                        if !isInline {
                            if let error = playbackStore.failureMessage {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                            } else if let artist = track?.artist {
                                Text(artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(track.map { "Now Playing, \($0.title)" } ?? "Open Now Playing")
            .accessibilityHint("Shows the full player")
            .optionalTrackDraggable(track)

            Spacer(minLength: 8)

            if isLoadingTrack {
                ProgressView()
                    .controlSize(.small)
                    .padding(.horizontal, 6)
            } else {
                Button(
                    playbackStore.playbackState.isPlaying ? "Pause" : "Play",
                    systemImage: playbackStore.playbackState.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    playbackStore.togglePlayPause()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.tactile)
                .font(.body.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
            }

            if !isInline {
                Button("Next Track", systemImage: "forward.fill") {
                    playbackStore.nextTrack()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.tactile)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, isInline ? 8 : 12)
        .padding(.vertical, 6)
        .musicDropBorder(isDropTargeted, cornerRadius: 22)
        .dropDestination(for: MusicDragItem.self) { items, _ in
            playbackStore.enqueue(dragItems: items, placement: .next)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .overlay(alignment: .bottom) {
            if !isInline {
                let duration = max(playbackStore.playbackState.duration, 0)
                let position = max(playbackStore.playbackState.position, 0)
                let progress = duration > 0 ? min(max(position / duration, 0), 1) : 0

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.12))

                        Capsule()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
                .allowsHitTesting(false)
            }
        }
        .offset(x: swipeOffset * 0.25)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.25 else {
                        return
                    }
                    swipeOffset = value.translation.width
                }
                .onEnded { value in
                    let projected = VelocityProjection.projectedEndpoint(
                        current: swipeOffset,
                        velocity: value.velocity.width
                    )
                    if projected < -90 {
                        playbackStore.nextTrack()
                        skipHapticTrigger += 1
                    } else if projected > 90 {
                        playbackStore.previousTrack()
                        skipHapticTrigger += 1
                    }

                    if reduceMotion {
                        swipeOffset = 0
                    } else {
                        withAnimation(KanagawaSprings.momentum) {
                            swipeOffset = 0
                        }
                    }
                }
        )
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: skipHapticTrigger)
        #if os(iOS)
        .matchedTransitionSource(id: "now-playing", in: namespace)
        #endif
    }
}

private extension View {
    @ViewBuilder
    func optionalTrackDraggable(_ track: Track?) -> some View {
        if let track {
            draggable(MusicDragItem.track(track))
        } else {
            self
        }
    }
}
