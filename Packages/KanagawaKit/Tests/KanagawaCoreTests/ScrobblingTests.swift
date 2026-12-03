import Foundation
import Synchronization
import Testing
@testable import KanagawaCore

private final class StubScrobbleURLProtocol: URLProtocol, @unchecked Sendable {
    struct CapturedRequest: Sendable {
        let method: String
        let path: String
        let authorization: String?
        let body: Data
    }

    typealias Handler = @Sendable (CapturedRequest) -> (Int, Data)

    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(host: String, handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(host: String) {
        _ = handlers.withLock { $0.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let bodyData = Self.readBody(from: request)
        let captured = CapturedRequest(
            method: request.httpMethod ?? "GET",
            path: url.path,
            authorization: request.value(forHTTPHeaderField: "Authorization"),
            body: bodyData
        )
        let (status, responseBody) = handler(captured)
        guard let http = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }

        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !responseBody.isEmpty {
            client?.urlProtocol(self, didLoad: responseBody)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private func makeStubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubScrobbleURLProtocol.self]
    return URLSession(configuration: config)
}

@Test func normalizedBaseURLHandlesDefaultTrailingSlashesAndPiperSuffixes() {
    #expect(ListenBrainzClient.normalizedBaseURL(from: "")?.absoluteString == "https://api.listenbrainz.org")
    #expect(ListenBrainzClient.normalizedBaseURL(from: "https://piper.teal.fm/")?.absoluteString == "https://piper.teal.fm")
    #expect(ListenBrainzClient.normalizedBaseURL(from: "https://piper.teal.fm/1/")?.absoluteString == "https://piper.teal.fm")
    #expect(ListenBrainzClient.normalizedBaseURL(from: "https://piper.teal.fm/1/submit-listens")?.absoluteString == "https://piper.teal.fm")
    #expect(ListenBrainzClient.normalizedBaseURL(from: "not a url") == nil)
}

@Test func listenBrainzClientValidatesTokenAndSubmitsPlayingNowAndSingleListen() async throws {
    let host = "lb-\(UUID().uuidString.lowercased()).test"
    defer { StubScrobbleURLProtocol.unregister(host: host) }

    let captured = Mutex<[StubScrobbleURLProtocol.CapturedRequest]>([])
    StubScrobbleURLProtocol.register(host: host) { req in
        captured.withLock { $0.append(req) }
        if req.path == "/1/validate-token" {
            let json = Data(#"{"code":200,"valid":true,"user_name":"nat"}"#.utf8)
            return (200, json)
        }
        return (200, Data(#"{"status":"ok"}"#.utf8))
    }

    let client = ListenBrainzClient(session: makeStubSession())
    let endpoint = "https://\(host)/1/submit-listens"

    let user = try await client.validateToken("secret-tok", endpoint: endpoint)
    #expect(user == "nat")

    let track = Track(id: "vid123", title: "Midnight Train", artist: "Tricot", album: "THE", duration: 200)
    try await client.submitPlayingNow(track: track, duration: 200, token: "secret-tok", endpoint: endpoint)

    let listen = PendingListen(
        trackID: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationSeconds: 200,
        listenedAt: 1_700_000_000
    )
    try await client.submitListen(listen, token: "secret-tok", endpoint: endpoint)

    let requests = captured.withLock { $0 }
    #expect(requests.count == 3)
    #expect(requests[0].method == "GET")
    #expect(requests[0].path == "/1/validate-token")
    #expect(requests[0].authorization == "Token secret-tok")

    #expect(requests[1].method == "POST")
    #expect(requests[1].path == "/1/submit-listens")
    let playingNowJSON = try JSONSerialization.jsonObject(with: requests[1].body) as? [String: Any]
    #expect(playingNowJSON?["listen_type"] as? String == "playing_now")

    #expect(requests[2].method == "POST")
    #expect(requests[2].path == "/1/submit-listens")
    let singleJSON = try JSONSerialization.jsonObject(with: requests[2].body) as? [String: Any]
    #expect(singleJSON?["listen_type"] as? String == "single")
    let payload = singleJSON?["payload"] as? [[String: Any]]
    #expect(payload?.first?["listened_at"] as? Int == 1_700_000_000)
    let meta = payload?.first?["track_metadata"] as? [String: Any]
    #expect(meta?["artist_name"] as? String == "Tricot")
    #expect(meta?["track_name"] as? String == "Midnight Train")
    #expect(meta?["release_name"] as? String == "THE")
}

@Test func scrobbleSessionTrackerIgnoresForwardSeeksAndCapsLongTrackThresholdAt240s() {
    var tracker = ScrobbleSessionTracker()
    let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let started = tracker.start(trackID: "trk1", duration: 600, now: startedAt)
    #expect(started)

    // Large jump (forward seek) should not accumulate.
    let seekJump = tracker.update(trackID: "trk1", position: 300, duration: 600, isPlaying: true)
    #expect(seekJump == nil)
    #expect(tracker.accumulatedSeconds == 0)

    // Steady ticks up to 239s still under 240s cap; 240s crosses it once.
    var pos: TimeInterval = 300
    for _ in 0..<239 {
        pos += 1.0
        let tick = tracker.update(trackID: "trk1", position: pos, duration: 600, isPlaying: true)
        #expect(tick == nil)
    }
    let trigger = tracker.update(trackID: "trk1", position: pos + 1.0, duration: 600, isPlaying: true)
    #expect(trigger?.listenedAt == 1_700_000_000)
    #expect(trigger?.watchedSeconds == 240)

    // Subsequent updates and finish never double-scrobble.
    let afterTrigger = tracker.update(trackID: "trk1", position: pos + 2.0, duration: 600, isPlaying: true)
    #expect(afterTrigger == nil)
    let afterFinish = tracker.finish(trackID: "trk1", duration: 600)
    #expect(afterFinish == nil)

    // Short track under half threshold triggers on finish if >= 10s listened.
    var shortTracker = ScrobbleSessionTracker()
    shortTracker.start(trackID: "short", duration: 24, now: startedAt)
    for t in 1...10 {
        _ = shortTracker.update(trackID: "short", position: TimeInterval(t), duration: 24, isPlaying: true)
    }
    let finished = shortTracker.finish(trackID: "short", duration: 24)
    #expect(finished?.watchedSeconds == 10)
}

@Test func scrobbleConfigDecodesLegacyJSONAndSeparatesMusicVideoVsUGCToggles() throws {
    let legacyJSON = Data(#"{"listenBrainzEnabled":true,"listenBrainzEndpoint":"https://piper.teal.fm","youtubeHistoryEnabled":false}"#.utf8)
    let legacy = try JSONDecoder().decode(ScrobbleConfig.self, from: legacyJSON)
    #expect(legacy.listenBrainzEnabled == true)
    #expect(legacy.listenBrainzEndpoint == "https://piper.teal.fm")
    #expect(legacy.youtubeHistoryEnabled == false)
    #expect(legacy.scrobbleMusicVideos == false)
    #expect(legacy.scrobbleUGC == false)
    #expect(legacy.allowsListenBrainzScrobble(contentKind: .audioTrack, isAudioTrack: true))
    #expect(!legacy.allowsListenBrainzScrobble(contentKind: .musicVideo, isAudioTrack: false))
    #expect(!legacy.allowsListenBrainzScrobble(contentKind: .ugc, isAudioTrack: false))

    let onlyVideos = ScrobbleConfig(listenBrainzEnabled: true, scrobbleMusicVideos: true, scrobbleUGC: false)
    #expect(onlyVideos.allowsListenBrainzScrobble(contentKind: .musicVideo, isAudioTrack: false))
    #expect(!onlyVideos.allowsListenBrainzScrobble(contentKind: .ugc, isAudioTrack: false))

    let onlyUGC = ScrobbleConfig(listenBrainzEnabled: true, scrobbleMusicVideos: false, scrobbleUGC: true)
    let encoded = try JSONEncoder().encode(onlyUGC)
    let decoded = try JSONDecoder().decode(ScrobbleConfig.self, from: encoded)
    #expect(!decoded.scrobbleMusicVideos)
    #expect(decoded.scrobbleUGC)
    #expect(!decoded.allowsListenBrainzScrobble(contentKind: .musicVideo, isAudioTrack: false))
    #expect(decoded.allowsListenBrainzScrobble(contentKind: .ugc, isAudioTrack: false))
}
