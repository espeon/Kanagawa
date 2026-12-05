import Foundation
import Synchronization
import Testing
@testable import KanagawaAudio
import KanagawaCore

private final class StubRangeURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (statusCode: Int, headers: [String: String], body: Data)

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

        let responseData = handler(request)
        guard let http = HTTPURLResponse(
            url: url,
            statusCode: responseData.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: responseData.headers
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }

        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !responseData.body.isEmpty {
            client?.urlProtocol(self, didLoad: responseData.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func makeStubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubRangeURLProtocol.self]
    return URLSession(configuration: config)
}

private func vintSize(_ value: UInt64) -> Data {
    if value < 0x7F {
        return Data([UInt8(0x80 | value)])
    }
    if value < 0x3FFF {
        return Data([UInt8(0x40 | (value >> 8)), UInt8(value & 0xFF)])
    }
    if value < 0x1F_FFFF {
        return Data([
            UInt8(0x20 | (value >> 16)),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ])
    }
    fatalError("Unsupported test VINT size")
}

private func ebmlElement(_ id: [UInt8], payload: Data) -> Data {
    var out = Data(id)
    out.append(vintSize(UInt64(payload.count)))
    out.append(payload)
    return out
}

private func makeWebMWithVoidAcrossChunkBoundary() -> Data {
    let ebml = ebmlElement([0x1A, 0x45, 0xDF, 0xA3], payload: Data([0x42, 0x86, 0x81, 0x01]))
    let infoPayload = ebmlElement([0x2A, 0xD7, 0xB1], payload: Data([0x0F, 0x42, 0x40]))
    let info = ebmlElement([0x15, 0x49, 0xA9, 0x66], payload: infoPayload)

    var trackEntryPayload = ebmlElement([0xD7], payload: Data([0x01]))
    trackEntryPayload.append(ebmlElement([0x86], payload: Data("A_OPUS".utf8)))
    let tracks = ebmlElement([0x16, 0x54, 0xAE, 0x6B], payload: ebmlElement([0xAE], payload: trackEntryPayload))

    // Valid silent Opus packet (config 19 = 20ms CELT, 960 samples).
    let opusPacket = Data([19 << 3, 0xFF, 0xFE])
    var simpleBlock = Data([0x81, 0x00, 0x00, 0x00])
    simpleBlock.append(opusPacket)

    // Void element pushes total file size past the 64 KiB first chunk so the next read triggers chunk 2.
    let fillerVoid = ebmlElement([0xEC], payload: Data(repeating: 0x00, count: 66 * 1024))

    var clusterPayload = ebmlElement([0xE7], payload: Data([0x00]))
    clusterPayload.append(ebmlElement([0xA3], payload: simpleBlock))
    clusterPayload.append(fillerVoid)
    clusterPayload.append(ebmlElement([0xA3], payload: simpleBlock))
    let cluster = ebmlElement([0x1F, 0x43, 0xB6, 0x75], payload: clusterPayload)

    let segment = ebmlElement([0x18, 0x53, 0x80, 0x67], payload: info + tracks + cluster)
    return ebml + segment
}

@Test func cachedStreamReaderUpdatesStreamURLAndSendsUserAgent() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let hostA = "stream-a-\(UUID().uuidString.lowercased()).test"
    let hostB = "stream-b-\(UUID().uuidString.lowercased()).test"
    defer {
        StubRangeURLProtocol.unregister(host: hostA)
        StubRangeURLProtocol.unregister(host: hostB)
    }

    let payload = Data((0..<(96 * 1024)).map { UInt8($0 & 0xFF) })
    let recordedAgents = Mutex<[String: String]>([:])

    StubRangeURLProtocol.register(host: hostA) { request in
        if let ua = request.value(forHTTPHeaderField: "User-Agent") {
            recordedAgents.withLock { $0[hostA] = ua }
        }
        let end = min(64 * 1024, payload.count)
        return (
            206,
            ["Content-Range": "bytes 0-\(end - 1)/\(payload.count)"],
            payload.subdata(in: 0..<end)
        )
    }

    StubRangeURLProtocol.register(host: hostB) { request in
        if let ua = request.value(forHTTPHeaderField: "User-Agent") {
            recordedAgents.withLock { $0[hostB] = ua }
        }
        let start = 64 * 1024
        return (
            206,
            ["Content-Range": "bytes \(start)-\(payload.count - 1)/\(payload.count)"],
            payload.subdata(in: start..<payload.count)
        )
    }

    let cache = ProgressiveRangeCache(
        directory: tempDir,
        chunkSize: 64 * 1024,
        session: makeStubSession()
    )

    let streamA = ResolvedStream(
        trackID: "trk_refresh",
        url: URL(string: "https://\(hostA)/audio.webm")!,
        itag: 251,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 160_000,
        clientName: "VISIONOS",
        userAgent: "AgentA/1.0",
        expiresAt: .distantFuture
    )
    let readerA = await cache.reader(for: streamA)
    let firstSlice = try await readerA.read(offset: 0, length: 16)
    #expect(firstSlice == payload.subdata(in: 0..<16))

    let streamB = ResolvedStream(
        trackID: "trk_refresh",
        url: URL(string: "https://\(hostB)/audio.webm")!,
        itag: 251,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 160_000,
        clientName: "WEB_REMIX",
        userAgent: "AgentB/2.0",
        expiresAt: .distantFuture
    )
    let readerB = await cache.reader(for: streamB)
    let secondSlice = try await readerB.read(offset: 64 * 1024, length: 16)
    #expect(secondSlice == payload.subdata(in: (64 * 1024)..<(64 * 1024 + 16)))

    let agents = recordedAgents.withLock { $0 }
    #expect(agents[hostA] == "AgentA/1.0")
    #expect(agents[hostB] == "AgentB/2.0")
}

@Test func audioPipelineEmitsStreamInterruptedAndStopsProgressOnMidStream403() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let host = "midstream-403-\(UUID().uuidString.lowercased()).test"
    defer { StubRangeURLProtocol.unregister(host: host) }

    let webmPayload = makeWebMWithVoidAcrossChunkBoundary()
    StubRangeURLProtocol.register(host: host) { request in
        let rangeHeader = request.value(forHTTPHeaderField: "Range") ?? ""
        if rangeHeader.hasPrefix("bytes=0-") {
            let chunkEnd = min(64 * 1024, webmPayload.count)
            return (
                206,
                ["Content-Range": "bytes 0-\(chunkEnd - 1)/\(webmPayload.count)"],
                webmPayload.subdata(in: 0..<chunkEnd)
            )
        }
        return (403, [:], Data())
    }

    let cache = ProgressiveRangeCache(
        directory: tempDir,
        chunkSize: 64 * 1024,
        session: makeStubSession()
    )
    let pipeline = AudioPipeline(cache: cache)
    let stream = ResolvedStream(
        trackID: "trk_403",
        url: URL(string: "https://\(host)/audio.webm")!,
        itag: 251,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 160_000,
        clientName: "VISIONOS",
        userAgent: "TestAgent/1.0",
        expiresAt: .distantFuture
    )

    let collected = Mutex<[AudioPipelineEvent]>([])
    let consumer = Task {
        for await event in pipeline.events {
            collected.withLock { $0.append(event) }
            if case .streamInterrupted = event {
                break
            }
        }
    }

    await pipeline.play(stream: stream, startTime: 0)
    await consumer.value

    // Ensure progress loop was cancelled cleanly and emits nothing else.
    try await Task.sleep(for: .milliseconds(350))
    await pipeline.stop()

    let events = collected.withLock { $0 }
    let interrupted = events.compactMap { event -> (String, Int?)? in
        if case let .streamInterrupted(trackID, _, httpStatus, _) = event {
            return (trackID, httpStatus)
        }
        return nil
    }
    #expect(interrupted.count == 1)
    #expect(interrupted.first?.0 == "trk_403")
    #expect(interrupted.first?.1 == 403)

    if let interruptedIndex = events.firstIndex(where: {
        if case .streamInterrupted = $0 { return true }
        return false
    }) {
        #expect(interruptedIndex == events.count - 1)
    }
}

@Test func cachedStreamReaderRecoversWhenCacheDirectoryIsDeleted() async throws {
    let host = "cache-dir-recovery-\(UUID().uuidString).test"
    let payload = Data((0..<256).map { UInt8($0 & 0xFF) })

    StubRangeURLProtocol.register(host: host) { request in
        let rangeHeader = request.value(forHTTPHeaderField: "Range") ?? "bytes=0-255"
        let trimmed = rangeHeader.replacingOccurrences(of: "bytes=", with: "")
        let parts = trimmed.split(separator: "-")
        let start = Int(parts[0]) ?? 0
        let requestedEnd = Int(parts[1]) ?? (payload.count - 1)
        let clampedEnd = min(requestedEnd, payload.count - 1)
        let slice = payload.subdata(in: start..<(clampedEnd + 1))
        return (
            206,
            ["Content-Range": "bytes \(start)-\(clampedEnd)/\(payload.count)"],
            slice
        )
    }
    defer { StubRangeURLProtocol.unregister(host: host) }

    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let cacheDir = tempRoot.appendingPathComponent("nested/KanagawaAudioCache", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let cache = ProgressiveRangeCache(directory: cacheDir, session: makeStubSession())
    let stream = ResolvedStream(
        trackID: "wFmC7GPLTEs",
        url: URL(string: "https://\(host)/audio.webm")!,
        itag: 774,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 297_000,
        clientName: "WEB_REMIX",
        expiresAt: .distantFuture
    )

    let reader = await cache.reader(for: stream)

    // Simulate cache directory deletion before initial write.
    try FileManager.default.removeItem(at: cacheDir)
    let firstRead = try await reader.read(offset: 0, length: 64)
    #expect(firstRead == payload.subdata(in: 0..<64))

    let binURL = cacheDir.appendingPathComponent("wFmC7GPLTEs_774.bin")
    let metaURL = cacheDir.appendingPathComponent("wFmC7GPLTEs_774.meta.json")
    #expect(FileManager.default.fileExists(atPath: binURL.path))
    #expect(FileManager.default.fileExists(atPath: metaURL.path))

    // Simulate cache directory deletion while keeping the same CachedStreamReader instance.
    try FileManager.default.removeItem(at: cacheDir)
    let secondRead = try await reader.read(offset: 0, length: 64)
    #expect(secondRead == payload.subdata(in: 0..<64))
    #expect(FileManager.default.fileExists(atPath: binURL.path))
    #expect(FileManager.default.fileExists(atPath: metaURL.path))
}
