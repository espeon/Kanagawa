import Foundation
@testable import KanagawaAudio
import KanagawaCore
import Testing

@Test func localFileByteRangeReaderReadsSlicesAndReportsContentLength() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("sample.bin")
    let payload = Data((0..<128).map { UInt8($0) })
    try payload.write(to: fileURL)

    let reader = LocalFileByteRangeReader(fileURL: fileURL)
    let length = await reader.contentLength
    #expect(length == 128)

    let slice = try await reader.read(offset: 10, length: 16)
    #expect(slice == payload.subdata(in: 10..<26))

    let pastEOF = try await reader.read(offset: 200, length: 8)
    #expect(pastEOF.isEmpty)
}

@Test func promoteToOfflineCopiesFullyCachedFileWithoutNetworkTraffic() async throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let cacheDir = tempDir.appendingPathComponent("cache", isDirectory: true)
    let offlineDir = tempDir.appendingPathComponent("offline", isDirectory: true)
    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let payload = Data(repeating: 0xAB, count: 1024)
    let binURL = cacheDir.appendingPathComponent("trk_offline_774.bin")
    let metaURL = cacheDir.appendingPathComponent("trk_offline_774.meta.json")
    try payload.write(to: binURL)

    struct CacheMetadataFixture: Codable {
        var contentLength: Int64?
        var rangeMap: SparseRangeMap
        var lastAccessedAt: Date
    }
    let meta = CacheMetadataFixture(
        contentLength: Int64(payload.count),
        rangeMap: SparseRangeMap(ranges: [0..<Int64(payload.count)]),
        lastAccessedAt: Date()
    )
    try JSONEncoder().encode(meta).write(to: metaURL)

    let cache = ProgressiveRangeCache(directory: cacheDir)
    let stream = ResolvedStream(
        trackID: "trk_offline",
        url: URL(string: "https://unreachable.invalid/audio.bin")!,
        itag: 774,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 256_000,
        clientName: "WEB_REMIX",
        expiresAt: .distantFuture
    )

    let destURL = offlineDir.appendingPathComponent("trk_offline.webm")
    let promotedBytes = try await cache.promoteToOffline(stream: stream, destinationURL: destURL)
    #expect(promotedBytes == Int64(payload.count))
    #expect(try Data(contentsOf: destURL) == payload)
}
