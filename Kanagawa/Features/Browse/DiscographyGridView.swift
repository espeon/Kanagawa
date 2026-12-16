import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DiscographyRoute: Hashable {
    let title: String
    let browseID: String
    let params: String?
    let initialItems: [AlbumSummary]
}

struct DiscographyGridView: View {
    @Environment(PlaybackStore.self) private var playbackStore
    @Environment(LibraryStore.self) private var libraryStore

    let route: DiscographyRoute

    @State private var items: [AlbumSummary]
    @State private var continuation: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasLoadedRemote = false
    @State private var errorMessage: String?

    init(route: DiscographyRoute) {
        self.route = route
        _items = State(initialValue: route.initialItems)
    }

    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 172, maximum: 220), spacing: 20)]
        #else
        [
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16)
        ]
        #endif
    }

    private var horizontalPad: CGFloat {
        #if os(macOS)
        28
        #else
        20
        #endif
    }

    var body: some View {
        ScrollView {
            Group {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 10) {
                    Text(route.title)
                        .font(.largeTitle.weight(.bold))
                        .tracking(-0.6)
                    Divider()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, horizontalPad)
                .padding(.top, 12)
                #endif

                if isLoading && items.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if items.isEmpty, let errorMessage {
                    ContentUnavailableView(
                        "Unable to Load",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                    .padding(.top, 40)
                } else if items.isEmpty {
                    ContentUnavailableView(
                        "Nothing Here",
                        systemImage: "opticaldisc",
                        description: Text("No releases found in this collection.")
                    )
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(items) { album in
                            albumGridCard(album)
                                .onAppear {
                                    guard album.id == items.last?.id,
                                          continuation != nil,
                                          !isLoadingMore else {
                                        return
                                    }
                                    Task {
                                        await loadMore()
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, horizontalPad)
                    .padding(.top, 12)

                    if isLoadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                }
            }
            #if os(macOS)
            .padding(.bottom, 110)
            #else
            .padding(.bottom, 96)
            #endif
        }
        #if os(iOS)
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.large)
        #else
        .navigationTitle("")
        #endif
        .refreshable {
            await load(forceRefresh: true)
        }
        .task(id: route) {
            guard !hasLoadedRemote else { return }
            await load(forceRefresh: false)
        }
    }

    private func albumGridCard(_ album: AlbumSummary) -> some View {
        let isSaved = libraryStore.isAlbumSaved(album.id)

        return NavigationLink(value: album) {
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: album.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.2)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 10))
                .glassEffect(.clear, in: .rect(cornerRadius: 10))
                .macHoverCard()

                Text(album.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(album.year ?? album.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.tactile)
        .contextMenu {
            MusicShareLink(album: album)
            Button(
                isSaved ? "Remove from Library" : "Save to Library",
                systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle"
            ) {
                libraryStore.toggleSaveAlbum(album)
            }
        }
    }

    private func load(forceRefresh: Bool) async {
        guard !route.browseID.isEmpty else {
            hasLoadedRemote = true
            return
        }
        guard !isLoading || forceRefresh else { return }
        isLoading = true
        errorMessage = nil

        do {
            let page = try await playbackStore.backend.fetchBrowseCollection(
                browseID: route.browseID,
                params: route.params,
                continuation: nil
            )
            let fetchedAlbums = extractAlbums(from: page.shelves)
            if !fetchedAlbums.isEmpty {
                items = fetchedAlbums
            }
            continuation = page.continuation
            hasLoadedRemote = true
        } catch {
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }

        isLoading = false
    }

    private func loadMore() async {
        guard let token = continuation, !isLoadingMore else { return }
        isLoadingMore = true

        do {
            let page = try await playbackStore.backend.fetchBrowseCollection(
                browseID: route.browseID,
                params: route.params,
                continuation: token
            )
            let moreAlbums = extractAlbums(from: page.shelves)
            var seen = Set(items.map(\.id))
            for album in moreAlbums where seen.insert(album.id).inserted {
                items.append(album)
            }
            continuation = page.continuation
        } catch {
            // Keep existing grid items if pagination fails transiently.
        }

        isLoadingMore = false
    }

    private func extractAlbums(from shelves: [BrowseShelf]) -> [AlbumSummary] {
        var seen = Set<String>()
        var result: [AlbumSummary] = []
        for shelf in shelves {
            for item in shelf.items {
                if case let .album(album) = item, seen.insert(album.id).inserted {
                    result.append(album)
                }
            }
        }
        return result
    }
}
