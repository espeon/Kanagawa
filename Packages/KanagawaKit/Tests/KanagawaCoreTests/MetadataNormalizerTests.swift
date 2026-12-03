import Foundation
import Synchronization
import Testing
@testable import KanagawaCore

private final class StubMetadataURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> (Int, Data)
    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(host: String, handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(host: String) {
        _ = handlers.withLock { $0.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body = Self.readBody(from: request)
        let (status, responseBody) = handler(request, body)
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
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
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

@Test func stripsPhoneticRomanizedTranscriptionsAndPreservesNativeScript() {
    #expect(MetadataNormalizer.stripRomanizedTranscription("まつり - Matsuri") == "まつり")
    #expect(MetadataNormalizer.stripRomanizedTranscription("Matsuri - まつり") == "まつり")
    #expect(MetadataNormalizer.stripRomanizedTranscription("夜に駆ける / Yoru ni Kakeru") == "夜に駆ける")
    #expect(MetadataNormalizer.stripRomanizedTranscription("ヨルシカ (Yorushika)") == "ヨルシカ")
    #expect(MetadataNormalizer.stripRomanizedTranscription("사랑해 - Saranghae") == "사랑해")
}

@Test func preservesVersionTagsTranslationsAndNonTranscribedPairs() {
    #expect(MetadataNormalizer.stripRomanizedTranscription("まつり - Live") == "まつり - Live")
    #expect(MetadataNormalizer.stripRomanizedTranscription("夜に駆ける - Acoustic") == "夜に駆ける - Acoustic")
    #expect(MetadataNormalizer.stripRomanizedTranscription("夜に駆ける - Into the Night") == "夜に駆ける - Into the Night")
    #expect(MetadataNormalizer.stripRomanizedTranscription("Radiohead - Creep") == "Radiohead - Creep")
    #expect(MetadataNormalizer.stripRomanizedTranscription("アイドル (Remix)") == "アイドル (Remix)")
}

@Test func listenBrainzClientNormalizesRomanizedTranscriptionsBeforeSubmitting() async throws {
    let host = "lb-norm-\(UUID().uuidString.lowercased()).test"
    defer { StubMetadataURLProtocol.unregister(host: host) }

    let capturedBodies = Mutex<[Data]>([])
    StubMetadataURLProtocol.register(host: host) { _, body in
        capturedBodies.withLock { $0.append(body) }
        return (200, Data(#"{"status":"ok"}"#.utf8))
    }

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubMetadataURLProtocol.self]
    let client = ListenBrainzClient(session: URLSession(configuration: config))

    let listen = PendingListen(
        trackID: "matsuri123",
        title: "まつり - Matsuri",
        artist: "藤井風 - Fujii Kaze",
        album: "LOVE ALL SERVE ALL",
        durationSeconds: 220,
        listenedAt: 1_700_000_000,
        isrc: "jppo02200123"
    )
    try await client.submitListen(listen, token: "secret-tok", endpoint: "https://\(host)")

    let noISRCListen = PendingListen(
        trackID: "no_isrc",
        title: "Midnight Train",
        artist: "Tricot",
        durationSeconds: 200,
        listenedAt: 1_700_000_500
    )
    try await client.submitListen(noISRCListen, token: "secret-tok", endpoint: "https://\(host)")

    let bodies = capturedBodies.withLock { $0 }
    #expect(bodies.count == 2)

    let firstJSON = try JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any]
    let firstPayload = firstJSON?["payload"] as? [[String: Any]]
    let meta = firstPayload?.first?["track_metadata"] as? [String: Any]
    #expect(meta?["track_name"] as? String == "まつり")
    #expect(meta?["artist_name"] as? String == "藤井風")
    #expect(meta?["release_name"] as? String == "LOVE ALL SERVE ALL")
    let firstInfo = meta?["additional_info"] as? [String: Any]
    #expect(firstInfo?["isrc"] as? String == "JPPO02200123")

    let secondJSON = try JSONSerialization.jsonObject(with: bodies[1]) as? [String: Any]
    let secondPayload = secondJSON?["payload"] as? [[String: Any]]
    let secondMeta = secondPayload?.first?["track_metadata"] as? [String: Any]
    let secondInfo = secondMeta?["additional_info"] as? [String: Any]
    #expect(secondInfo?["isrc"] == nil)
}
