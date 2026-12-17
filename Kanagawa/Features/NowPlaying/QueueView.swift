import KanagawaCore
import KanagawaDesign
import SwiftUI

struct QueueView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var targetedRowID: String?
    @State private var isContainerDropTargeted = false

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
                description: Text("Search for a song, tap Play Next, or drop music here to build a queue.")
            )
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .musicDropBorder(isContainerDropTargeted, cornerRadius: 12)
            .dropDestination(for: MusicDragItem.self) { items, _ in
                playbackStore.enqueue(dragItems: items, placement: .last)
            } isTargeted: { targeted in
                isContainerDropTargeted = targeted
            }
        } else {
            VStack(spacing: 0) {
                headerControls

                queueListBody(items: items, currentIndex: currentIndex)
            }
            .musicDropBorder(isContainerDropTargeted && targetedRowID == nil, cornerRadius: 12)
            .dropDestination(for: MusicDragItem.self) { dropped, _ in
                playbackStore.enqueue(dragItems: dropped, placement: .last)
            } isTargeted: { targeted in
                isContainerDropTargeted = targeted
            }
        }
    }

    @ViewBuilder
    private func queueListBody(items: [QueueItem], currentIndex: Int?) -> some View {
        #if compiler(>=6.4) && !os(tvOS) && !os(watchOS)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        VStack(spacing: 0) {
                            queueRowContent(item: item, index: index, currentIndex: currentIndex)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 2)

                            Rectangle()
                                .fill(ink.opacity(0.10))
                                .frame(height: 0.5)
                        }
                    }
                    .reorderable()
                }
            }
            .reorderContainer(for: QueueItem.self) { difference in
                let targetID: UUID? = switch difference.destination.position {
                case .before(let id): id
                case .end: nil
                }
                withAnimation(.snappy(duration: 0.22)) {
                    playbackStore.moveQueueItems(ids: difference.sources, beforeTargetID: targetID)
                }
            }
            .dragConfiguration(DragConfiguration(allowMove: true))
            .scrollIndicators(.hidden)
        } else {
            legacyQueueList(items: items, currentIndex: currentIndex)
        }
        #else
        legacyQueueList(items: items, currentIndex: currentIndex)
        #endif
    }

    private func legacyQueueList(items: [QueueItem], currentIndex: Int?) -> some View {
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                queueRowContent(item: item, index: index, currentIndex: currentIndex)
                    .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2))
                    .listRowSeparatorTint(ink.opacity(0.10))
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

    private func queueRowContent(item: QueueItem, index: Int, currentIndex: Int?) -> some View {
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
            TrackMenuItems(
                track: item.track,
                removeLabel: index == currentIndex ? nil : "Remove from Up Next",
                removeSystemImage: "minus.circle",
                onRemove: index == currentIndex ? nil : {
                    playbackStore.removeQueueItem(at: index)
                }
            )
        }
        .overlay(alignment: .bottom) {
            if targetedRowID == item.track.id {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 2.5)
            }
        }
        .draggable(MusicDragItem.track(item.track))
        .dropDestination(for: MusicDragItem.self) { dropped, _ in
            playbackStore.enqueue(dragItems: dropped, placement: .afterTrackID(item.track.id))
        } isTargeted: { targeted in
            if targeted {
                targetedRowID = item.track.id
            } else if targetedRowID == item.track.id {
                targetedRowID = nil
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
