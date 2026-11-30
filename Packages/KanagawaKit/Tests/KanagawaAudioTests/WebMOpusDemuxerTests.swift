import Foundation
import Testing
@testable import KanagawaAudio

private func vintSize(_ value: UInt64) -> Data {
    if value < 0x7F {
        return Data([UInt8(0x80 | value)])
    }
    if value < 0x3FFF {
        return Data([UInt8(0x40 | (value >> 8)), UInt8(value & 0xFF)])
    }
    fatalError("Unsupported test size")
}

private func ebmlElement(_ id: [UInt8], payload: Data) -> Data {
    var out = Data(id)
    out.append(vintSize(UInt64(payload.count)))
    out.append(payload)
    return out
}

@Test func ebmlReaderParsesVintsAndInts() {
    let data = Data([0x1A, 0x45, 0xDF, 0xA3, 0x84, 0xFF, 0xFF, 0xFF, 0xF0])
    let idVint = EBMLReader.readVINT(from: data, at: 0, maskFirstBit: false)
    #expect(idVint?.value == 0x1A45DFA3)
    #expect(idVint?.length == 4)

    let sizeVint = EBMLReader.readVINT(from: data, at: 4, maskFirstBit: true)
    #expect(sizeVint?.value == 4)
    #expect(sizeVint?.length == 1)

    let signed = EBMLReader.readInt(from: data, offset: 5, length: 4)
    #expect(signed == -16)
}

@Test func opusTOCComputesFrameAndSampleCounts() {
    // Config 16 (CELT 2.5ms = 120 samples) -> code 0 => 1 frame = 120 samples
    #expect(OpusTOC.frameCount(in: Data([16 << 3])) == 1)
    #expect(OpusTOC.sampleCountAt48kHz(in: Data([16 << 3])) == 120)

    // Config 17 (CELT 5ms = 240 samples) -> code 1 => 2 frames = 480 samples
    #expect(OpusTOC.frameCount(in: Data([(17 << 3) | 0x01])) == 2)
    #expect(OpusTOC.sampleCountAt48kHz(in: Data([(17 << 3) | 0x01])) == 480)

    // Config 19 (CELT 20ms = 960 samples) -> code 3 with 3 frames => 2880 samples
    #expect(OpusTOC.frameCount(in: Data([(19 << 3) | 0x03, 3])) == 3)
    #expect(OpusTOC.sampleCountAt48kHz(in: Data([(19 << 3) | 0x03, 3])) == 2880)
}

@Test func webmOpusDemuxerParsesHeaderCuesBlocksAndDiscardPadding() async throws {
    let ebml = ebmlElement([0x1A, 0x45, 0xDF, 0xA3], payload: Data([0x42, 0x86, 0x81, 0x01]))

    // Info: TimestampScale 1_000_000 (0x0F4240), Duration 1000.0 ms (float64)
    var infoPayload = ebmlElement([0x2A, 0xD7, 0xB1], payload: Data([0x0F, 0x42, 0x40]))
    var durBytes = Data(count: 8)
    let durBits = Double(1000.0).bitPattern.bigEndian
    withUnsafeBytes(of: durBits) { durBytes = Data($0) }
    infoPayload.append(ebmlElement([0x44, 0x89], payload: durBytes))
    let info = ebmlElement([0x15, 0x49, 0xA9, 0x66], payload: infoPayload)

    // TrackEntry: TrackNumber 1, CodecID A_OPUS, CodecDelay 6_500_000 ns (312 samples)
    var trackEntryPayload = ebmlElement([0xD7], payload: Data([0x01]))
    trackEntryPayload.append(ebmlElement([0x86], payload: Data("A_OPUS".utf8)))
    trackEntryPayload.append(ebmlElement([0x56, 0xAA], payload: Data([0x00, 0x63, 0x2E, 0xA0])))
    let tracks = ebmlElement([0x16, 0x54, 0xAE, 0x6B], payload: ebmlElement([0xAE], payload: trackEntryPayload))

    // Cluster 1 at offset after Info + Tracks + Cues (we build Cues after computing Cluster offsets)
    let opusPacket1 = Data([19 << 3, 0xAA, 0xBB]) // 20ms CELT, 960 samples
    var simpleBlock1 = Data([0x81, 0x00, 0x00, 0x00]) // track 1, rel 0ms, no lacing
    simpleBlock1.append(opusPacket1)

    let opusPacket2 = Data([19 << 3, 0xCC, 0xDD])
    var block2 = Data([0x81, 0x00, 0x14, 0x00]) // track 1, rel 20ms
    block2.append(opusPacket2)
    let discardNs: Int64 = 10_000_000 // 10ms = 480 samples at 48kHz
    var discardBytes = Data()
    withUnsafeBytes(of: discardNs.bigEndian) { discardBytes = Data($0) }
    var blockGroupPayload = ebmlElement([0xA1], payload: block2)
    blockGroupPayload.append(ebmlElement([0x75, 0xA2], payload: discardBytes))

    var clusterPayload = ebmlElement([0xE7], payload: Data([0x00]))
    clusterPayload.append(ebmlElement([0xA3], payload: simpleBlock1))
    clusterPayload.append(ebmlElement([0xA0], payload: blockGroupPayload))
    let cluster1 = ebmlElement([0x1F, 0x43, 0xB6, 0x75], payload: clusterPayload)

    // Cues pointing to Cluster 1
    let tempCueTrackPos = ebmlElement([0xB7], payload: ebmlElement([0xF1], payload: Data([0x00, 0x00])))
    let tempCuePoint = ebmlElement([0xBB], payload: ebmlElement([0xB3], payload: Data([0x00])) + tempCueTrackPos)
    let cueSize = ebmlElement([0x1C, 0x53, 0xBB, 0x6B], payload: tempCuePoint).count

    let cluster1PosInSegment = UInt16(info.count + tracks.count + cueSize)
    var posBytes = Data()
    withUnsafeBytes(of: cluster1PosInSegment.bigEndian) { posBytes = Data($0) }
    let cueTrackPos = ebmlElement([0xB7], payload: ebmlElement([0xF1], payload: posBytes))
    let cuePoint = ebmlElement([0xBB], payload: ebmlElement([0xB3], payload: Data([0x00])) + cueTrackPos)
    let cues = ebmlElement([0x1C, 0x53, 0xBB, 0x6B], payload: cuePoint)

    let segmentBody = info + tracks + cues + cluster1
    let segment = ebmlElement([0x18, 0x53, 0x80, 0x67], payload: segmentBody)
    let fileData = ebml + segment

    let demuxer = WebMOpusDemuxer(reader: InMemoryByteRangeReader(data: fileData))
    let header = try await demuxer.parseHeader()

    #expect(header.container == .webmOpus)
    #expect(header.codecDelaySamples == 312)
    #expect(header.durationSeconds == 1.0)
    #expect(await demuxer.byteOffset(forTime: 0) != nil)

    let p1 = try await demuxer.nextPacket()
    #expect(p1?.data == opusPacket1)
    #expect(p1?.ptsSeconds == 0.0)
    #expect(p1?.discardPaddingSamplesAt48kHz == 0)

    let p2 = try await demuxer.nextPacket()
    #expect(p2?.data == opusPacket2)
    #expect(p2?.ptsSeconds == 0.02)
    #expect(p2?.discardPaddingSamplesAt48kHz == 480)

    #expect(try await demuxer.nextPacket() == nil)

    try await demuxer.seek(toTime: 0.0)
    let replayed = try await demuxer.nextPacket()
    #expect(replayed?.data == opusPacket1)
}
