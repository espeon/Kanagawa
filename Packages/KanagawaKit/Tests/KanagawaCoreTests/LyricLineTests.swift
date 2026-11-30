import Testing
@testable import KanagawaCore

@Test func lyricLineProgressClampsAcrossStartAndEnd() {
    let line = LyricLine(id: "1", startTime: 10, endTime: 14, text: "Test line")

    #expect(line.progress(at: 8) == 0.0)
    #expect(line.progress(at: 10) == 0.0)
    #expect(line.progress(at: 12) == 0.5)
    #expect(line.progress(at: 14) == 1.0)
    #expect(line.progress(at: 18) == 1.0)

    let instant = LyricLine(id: "2", startTime: 5, endTime: 5, text: "Instant")
    #expect(instant.progress(at: 4) == 0.0)
    #expect(instant.progress(at: 5) == 1.0)
}
