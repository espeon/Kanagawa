import Foundation
import KanagawaCore
import SwiftData

@Model
final class SavedTrackEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artist: String
    var album: String?
    var duration: TimeInterval?
    var artworkURLString: String?
    var savedAt: Date

    init(track: Track, savedAt: Date = Date()) {
        self.trackID = track.id
        self.title = track.title
        self.artist = track.artist
        self.album = track.album
        self.duration = track.duration
        self.artworkURLString = track.artworkURL?.absoluteString
        self.savedAt = savedAt
    }

    var asTrack: Track {
        Track(
            id: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    func update(from track: Track) {
        title = track.title
        artist = track.artist
        album = track.album
        duration = track.duration
        artworkURLString = track.artworkURL?.absoluteString
    }
}

@Model
final class SavedAlbumEntity {
    @Attribute(.unique) var browseID: String
    var title: String
    var artist: String
    var year: String?
    var artworkURLString: String?
    var savedAt: Date

    init(summary: AlbumSummary, savedAt: Date = Date()) {
        self.browseID = summary.id
        self.title = summary.title
        self.artist = summary.artist
        self.year = summary.year
        self.artworkURLString = summary.artworkURL?.absoluteString
        self.savedAt = savedAt
    }

    var asSummary: AlbumSummary {
        AlbumSummary(
            id: browseID,
            title: title,
            artist: artist,
            year: year,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    func update(from summary: AlbumSummary) {
        title = summary.title
        artist = summary.artist
        year = summary.year
        artworkURLString = summary.artworkURL?.absoluteString
    }
}

@Model
final class SavedPlaylistEntity {
    @Attribute(.unique) var browseID: String
    var title: String
    var author: String?
    var artworkURLString: String?
    var savedAt: Date

    init(summary: PlaylistSummary, savedAt: Date = Date()) {
        self.browseID = summary.id
        self.title = summary.title
        self.author = summary.author
        self.artworkURLString = summary.artworkURL?.absoluteString
        self.savedAt = savedAt
    }

    var asSummary: PlaylistSummary {
        PlaylistSummary(
            id: browseID,
            title: title,
            author: author,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    func update(from summary: PlaylistSummary) {
        title = summary.title
        author = summary.author
        artworkURLString = summary.artworkURL?.absoluteString
    }
}

@Model
final class SavedArtistEntity {
    @Attribute(.unique) var browseID: String
    var channelID: String?
    var name: String
    var subtitle: String?
    var artworkURLString: String?
    var savedAt: Date

    init(summary: ArtistSummary, channelID: String? = nil, savedAt: Date = Date()) {
        self.browseID = summary.id
        self.channelID = channelID
        self.name = summary.name
        self.subtitle = summary.subtitle
        self.artworkURLString = summary.artworkURL?.absoluteString
        self.savedAt = savedAt
    }

    var asSummary: ArtistSummary {
        ArtistSummary(
            id: browseID,
            name: name,
            subtitle: subtitle,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    func update(from summary: ArtistSummary, channelID: String? = nil) {
        if !summary.name.isEmpty {
            name = summary.name
        }
        if let channelID, !channelID.isEmpty {
            self.channelID = channelID
        }
        if let subtitle = summary.subtitle, !subtitle.isEmpty {
            self.subtitle = subtitle
        }
        if let artworkURL = summary.artworkURL {
            artworkURLString = artworkURL.absoluteString
        }
    }
}

@Model
final class DislikedTrackEntity {
    @Attribute(.unique) var trackID: String
    var dislikedAt: Date

    init(trackID: String, dislikedAt: Date = Date()) {
        self.trackID = trackID
        self.dislikedAt = dislikedAt
    }
}

@Model
final class PlayHistoryEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artist: String
    var album: String?
    var duration: TimeInterval?
    var artworkURLString: String?
    var playCount: Int
    var lastPlayedAt: Date

    init(track: Track, playCount: Int = 1, lastPlayedAt: Date = Date()) {
        self.trackID = track.id
        self.title = track.title
        self.artist = track.artist
        self.album = track.album
        self.duration = track.duration
        self.artworkURLString = track.artworkURL?.absoluteString
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
    }

    var asTrack: Track {
        Track(
            id: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    func recordReplay(from track: Track, at date: Date = Date()) {
        title = track.title
        artist = track.artist
        album = track.album
        duration = track.duration
        artworkURLString = track.artworkURL?.absoluteString
        playCount += 1
        lastPlayedAt = date
    }
}

@Model
final class DownloadedTrackEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artist: String
    var album: String?
    var duration: TimeInterval?
    var artworkURLString: String?
    var fileName: String
    var containerRaw: String
    var itag: Int
    var bitrate: Int
    var loudnessDb: Double?
    var byteSize: Int64
    var downloadedAt: Date

    init(
        track: Track,
        fileName: String,
        container: AudioContainer,
        itag: Int,
        bitrate: Int,
        loudnessDb: Double?,
        byteSize: Int64,
        downloadedAt: Date = Date()
    ) {
        self.trackID = track.id
        self.title = track.title
        self.artist = track.artist
        self.album = track.album
        self.duration = track.duration
        self.artworkURLString = track.artworkURL?.absoluteString
        self.fileName = fileName
        self.containerRaw = container.rawValue
        self.itag = itag
        self.bitrate = bitrate
        self.loudnessDb = loudnessDb
        self.byteSize = byteSize
        self.downloadedAt = downloadedAt
    }

    var asTrack: Track {
        Track(
            id: trackID,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkURL: artworkURLString.flatMap(URL.init(string:))
        )
    }

    var container: AudioContainer {
        AudioContainer(rawValue: containerRaw) ?? .webmOpus
    }
}

@Model
final class RecentlyViewedEntity {
    @Attribute(.unique) var browseID: String
    var kindRaw: String
    var title: String
    var subtitle: String?
    var year: String?
    var artworkURLString: String?
    var viewedAt: Date

    init(
        browseID: String,
        kindRaw: String,
        title: String,
        subtitle: String? = nil,
        year: String? = nil,
        artworkURL: URL? = nil,
        viewedAt: Date = Date()
    ) {
        self.browseID = browseID
        self.kindRaw = kindRaw
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.artworkURLString = artworkURL?.absoluteString
        self.viewedAt = viewedAt
    }

    var asBrowseItem: BrowseItem {
        let artworkURL = artworkURLString.flatMap(URL.init(string:))
        switch kindRaw {
        case "playlist":
            return .playlist(
                PlaylistSummary(
                    id: browseID,
                    title: title,
                    author: subtitle,
                    artworkURL: artworkURL
                )
            )
        case "artist":
            return .artist(
                ArtistSummary(
                    id: browseID,
                    name: title,
                    subtitle: subtitle,
                    artworkURL: artworkURL
                )
            )
        default:
            return .album(
                AlbumSummary(
                    id: browseID,
                    title: title,
                    artist: subtitle ?? "Unknown Artist",
                    year: year,
                    artworkURL: artworkURL
                )
            )
        }
    }

    func update(
        kindRaw: String,
        title: String,
        subtitle: String?,
        year: String?,
        artworkURL: URL?,
        at date: Date = Date()
    ) {
        self.kindRaw = kindRaw
        self.title = title
        if let subtitle, !subtitle.isEmpty {
            self.subtitle = subtitle
        }
        if let year, !year.isEmpty {
            self.year = year
        }
        if let artworkURL {
            self.artworkURLString = artworkURL.absoluteString
        }
        self.viewedAt = date
    }
}
