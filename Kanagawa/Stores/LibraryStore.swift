import Foundation
import KanagawaCore
import Observation
import SwiftData

@MainActor
@Observable
final class LibraryStore {
    private(set) var savedTrackIDs: Set<String> = []
    private(set) var savedAlbumIDs: Set<String> = []
    private(set) var savedPlaylistIDs: Set<String> = []
    private(set) var isSyncing = false
    private(set) var lastSyncDate: Date?
    private(set) var syncError: String?

    private let modelContext: ModelContext
    private let backend: any MusicBackend

    init(modelContext: ModelContext, backend: any MusicBackend) {
        self.modelContext = modelContext
        self.backend = backend
        reloadIDsFromStore()
    }

    func isTrackSaved(_ trackID: String) -> Bool {
        savedTrackIDs.contains(trackID)
    }

    func isAlbumSaved(_ browseID: String) -> Bool {
        savedAlbumIDs.contains(browseID)
    }

    func isPlaylistSaved(_ browseID: String) -> Bool {
        savedPlaylistIDs.contains(browseID)
    }

    func toggleSaveTrack(_ track: Track) {
        if isTrackSaved(track.id) {
            removeTrack(trackID: track.id)
        } else {
            saveTrackLocally(track)
            let backend = backend
            Task {
                try? await backend.setTrackLiked(videoID: track.id, liked: true)
            }
        }
    }

    func removeTrack(trackID: String) {
        let targetID = trackID
        let descriptor = FetchDescriptor<SavedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
        savedTrackIDs.remove(trackID)

        let backend = backend
        Task {
            try? await backend.setTrackLiked(videoID: targetID, liked: false)
        }
    }

    func toggleSaveAlbum(_ summary: AlbumSummary) {
        if isAlbumSaved(summary.id) {
            removeAlbum(browseID: summary.id)
        } else {
            upsertAlbum(summary, savedAt: Date())
            try? modelContext.save()
            savedAlbumIDs.insert(summary.id)
        }
    }

    func removeAlbum(browseID: String) {
        let targetID = browseID
        let descriptor = FetchDescriptor<SavedAlbumEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
        savedAlbumIDs.remove(browseID)
    }

    func toggleSavePlaylist(_ summary: PlaylistSummary) {
        if isPlaylistSaved(summary.id) {
            removePlaylist(browseID: summary.id)
        } else {
            upsertPlaylist(summary, savedAt: Date())
            try? modelContext.save()
            savedPlaylistIDs.insert(summary.id)
        }
    }

    func removePlaylist(browseID: String) {
        let targetID = browseID
        let descriptor = FetchDescriptor<SavedPlaylistEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
        savedPlaylistIDs.remove(browseID)
    }

    func addTrack(_ track: Track, toPlaylist playlist: PlaylistSummary) async throws {
        try await backend.addTrackToPlaylist(videoID: track.id, playlistID: playlist.id)
    }

    func createPlaylist(title: String) async throws -> PlaylistSummary {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MusicBackendError.itemNotFound("Untitled Playlist")
        }
        let created = try await backend.createPlaylist(title: trimmed)
        upsertPlaylist(created, savedAt: Date())
        try? modelContext.save()
        savedPlaylistIDs.insert(created.id)
        return created
    }

    func recordPlay(_ track: Track) {
        let targetID = track.id
        let descriptor = FetchDescriptor<PlayHistoryEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.recordReplay(from: track)
        } else {
            modelContext.insert(PlayHistoryEntity(track: track))
        }
        try? modelContext.save()
    }

    func removeHistoryItem(trackID: String) {
        let targetID = trackID
        let descriptor = FetchDescriptor<PlayHistoryEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
    }

    func clearHistory() {
        if let all = try? modelContext.fetch(FetchDescriptor<PlayHistoryEntity>()) {
            for entity in all {
                modelContext.delete(entity)
            }
        }
        try? modelContext.save()
    }

    func recordView(album: AlbumSummary) {
        upsertRecentlyViewed(
            browseID: album.id,
            kindRaw: "album",
            title: album.title,
            subtitle: album.artist,
            year: album.year,
            artworkURL: album.artworkURL
        )
    }

    func recordView(playlist: PlaylistSummary) {
        upsertRecentlyViewed(
            browseID: playlist.id,
            kindRaw: "playlist",
            title: playlist.title,
            subtitle: playlist.author,
            year: nil,
            artworkURL: playlist.artworkURL
        )
    }

    func recordView(artist: ArtistSummary) {
        upsertRecentlyViewed(
            browseID: artist.id,
            kindRaw: "artist",
            title: artist.name,
            subtitle: artist.subtitle,
            year: nil,
            artworkURL: artist.artworkURL
        )
    }

    func syncWithYouTubeMusic() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }

        do {
            let snapshot = try await backend.fetchLibrarySnapshot()
            let now = Date()

            for (offset, track) in snapshot.likedTracks.enumerated() {
                upsertTrack(track, savedAt: now.addingTimeInterval(-Double(offset)))
            }
            for (offset, album) in snapshot.savedAlbums.enumerated() {
                upsertAlbum(album, savedAt: now.addingTimeInterval(-Double(offset)))
            }
            for (offset, playlist) in snapshot.savedPlaylists.enumerated() {
                upsertPlaylist(playlist, savedAt: now.addingTimeInterval(-Double(offset)))
            }

            try modelContext.save()
            reloadIDsFromStore()
            lastSyncDate = now
        } catch {
            syncError = error.localizedDescription
        }
    }

    private func saveTrackLocally(_ track: Track) {
        upsertTrack(track, savedAt: Date())
        try? modelContext.save()
        savedTrackIDs.insert(track.id)
    }

    private func upsertTrack(_ track: Track, savedAt: Date) {
        let targetID = track.id
        let descriptor = FetchDescriptor<SavedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(from: track)
        } else {
            modelContext.insert(SavedTrackEntity(track: track, savedAt: savedAt))
        }
    }

    private func upsertAlbum(_ summary: AlbumSummary, savedAt: Date) {
        let targetID = summary.id
        let descriptor = FetchDescriptor<SavedAlbumEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(from: summary)
        } else {
            modelContext.insert(SavedAlbumEntity(summary: summary, savedAt: savedAt))
        }
    }

    private func upsertPlaylist(_ summary: PlaylistSummary, savedAt: Date) {
        let targetID = summary.id
        let descriptor = FetchDescriptor<SavedPlaylistEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(from: summary)
        } else {
            modelContext.insert(SavedPlaylistEntity(summary: summary, savedAt: savedAt))
        }
    }

    private func upsertRecentlyViewed(
        browseID: String,
        kindRaw: String,
        title: String,
        subtitle: String?,
        year: String?,
        artworkURL: URL?
    ) {
        let now = Date()
        let targetID = browseID
        let descriptor = FetchDescriptor<RecentlyViewedEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(
                kindRaw: kindRaw,
                title: title,
                subtitle: subtitle,
                year: year,
                artworkURL: artworkURL,
                at: now
            )
        } else {
            modelContext.insert(
                RecentlyViewedEntity(
                    browseID: browseID,
                    kindRaw: kindRaw,
                    title: title,
                    subtitle: subtitle,
                    year: year,
                    artworkURL: artworkURL,
                    viewedAt: now
                )
            )
        }

        let sortedDescriptor = FetchDescriptor<RecentlyViewedEntity>(
            sortBy: [SortDescriptor(\.viewedAt, order: .reverse)]
        )
        if let all = try? modelContext.fetch(sortedDescriptor), all.count > 40 {
            for extra in all.dropFirst(40) {
                modelContext.delete(extra)
            }
        }

        try? modelContext.save()
    }

    private func reloadIDsFromStore() {
        let tracks = (try? modelContext.fetch(FetchDescriptor<SavedTrackEntity>())) ?? []
        let albums = (try? modelContext.fetch(FetchDescriptor<SavedAlbumEntity>())) ?? []
        let playlists = (try? modelContext.fetch(FetchDescriptor<SavedPlaylistEntity>())) ?? []

        savedTrackIDs = Set(tracks.map(\.trackID))
        savedAlbumIDs = Set(albums.map(\.browseID))
        savedPlaylistIDs = Set(playlists.map(\.browseID))
    }
}
