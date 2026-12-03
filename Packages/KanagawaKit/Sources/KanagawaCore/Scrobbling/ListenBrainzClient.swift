import Foundation

public struct ScrobbleConfig: Codable, Equatable, Sendable {
    public var listenBrainzEnabled: Bool
    public var listenBrainzEndpoint: String
    public var listenBrainzUsername: String?
    public var youtubeHistoryEnabled: Bool

    public init(
        listenBrainzEnabled: Bool = false,
        listenBrainzEndpoint: String = ListenBrainzClient.defaultEndpoint,
        listenBrainzUsername: String? = nil,
        youtubeHistoryEnabled: Bool = true
    ) {
        self.listenBrainzEnabled = listenBrainzEnabled
        self.listenBrainzEndpoint = listenBrainzEndpoint
        self.listenBrainzUsername = listenBrainzUsername
        self.youtubeHistoryEnabled = youtubeHistoryEnabled
    }
}

public struct PendingListen: Codable, Equatable, Sendable {
    public let trackID: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationSeconds: TimeInterval?
    public let listenedAt: Int

    public init(
        trackID: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationSeconds: TimeInterval? = nil,
        listenedAt: Int
    ) {
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.listenedAt = listenedAt
    }
}

public enum ListenBrainzError: Error, LocalizedError, Sendable, Equatable {
    case invalidEndpoint
    case missingToken
    case unauthorized
    case httpStatus(Int, String?)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "ListenBrainz server URL is invalid."
        case .missingToken:
            "Enter a ListenBrainz user token first."
        case .unauthorized:
            "ListenBrainz rejected the user token (unauthorized)."
        case let .httpStatus(code, detail):
            if let detail, !detail.isEmpty {
                "ListenBrainz HTTP \(code): \(detail)"
            } else {
                "ListenBrainz HTTP \(code)."
            }
        case .invalidResponse:
            "ListenBrainz returned an unexpected response."
        }
    }
}

public struct ListenBrainzClient: Sendable {
    public static let defaultEndpoint = "https://api.listenbrainz.org"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func normalizedBaseURL(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            trimmed = defaultEndpoint
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        let lower = trimmed.lowercased()
        for suffix in ["/1/submit-listens", "/1/validate-token", "/1"] {
            if lower.hasSuffix(suffix) {
                trimmed = String(trimmed.dropLast(suffix.count))
                while trimmed.hasSuffix("/") {
                    trimmed.removeLast()
                }
                break
            }
        }

        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return components.url
    }

    public func validateToken(_ token: String, endpoint: String) async throws -> String? {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            throw ListenBrainzError.missingToken
        }
        guard let baseURL = Self.normalizedBaseURL(from: endpoint) else {
            throw ListenBrainzError.invalidEndpoint
        }

        let url = baseURL.appending(path: "1/validate-token")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Token \(trimmedToken)", forHTTPHeaderField: "Authorization")
        request.setValue("Kanagawa", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ListenBrainzError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw ListenBrainzError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8)
            throw ListenBrainzError.httpStatus(http.statusCode, detail)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ListenBrainzError.invalidResponse
        }
        if let valid = json["valid"] as? Bool, !valid {
            throw ListenBrainzError.unauthorized
        }
        return json["user_name"] as? String
    }

    public func submitPlayingNow(
        track: Track,
        duration: TimeInterval?,
        token: String,
        endpoint: String
    ) async throws {
        let metadata = makeTrackMetadata(
            trackID: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: duration ?? track.duration
        )
        let body: [String: Any] = [
            "listen_type": "playing_now",
            "payload": [
                [
                    "track_metadata": metadata
                ]
            ]
        ]
        try await postSubmitListens(body: body, token: token, endpoint: endpoint)
    }

    public func submitListen(
        _ listen: PendingListen,
        token: String,
        endpoint: String
    ) async throws {
        let payloadItem: [String: Any] = [
            "listened_at": listen.listenedAt,
            "track_metadata": makeTrackMetadata(
                trackID: listen.trackID,
                title: listen.title,
                artist: listen.artist,
                album: listen.album,
                durationSeconds: listen.durationSeconds
            )
        ]
        let body: [String: Any] = [
            "listen_type": "single",
            "payload": [payloadItem]
        ]
        try await postSubmitListens(body: body, token: token, endpoint: endpoint)
    }

    public func submitBatch(
        _ listens: [PendingListen],
        token: String,
        endpoint: String
    ) async throws {
        guard !listens.isEmpty else { return }
        let payloadItems: [[String: Any]] = listens.map { listen in
            [
                "listened_at": listen.listenedAt,
                "track_metadata": makeTrackMetadata(
                    trackID: listen.trackID,
                    title: listen.title,
                    artist: listen.artist,
                    album: listen.album,
                    durationSeconds: listen.durationSeconds
                )
            ]
        }
        let body: [String: Any] = [
            "listen_type": listens.count == 1 ? "single" : "import",
            "payload": payloadItems
        ]
        try await postSubmitListens(body: body, token: token, endpoint: endpoint)
    }

    private func postSubmitListens(
        body: [String: Any],
        token: String,
        endpoint: String
    ) async throws {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            throw ListenBrainzError.missingToken
        }
        guard let baseURL = Self.normalizedBaseURL(from: endpoint) else {
            throw ListenBrainzError.invalidEndpoint
        }

        let url = baseURL.appending(path: "1/submit-listens")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Token \(trimmedToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Kanagawa", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ListenBrainzError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw ListenBrainzError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8)
            throw ListenBrainzError.httpStatus(http.statusCode, detail)
        }
    }

    private func makeTrackMetadata(
        trackID: String,
        title: String,
        artist: String,
        album: String?,
        durationSeconds: TimeInterval?
    ) -> [String: Any] {
        var additionalInfo: [String: Any] = [
            "media_player": "Kanagawa",
            "submission_client": "Kanagawa"
        ]
        if let durationSeconds, durationSeconds > 0 {
            additionalInfo["duration_ms"] = Int((durationSeconds * 1000).rounded())
        }
        if !trackID.isEmpty {
            additionalInfo["origin_url"] = "https://music.youtube.com/watch?v=\(trackID)"
        }

        var metadata: [String: Any] = [
            "artist_name": artist,
            "track_name": title,
            "additional_info": additionalInfo
        ]
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            metadata["release_name"] = album
        }
        return metadata
    }
}
