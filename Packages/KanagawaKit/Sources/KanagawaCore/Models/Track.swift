import Foundation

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

    public var isVideoOrUGC: Bool { isAudioTrack == false }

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
        isAudioTrack: Bool? = nil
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
    }
}
