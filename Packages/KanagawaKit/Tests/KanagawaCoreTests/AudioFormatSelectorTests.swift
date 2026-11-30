import Foundation
import Testing
@testable import KanagawaCore

@Test func formatPriorityPrefers774Over141Over251Over140() {
    let f140 = AudioFormatCandidate(itag: 140, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", bitrate: 128_000, url: "https://a")
    let f251 = AudioFormatCandidate(itag: 251, mimeType: "audio/webm; codecs=\"opus\"", bitrate: 160_000, url: "https://b")
    let f141 = AudioFormatCandidate(itag: 141, mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", bitrate: 256_000, url: "https://c")
    let f774 = AudioFormatCandidate(itag: 774, mimeType: "audio/webm; codecs=\"opus\"", bitrate: 256_000, url: "https://d")

    #expect(AudioFormatSelector.selectBest(from: [f140, f251, f141, f774])?.itag == 774)
    #expect(AudioFormatSelector.selectBest(from: [f140, f251, f141])?.itag == 141)
    #expect(AudioFormatSelector.selectBest(from: [f140, f251])?.itag == 251)
    #expect(AudioFormatSelector.selectBest(from: [f140])?.itag == 140)
    #expect(AudioFormatSelector.selectBest(from: [f140, f251, f141, f774], preferAAC: true)?.itag == 141)
}

@Test func detectsContainersAndExpiry() {
    #expect(AudioContainer.detect(itag: 774, mimeType: "") == .webmOpus)
    #expect(AudioContainer.detect(itag: 251, mimeType: "") == .webmOpus)
    #expect(AudioContainer.detect(itag: 141, mimeType: "") == .fmp4AAC)
    #expect(AudioContainer.detect(itag: 140, mimeType: "") == .fmp4AAC)
    #expect(AudioContainer.detect(itag: 18, mimeType: "video/mp4") == .fmp4AAC)
    #expect(AudioContainer.detect(itag: 999, mimeType: "audio/flac") == nil)

    let now = Date(timeIntervalSince1970: 1_000)
    let stream = ResolvedStream(
        trackID: "abc",
        url: URL(string: "https://example.com/stream")!,
        itag: 774,
        container: .webmOpus,
        mimeType: "audio/webm",
        bitrate: 256_000,
        clientName: "IOS",
        expiresAt: now.addingTimeInterval(30)
    )
    #expect(stream.isExpired(now: now, safetyMargin: 60))
    #expect(!stream.isExpired(now: now, safetyMargin: 10))
}
