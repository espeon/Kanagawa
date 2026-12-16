import KanagawaCore
import KanagawaDesign
import SwiftUI

struct QueueView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.colorScheme) private var colorScheme

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    private var inverseInk: Color {
        colorScheme == .light ? .white : .black
    }

    var body: some View {
        let items = playbackStore.queueState.items
        let currentIndex = playbackStore.queueState.currentIndex

        if items.isEmpty {
            ContentUnavailableView(
                "Up Next Is Empty",
                systemImage: "list.bullet",
                description: Text("Search for a song or tap Play Next to build a queue.")
            )
            .foregroundStyle(ink)
        } else {
            VStack(spacing: 0) {
                headerControls

                List {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button {
                            playbackStore.jumpToQueueItem(at: index)
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: item.track.artworkURL) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        ink.opacity(0.14)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .clipShape(.rect(cornerRadius: 6))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.track.title)
                                        .font(.body.weight(index == currentIndex ? .semibold : .regular))
                                        .foregroundStyle(index == currentIndex ? ink : ink.opacity(0.86))
                                        .lineLimit(1)
                                    Text(item.track.artist)
                                        .font(.caption)
                                        .foregroundStyle(ink.opacity(0.62))
                                        .lineLimit(1)
                                }

                                Spacer()

                                if index == currentIndex {
                                    NowPlayingBarsIndicator(
                                        isPlaying: playbackStore.isPlaying,
                                        barColor: ink
                                    )
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.track.title), \(item.track.artist)")
                        .accessibilityHint("Plays this song from Up Next")
                        .contextMenu {
                            MusicShareLink(track: item.track)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in
                        for index in offsets.sorted(by: >) {
                            playbackStore.removeQueueItem(at: index)
                        }
                    }
                    .onMove { source, destination in
                        playbackStore.moveQueueItems(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var headerControls: some View {
        let repeatMode = playbackStore.queueState.repeatMode
        let repeatActive = repeatMode != .off
        let repeatSymbol = repeatMode == .one ? "repeat.1" : "repeat"
        let hasUpNext = !playbackStore.queueState.upNext.isEmpty

        return HStack(spacing: 10) {
            Text("Up Next")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink.opacity(0.74))

            Spacer()

            Button("Shuffle Up Next", systemImage: "shuffle") {
                playbackStore.shuffleUpNext()
            }
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink.opacity(hasUpNext ? 0.9 : 0.35))
            .frame(width: 34, height: 30)
            .background(ink.opacity(0.14), in: .capsule)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.tactile)
            .disabled(!hasUpNext)

            Button("Repeat Mode", systemImage: repeatSymbol) {
                playbackStore.cycleRepeatMode()
            }
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(repeatActive ? inverseInk : ink.opacity(0.9))
            .frame(width: 34, height: 30)
            .background(
                repeatActive ? AnyShapeStyle(ink) : AnyShapeStyle(ink.opacity(0.14)),
                in: .capsule
            )
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.tactile)

            Button("Clear Up Next", systemImage: "trash") {
                playbackStore.clearUpNext()
            }
            .labelStyle(.iconOnly)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink.opacity(hasUpNext ? 0.9 : 0.35))
            .frame(width: 34, height: 30)
            .background(ink.opacity(0.14), in: .capsule)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.tactile)
            .disabled(!hasUpNext)
        }
        .padding(.vertical, 6)
    }
}
