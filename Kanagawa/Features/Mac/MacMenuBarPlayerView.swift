#if os(macOS)
import AppKit
import KanagawaCore
import KanagawaDesign
import SwiftUI

struct MacMenuBarPlayerView: View {
    @Bindable var playbackStore: PlaybackStore
    @Bindable var libraryStore: LibraryStore

    private var currentTrack: Track? {
        playbackStore.currentTrack
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                AsyncImage(url: currentTrack?.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.2)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(.rect(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(currentTrack?.title ?? "Not Playing")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)

                    Text(currentTrack?.artist ?? "Open Kanagawa to play music")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let track = currentTrack {
                    let isDisliked = libraryStore.isTrackDisliked(track.id)
                    let isLiked = libraryStore.isTrackSaved(track.id)
                    HStack(spacing: 8) {
                        Button {
                            libraryStore.toggleDislikeTrack(track)
                        } label: {
                            Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isDisliked ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isDisliked ? "Remove Dislike" : "Dislike")

                        Button {
                            libraryStore.toggleSaveTrack(track)
                        } label: {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isLiked ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(isLiked ? "Remove from Library" : "Like")
                    }
                }
            }

            HStack(spacing: 24) {
                Button {
                    playbackStore.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentTrack == nil)

                Button {
                    playbackStore.togglePlayPause()
                } label: {
                    Image(systemName: playbackStore.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(currentTrack == nil)

                Button {
                    playbackStore.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentTrack == nil)
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(value: $playbackStore.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Button("Open Kanagawa") {
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 290)
    }
}
#endif
