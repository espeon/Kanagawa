import Testing
@testable import KanagawaAudio

@Test func mergesOverlappingAndAdjacentRanges() {
    var map = SparseRangeMap()
    map.insert(0..<100)
    map.insert(200..<300)
    map.insert(100..<200)

    #expect(map.ranges == [0..<300])
    #expect(map.totalCachedBytes == 300)
    #expect(map.contains(50..<250))
    #expect(map.firstMissingRange(in: 0..<300) == nil)
    #expect(map.isComplete(contentLength: 300))
}

@Test func reportsFirstMissingSubrange() {
    var map = SparseRangeMap()
    map.insert(0..<64)
    map.insert(128..<256)

    #expect(map.firstMissingRange(in: 32..<192) == 64..<128)
    #expect(map.firstMissingRange(in: 192..<300) == 256..<300)
    #expect(!map.isComplete(contentLength: 256))
}
