import Foundation

public struct LRCLIBPayload: Equatable, Sendable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String
}

public actor LRCLIBClient {
    private struct APIEntry: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let instrumental: Bool?
    }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(for track: Track) async throws -> LRCLIBPayload? {
        if let exact = try await queryGetEndpoint(for: track) {
            return exact
        }
        return try await querySearchEndpoint(for: track)
    }

    private func queryGetEndpoint(for track: Track) async throws -> LRCLIBPayload? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [
            URLQueryItem(name: "track_name", value: MetadataNormalizer.stripRomanizedTranscription(track.title)),
            URLQueryItem(name: "artist_name", value: MetadataNormalizer.stripRomanizedTranscription(track.artist))
        ]
        if let album = track.album, !album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: MetadataNormalizer.stripRomanizedTranscription(album)))
        }
        if let duration = track.duration, duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        components.queryItems = items

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Kanagawa/0.1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        let entry = try JSONDecoder().decode(APIEntry.self, from: data)
        return Self.mapEntry(entry)
    }

    private func querySearchEndpoint(for track: Track) async throws -> LRCLIBPayload? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: MetadataNormalizer.stripRomanizedTranscription(track.title)),
            URLQueryItem(name: "artist_name", value: MetadataNormalizer.stripRomanizedTranscription(track.artist))
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Kanagawa/0.1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        let entries = try JSONDecoder().decode([APIEntry].self, from: data)
        for entry in entries {
            if let mapped = Self.mapEntry(entry) {
                return mapped
            }
        }
        return nil
    }

    private static func mapEntry(_ entry: APIEntry) -> LRCLIBPayload? {
        if entry.instrumental == true {
            return nil
        }
        if let synced = entry.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LRCParser.parse(synced)
            if !parsed.isEmpty {
                let plain = parsed.map(\.text).joined(separator: "\n")
                return LRCLIBPayload(lines: parsed, isSynced: true, plainText: plain)
            }
        }
        if let plain = entry.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
            let lines = plain.components(separatedBy: .newlines).enumerated().map { idx, line in
                LyricLine(id: "lrc_plain_\(idx)", startTime: 0, endTime: 0, text: line)
            }
            return LRCLIBPayload(lines: lines, isSynced: false, plainText: plain)
        }
        return nil
    }
}
