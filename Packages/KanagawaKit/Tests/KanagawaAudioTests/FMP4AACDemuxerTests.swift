import Foundation
import Testing
@testable import KanagawaAudio

private func be32(_ v: UInt32) -> Data {
    var d = Data()
    withUnsafeBytes(of: v.bigEndian) { d = Data($0) }
    return d
}

private func be16(_ v: UInt16) -> Data {
    var d = Data()
    withUnsafeBytes(of: v.bigEndian) { d = Data($0) }
    return d
}

private func box(_ type: String, payload: Data) -> Data {
    var out = be32(UInt32(8 + payload.count))
    out.append(Data(type.utf8))
    out.append(payload)
    return out
}

@Test func fmp4AACDemuxerParsesEsdsSidxAndMoofSamples() async throws {
    let ftyp = box("ftyp", payload: Data("isom\0\0\0\0isom".utf8))

    // esds payload: 4B fullbox + tag 0x03 (len 19) + 3B + tag 0x04 (len 15) + 13B + tag 0x05 (len 2) + [0x12, 0x10]
    var esds = Data([0, 0, 0, 0])
    esds.append(contentsOf: [0x03, 21, 0x00, 0x01, 0x00])
    esds.append(contentsOf: [0x04, 15])
    esds.append(Data(repeating: 0, count: 13))
    esds.append(contentsOf: [0x05, 2, 0x12, 0x10])
    let esdsBox = box("esds", payload: esds)

    // mp4a: 28B AudioSampleEntry (channels=2 at +16, samplerate=44100<<16 at +24) + esdsBox
    var mp4aPayload = Data(repeating: 0, count: 28)
    mp4aPayload.replaceSubrange(16..<18, with: be16(2))
    mp4aPayload.replaceSubrange(24..<28, with: be32(44_100 << 16))
    mp4aPayload.append(esdsBox)
    let mp4aBox = box("mp4a", payload: mp4aPayload)

    var stsdPayload = Data([0, 0, 0, 0]) // fullbox
    stsdPayload.append(be32(1)) // entry count
    stsdPayload.append(mp4aBox)
    let stsdBox = box("stsd", payload: stsdPayload)

    var mdhdPayload = Data([0, 0, 0, 0])
    mdhdPayload.append(be32(0)) // creation
    mdhdPayload.append(be32(0)) // modification
    mdhdPayload.append(be32(44_100)) // timescale
    mdhdPayload.append(be32(88_200)) // duration = 2.0s
    let mdhdBox = box("mdhd", payload: mdhdPayload)

    let stbl = box("stbl", payload: stsdBox)
    let minf = box("minf", payload: stbl)
    let mdia = box("mdia", payload: mdhdBox + minf)
    let trak = box("trak", payload: mdia)

    var trexPayload = Data(repeating: 0, count: 20)
    trexPayload.replaceSubrange(12..<16, with: be32(1024))
    trexPayload.replaceSubrange(16..<20, with: be32(4))
    let mvex = box("mvex", payload: box("trex", payload: trexPayload))

    let moov = box("moov", payload: trak + mvex)

    // Fragment 1: 2 AAC samples of 4 bytes each
    let sample1 = Data([0xAA, 0x01, 0x02, 0x03])
    let sample2 = Data([0xBB, 0x04, 0x05, 0x06])
    let mdatPayload = sample1 + sample2
    let mdat = box("mdat", payload: mdatPayload)

    // Build trun with data_offset pointing past moof + mdat header (8 bytes)
    let tfdtPayload = Data([0, 0, 0, 0]) + be32(0)
    let tfdt = box("tfdt", payload: tfdtPayload)

    var trunTemplate = Data([0, 0, 0x03, 0x01]) // flags: data_offset + sample_duration + sample_size
    trunTemplate.append(be32(2)) // sample count
    trunTemplate.append(be32(0)) // placeholder data_offset
    trunTemplate.append(be32(1024)); trunTemplate.append(be32(4))
    trunTemplate.append(be32(1024)); trunTemplate.append(be32(4))

    let trafTemplate = box("traf", payload: tfdt + box("trun", payload: trunTemplate))
    let moofSize = box("moof", payload: trafTemplate).count
    let actualDataOffset = UInt32(moofSize + 8)

    trunTemplate.replaceSubrange(8..<12, with: be32(actualDataOffset))
    let traf = box("traf", payload: tfdt + box("trun", payload: trunTemplate))
    let moof = box("moof", payload: traf)

    // sidx pointing to moof
    var sidxPayload = Data([0, 0, 0, 0])
    sidxPayload.append(be32(1)) // reference ID
    sidxPayload.append(be32(44_100)) // timescale
    sidxPayload.append(be32(0)) // earliest PTS
    sidxPayload.append(be32(0)) // first_offset = 0 immediately after sidx
    sidxPayload.append(be16(0)) // reserved
    sidxPayload.append(be16(1)) // 1 reference
    sidxPayload.append(be32(UInt32(moof.count + mdat.count))) // referenced size
    sidxPayload.append(be32(2048)) // subsegment duration
    sidxPayload.append(be32(0)) // SAP flags
    let sidx = box("sidx", payload: sidxPayload)

    let fileData = ftyp + moov + sidx + moof + mdat
    let demuxer = FMP4AACDemuxer(reader: InMemoryByteRangeReader(data: fileData))
    let header = try await demuxer.parseHeader()

    #expect(header.container == .fmp4AAC)
    #expect(header.sampleRate == 44_100)
    #expect(header.channelCount == 2)
    #expect(header.magicCookie == Data([0x12, 0x10]))
    #expect(header.durationSeconds == 2.0)

    let sidxOffset = await demuxer.byteOffset(forTime: 0)
    #expect(sidxOffset == Int64(ftyp.count + moov.count + sidx.count))

    let p1 = try await demuxer.nextPacket()
    #expect(p1?.data == sample1)
    #expect(p1?.ptsSeconds == 0.0)

    let p2 = try await demuxer.nextPacket()
    #expect(p2?.data == sample2)
    #expect(abs((p2?.ptsSeconds ?? 0) - (1024.0 / 44_100.0)) < 0.0001)
    #expect(try await demuxer.nextPacket() == nil)
}
