import Foundation

public enum TrackContentKind: String, Hashable, Codable, Sendable {
    case audioTrack
    case musicVideo
    case ugc
}

public struct Track: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let duration: TimeInterval?
    public let artworkURL: URL?
    public let artistID: String?
    public let albumID: String?
    public let radioPlaylistID: String?
    public let isAudioTrack: Bool?
    public let contentKind: TrackContentKind?

    public var isVideoOrUGC: Bool {
        isAudioTrack == false || contentKind == .musicVideo || contentKind == .ugc
    }

    public static func isSameAlbum(_ lhs: Track?, _ rhs: Track?) -> Bool {
        guard let lhs, let rhs, lhs.id != rhs.id else { return false }
        let lhsAlbumID = lhs.albumID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rhsAlbumID = rhs.albumID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !lhsAlbumID.isEmpty && !rhsAlbumID.isEmpty {
            return lhsAlbumID == rhsAlbumID
        }
        let lhsAlbum = lhs.album?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let rhsAlbum = rhs.album?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !lhsAlbum.isEmpty && lhsAlbum == rhsAlbum else { return false }
        let lhsArtist = lhs.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rhsArtist = rhs.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !lhsArtist.isEmpty && lhsArtist == rhsArtist
    }

    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = nil,
        artworkURL: URL? = nil,
        artistID: String? = nil,
        albumID: String? = nil,
        radioPlaylistID: String? = nil,
        isAudioTrack: Bool? = nil,
        contentKind: TrackContentKind? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkURL = artworkURL
        self.artistID = artistID
        self.albumID = albumID
        self.radioPlaylistID = radioPlaylistID
        self.isAudioTrack = isAudioTrack
        self.contentKind = contentKind
    }
}
