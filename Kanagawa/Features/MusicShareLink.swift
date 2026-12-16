import KanagawaCore
import SwiftUI

struct MusicShareLink: View {
    private let title: String
    private let message: String
    private let kind: String
    private let url: URL?

    init(track: Track) {
        self.init(
            title: track.title,
            message: Self.trackMessage(track),
            kind: "Song",
            url: Self.trackURL(track.id)
        )
    }

    init(album: AlbumSummary) {
        self.init(
            title: album.title,
            message: "Listen to \(album.title) by \(album.artist) on YouTube Music",
            kind: "Album",
            url: Self.browseURL(album.id)
        )
    }

    init(artist: ArtistSummary) {
        self.init(
            title: artist.name,
            message: "Listen to music by \(artist.name) on YouTube Music",
            kind: "Artist",
            url: Self.artistURL(artist.id)
        )
    }

    init(playlist: PlaylistSummary) {
        self.init(
            title: playlist.title,
            message: playlist.author.map { "Listen to \(playlist.title) by \($0) on YouTube Music" }
                ?? "Listen to \(playlist.title) on YouTube Music",
            kind: "Playlist",
            url: Self.playlistURL(playlist.id)
        )
    }

    private init(title: String, message: String, kind: String, url: URL?) {
        self.title = title
        self.message = message
        self.kind = kind
        self.url = url
    }

    @ViewBuilder
    var body: some View {
        if let url {
            ShareLink(
                item: url,
                subject: Text(title),
                message: Text(message)
            ) {
                Label("Share \(kind)", systemImage: "square.and.arrow.up")
            }
        }
    }

    private static func trackURL(_ id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.youtube.com"
        components.path = "/watch"
        components.queryItems = [URLQueryItem(name: "v", value: id)]
        return components.url
    }

    private static func browseURL(_ id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.youtube.com"
        components.path = "/browse/\(id)"
        return components.url
    }

    private static func playlistURL(_ id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        let listID = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
        if listID.hasPrefix("PL") || listID.hasPrefix("OL") || listID.hasPrefix("RD") || id.hasPrefix("VL") {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "music.youtube.com"
            components.path = "/playlist"
            components.queryItems = [URLQueryItem(name: "list", value: listID)]
            return components.url
        }
        return browseURL(id)
    }

    private static func artistURL(_ id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.youtube.com"
        components.path = id.hasPrefix("UC") ? "/channel/\(id)" : "/browse/\(id)"
        return components.url
    }

    private static func trackMessage(_ track: Track) -> String {
        guard !track.artist.isEmpty, track.artist != "Unknown Artist" else {
            return "Listen to \(track.title) on YouTube Music"
        }
        return "Listen to \(track.title) by \(track.artist) on YouTube Music"
    }
}
