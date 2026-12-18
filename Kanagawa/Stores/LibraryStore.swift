import Foundation
import KanagawaCore
import Observation
import SwiftData

@MainActor
@Observable
final class LibraryStore {
    private(set) var savedTrackIDs: Set<String> = []
    private(set) var dislikedTrackIDs: Set<String> = []
    private(set) var savedAlbumIDs: Set<String> = []
    private(set) var savedPlaylistIDs: Set<String> = []
    private(set) var savedArtistIDs: Set<String> = []
    private(set) var isSyncing = false
    private(set) var lastSyncDate: Date?
    private(set) var syncError: String?

    var onTrackRated: ((Track, TrackRating) -> Void)?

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

    func isTrackDisliked(_ trackID: String) -> Bool {
        dislikedTrackIDs.contains(trackID)
    }

    func trackRating(for trackID: String) -> TrackRating {
        if isTrackSaved(trackID) { return .liked }
        if isTrackDisliked(trackID) { return .disliked }
        return .indifferent
    }

    func isAlbumSaved(_ browseID: String) -> Bool {
        savedAlbumIDs.contains(browseID)
    }

    func isPlaylistSaved(_ browseID: String) -> Bool {
        savedPlaylistIDs.contains(browseID)
    }

    func isArtistSaved(_ browseID: String) -> Bool {
        savedArtistIDs.contains(browseID)
    }

    func recentPlayHistory(limit: Int = 25) -> [Track] {
        var descriptor = FetchDescriptor<PlayHistoryEntity>(
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.map(\.asTrack)
    }

    func topPlayHistory(limit: Int = 30) -> [(track: Track, playCount: Int)] {
        var descriptor = FetchDescriptor<PlayHistoryEntity>(
            sortBy: [
                SortDescriptor(\.playCount, order: .reverse),
                SortDescriptor(\.lastPlayedAt, order: .reverse)
            ]
        )
        descriptor.fetchLimit = limit
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.map { (track: $0.asTrack, playCount: $0.playCount) }
    }

    func savedArtistNames(limit: Int = 25) -> [String] {
        var descriptor = FetchDescriptor<SavedArtistEntity>(
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.map(\.name).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func savedLikedTracks(limit: Int = 25) -> [Track] {
        var descriptor = FetchDescriptor<SavedTrackEntity>(
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let rows = (try? modelContext.fetch(descriptor)) ?? []
        return rows.map(\.asTrack)
    }

    func saveTrack(_ track: Track) {
        guard !isTrackSaved(track.id) else { return }
        deleteDislikedTrackEntity(trackID: track.id)
        saveTrackLocally(track)
        onTrackRated?(track, .liked)
        let backend = backend
        Task {
            try? await backend.setTrackRating(videoID: track.id, rating: .liked)
        }
    }

    func toggleSaveTrack(_ track: Track) {
        if isTrackSaved(track.id) {
            removeTrack(trackID: track.id)
        } else {
            saveTrack(track)
        }
    }

    func removeTrack(trackID: String) {
        deleteSavedTrackEntity(trackID: trackID)
        try? modelContext.save()

        let backend = backend
        Task {
            try? await backend.setTrackRating(videoID: trackID, rating: .indifferent)
        }
    }

    func toggleDislikeTrack(_ track: Track) {
        if isTrackDisliked(track.id) {
            deleteDislikedTrackEntity(trackID: track.id)
            try? modelContext.save()
            let backend = backend
            Task {
                try? await backend.setTrackRating(videoID: track.id, rating: .indifferent)
            }
        } else {
            if isTrackSaved(track.id) {
                deleteSavedTrackEntity(trackID: track.id)
            }
            upsertDislikedTrack(trackID: track.id, dislikedAt: Date())
            try? modelContext.save()
            dislikedTrackIDs.insert(track.id)
            onTrackRated?(track, .disliked)
            let backend = backend
            Task {
                try? await backend.setTrackRating(videoID: track.id, rating: .disliked)
            }
        }
    }

    func saveAlbum(_ summary: AlbumSummary) {
        guard !isAlbumSaved(summary.id) else { return }
        upsertAlbum(summary, savedAt: Date())
        try? modelContext.save()
        savedAlbumIDs.insert(summary.id)
    }

    func toggleSaveAlbum(_ summary: AlbumSummary) {
        if isAlbumSaved(summary.id) {
            removeAlbum(browseID: summary.id)
        } else {
            saveAlbum(summary)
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

    func savePlaylist(_ summary: PlaylistSummary) {
        guard !isPlaylistSaved(summary.id) else { return }
        upsertPlaylist(summary, savedAt: Date())
        try? modelContext.save()
        savedPlaylistIDs.insert(summary.id)
    }

    func toggleSavePlaylist(_ summary: PlaylistSummary) {
        if isPlaylistSaved(summary.id) {
            removePlaylist(browseID: summary.id)
        } else {
            savePlaylist(summary)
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

    func saveArtist(_ summary: ArtistSummary, channelID: String? = nil) {
        guard !isArtistSaved(summary.id) else { return }
        let targetChannelID = channelID ?? summary.id
        upsertArtist(summary, channelID: targetChannelID, savedAt: Date())
        try? modelContext.save()
        savedArtistIDs.insert(summary.id)
        let backend = backend
        Task {
            try? await backend.setArtistSubscribed(channelID: targetChannelID, subscribed: true)
        }
    }

    func toggleSaveArtist(_ summary: ArtistSummary, channelID: String? = nil) {
        if isArtistSaved(summary.id) {
            removeArtist(browseID: summary.id, channelID: channelID)
        } else {
            saveArtist(summary, channelID: channelID)
        }
    }

    func removeArtist(browseID: String, channelID: String? = nil) {
        let targetID = browseID
        let descriptor = FetchDescriptor<SavedArtistEntity>(predicate: #Predicate { $0.browseID == targetID })
        let matches = (try? modelContext.fetch(descriptor)) ?? []
        let targetChannelID = channelID ?? matches.first?.channelID ?? browseID
        for entity in matches {
            modelContext.delete(entity)
        }
        try? modelContext.save()
        savedArtistIDs.remove(browseID)

        let backend = backend
        Task {
            try? await backend.setArtistSubscribed(channelID: targetChannelID, subscribed: false)
        }
    }

    func reconcileArtistSubscription(summary: ArtistSummary, channelID: String?, isSubscribed: Bool) {
        let targetID = summary.id
        let descriptor = FetchDescriptor<SavedArtistEntity>(predicate: #Predicate { $0.browseID == targetID })
        let matches = (try? modelContext.fetch(descriptor)) ?? []

        if isSubscribed {
            if let existing = matches.first {
                existing.update(from: summary, channelID: channelID)
            } else {
                modelContext.insert(SavedArtistEntity(summary: summary, channelID: channelID, savedAt: Date()))
            }
            savedArtistIDs.insert(summary.id)
        } else {
            for entity in matches {
                modelContext.delete(entity)
            }
            savedArtistIDs.remove(summary.id)
        }
        try? modelContext.save()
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
                deleteDislikedTrackEntity(trackID: track.id)
            }
            for (offset, album) in snapshot.savedAlbums.enumerated() {
                upsertAlbum(album, savedAt: now.addingTimeInterval(-Double(offset)))
            }
            for (offset, playlist) in snapshot.savedPlaylists.enumerated() {
                upsertPlaylist(playlist, savedAt: now.addingTimeInterval(-Double(offset)))
            }
            for (offset, artist) in snapshot.savedArtists.enumerated() {
                upsertArtist(artist, channelID: artist.id, savedAt: now.addingTimeInterval(-Double(offset)))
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

    private func deleteSavedTrackEntity(trackID: String) {
        let targetID = trackID
        let descriptor = FetchDescriptor<SavedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        savedTrackIDs.remove(trackID)
    }

    private func upsertDislikedTrack(trackID: String, dislikedAt: Date) {
        let targetID = trackID
        let descriptor = FetchDescriptor<DislikedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.dislikedAt = dislikedAt
        } else {
            modelContext.insert(DislikedTrackEntity(trackID: trackID, dislikedAt: dislikedAt))
        }
    }

    private func deleteDislikedTrackEntity(trackID: String) {
        let targetID = trackID
        let descriptor = FetchDescriptor<DislikedTrackEntity>(predicate: #Predicate { $0.trackID == targetID })
        if let matches = try? modelContext.fetch(descriptor) {
            for entity in matches {
                modelContext.delete(entity)
            }
        }
        dislikedTrackIDs.remove(trackID)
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

    private func upsertArtist(_ summary: ArtistSummary, channelID: String?, savedAt: Date) {
        let targetID = summary.id
        let descriptor = FetchDescriptor<SavedArtistEntity>(predicate: #Predicate { $0.browseID == targetID })
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.update(from: summary, channelID: channelID)
        } else {
            modelContext.insert(SavedArtistEntity(summary: summary, channelID: channelID, savedAt: savedAt))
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
        let disliked = (try? modelContext.fetch(FetchDescriptor<DislikedTrackEntity>())) ?? []
        let albums = (try? modelContext.fetch(FetchDescriptor<SavedAlbumEntity>())) ?? []
        let playlists = (try? modelContext.fetch(FetchDescriptor<SavedPlaylistEntity>())) ?? []
        let artists = (try? modelContext.fetch(FetchDescriptor<SavedArtistEntity>())) ?? []

        savedTrackIDs = Set(tracks.map(\.trackID))
        dislikedTrackIDs = Set(disliked.map(\.trackID))
        savedAlbumIDs = Set(albums.map(\.browseID))
        savedPlaylistIDs = Set(playlists.map(\.browseID))
        savedArtistIDs = Set(artists.map(\.browseID))
    }
}
