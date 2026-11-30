import Foundation
import KanagawaCore

public actor FMP4AACDemuxer: AudioPacketDemuxer {
    private struct BoxHeader {
        let type: String
        let payloadOffset: Int64
        let totalSize: Int64
        var endOffset: Int64 { payloadOffset - headerLength + totalSize }
        let headerLength: Int64
    }

    private struct SidxEntry: Sendable {
        let timeSeconds: Double
        let byteOffset: Int64
    }

    private struct MoofRef: Sendable {
        let ptsSeconds: Double
        let byteOffset: Int64
    }

    private let reader: any ByteRangeReader
    private var header: DemuxerHeader?
    private var timescale: UInt32 = 44_100
    private var defaultSampleDuration: UInt32 = 1024
    private var defaultSampleSize: UInt32 = 0
    private var firstMoofOffset: Int64 = 0
    private var fileCursor: Int64 = 0
    private var sidxEntries: [SidxEntry] = []
    private var visitedMoofs: [MoofRef] = []
    private var pendingPackets: [EncodedAudioPacket] = []

    public init(reader: any ByteRangeReader) {
        self.reader = reader
    }

    public func parseHeader() async throws -> DemuxerHeader {
        if let header { return header }

        var offset: Int64 = 0
        var parsedSampleRate: Double = 44_100
        var parsedChannels = 2
        var parsedMagicCookie: Data?
        var parsedDuration: Double?
        var foundMoov = false

        while let box = try await readBoxHeader(at: offset) {
            if box.type == "moof" {
                firstMoofOffset = offset
                break
            }

            let payloadLength = Int(max(0, box.endOffset - box.payloadOffset))
            if box.type == "moov", payloadLength > 0 {
                let moovData = try await reader.read(offset: box.payloadOffset, length: payloadLength)
                let moovInfo = try parseMoov(moovData)
                timescale = moovInfo.timescale
                defaultSampleDuration = moovInfo.defaultSampleDuration
                defaultSampleSize = moovInfo.defaultSampleSize
                parsedSampleRate = moovInfo.sampleRate
                parsedChannels = moovInfo.channels
                parsedMagicCookie = moovInfo.magicCookie
                parsedDuration = moovInfo.durationSeconds
                foundMoov = true
            } else if box.type == "sidx", payloadLength > 0 {
                let sidxData = try await reader.read(offset: box.payloadOffset, length: payloadLength)
                parseSidx(sidxData, boxEndOffset: box.endOffset)
            }

            offset = box.endOffset
        }

        guard foundMoov else {
            throw DemuxerError.invalidHeader("Missing moov box in fMP4 stream")
        }

        let parsedHeader = DemuxerHeader(
            container: .fmp4AAC,
            sampleRate: parsedSampleRate,
            channelCount: parsedChannels,
            codecDelaySamples: 0,
            magicCookie: parsedMagicCookie,
            durationSeconds: parsedDuration
        )
        self.header = parsedHeader
        self.fileCursor = firstMoofOffset
        self.pendingPackets.removeAll()
        return parsedHeader
    }

    public func byteOffset(forTime seconds: Double) async -> Int64? {
        if !sidxEntries.isEmpty {
            var match: SidxEntry?
            for entry in sidxEntries {
                if entry.timeSeconds <= seconds {
                    match = entry
                } else {
                    break
                }
            }
            return match?.byteOffset ?? sidxEntries.first?.byteOffset
        }

        var match: MoofRef?
        for ref in visitedMoofs where ref.ptsSeconds <= seconds {
            match = ref
        }
        return match?.byteOffset
    }

    public func seek(toTime seconds: Double) async throws {
        if header == nil {
            _ = try await parseHeader()
        }
        pendingPackets.removeAll()

        if seconds <= 0 {
            fileCursor = firstMoofOffset
            return
        }

        if let offset = await byteOffset(forTime: seconds) {
            fileCursor = offset
            return
        }

        fileCursor = firstMoofOffset
        while let packet = try await nextPacket() {
            if packet.ptsSeconds + packet.durationSeconds >= seconds {
                pendingPackets.insert(packet, at: 0)
                return
            }
        }
    }

    public func nextPacket() async throws -> EncodedAudioPacket? {
        if header == nil {
            _ = try await parseHeader()
        }
        if !pendingPackets.isEmpty {
            return pendingPackets.removeFirst()
        }

        while let box = try await readBoxHeader(at: fileCursor) {
            if box.type == "moof" {
                let moofOffset = fileCursor
                let moofLen = Int(max(0, box.endOffset - box.payloadOffset))
                let moofData = try await reader.read(offset: box.payloadOffset, length: moofLen)
                let fragment = try parseMoof(moofData, moofStartOffset: moofOffset)

                visitedMoofs.append(MoofRef(ptsSeconds: fragment.startPTS, byteOffset: moofOffset))

                fileCursor = box.endOffset
                guard let mdatBox = try await readBoxHeader(at: fileCursor), mdatBox.type == "mdat" else {
                    continue
                }
                let mdatLen = Int(max(0, mdatBox.endOffset - mdatBox.payloadOffset))
                let mdatFull = try await reader.read(offset: mdatBox.payloadOffset, length: mdatLen)
                fileCursor = mdatBox.endOffset

                let baseSampleOffset: Int
                if let dataOffset = fragment.dataOffset {
                    baseSampleOffset = max(0, Int((moofOffset + Int64(dataOffset)) - mdatBox.payloadOffset))
                } else {
                    baseSampleOffset = 0
                }
                var cursor = baseSampleOffset
                var runningTicks = fragment.baseDecodeTime

                for sample in fragment.samples {
                    let size = Int(sample.size)
                    guard size > 0, cursor + size <= mdatFull.count else { break }
                    let slice = mdatFull.subdata(in: cursor..<(cursor + size))
                    let pts = Double(runningTicks) / Double(max(timescale, 1))
                    let duration = Double(sample.duration) / Double(max(timescale, 1))
                    pendingPackets.append(
                        EncodedAudioPacket(data: slice, ptsSeconds: pts, durationSeconds: duration)
                    )
                    cursor += size
                    runningTicks += UInt64(sample.duration)
                }

                if !pendingPackets.isEmpty {
                    return pendingPackets.removeFirst()
                }
            } else {
                fileCursor = box.endOffset
            }
        }

        return nil
    }

    // MARK: - Box Parsers

    private func readBoxHeader(at offset: Int64) async throws -> BoxHeader? {
        let probe = try await reader.read(offset: offset, length: 16)
        guard probe.count >= 8 else { return nil }

        let size32 = readUInt32(probe, at: 0)
        guard let type = String(data: probe.subdata(in: 4..<8), encoding: .ascii) else {
            return nil
        }

        if size32 == 1 {
            guard probe.count >= 16 else { return nil }
            let size64 = readUInt64(probe, at: 8)
            return BoxHeader(type: type, payloadOffset: offset + 16, totalSize: Int64(size64), headerLength: 16)
        }

        guard size32 >= 8 else { return nil }
        return BoxHeader(type: type, payloadOffset: offset + 8, totalSize: Int64(size32), headerLength: 8)
    }

    private func iterateSubBoxes(in data: Data, handler: (String, Data) throws -> Void) rethrows {
        var offset = 0
        while offset + 8 <= data.count {
            let size32 = Int(readUInt32(data, at: offset))
            guard size32 >= 8, offset + size32 <= data.count,
                  let type = String(data: data.subdata(in: (offset + 4)..<(offset + 8)), encoding: .ascii) else {
                break
            }
            let payload = data.subdata(in: (offset + 8)..<(offset + size32))
            try handler(type, payload)
            offset += size32
        }
    }

    private struct MoovInfo {
        var timescale: UInt32 = 44_100
        var defaultSampleDuration: UInt32 = 1024
        var defaultSampleSize: UInt32 = 0
        var sampleRate: Double = 44_100
        var channels: Int = 2
        var magicCookie: Data?
        var durationSeconds: Double?
    }

    private func parseMoov(_ data: Data) throws -> MoovInfo {
        var info = MoovInfo()
        var mvhdTimescale: UInt32 = 1000
        var mvhdDuration: UInt64 = 0
        var mdhdTimescale: UInt32 = 0
        var mdhdDuration: UInt64 = 0

        iterateSubBoxes(in: data) { type, payload in
            switch type {
            case "mvhd":
                let (ts, dur) = parseMvhdOrMdhd(payload)
                if ts > 0 { mvhdTimescale = ts }
                mvhdDuration = dur
            case "trak":
                iterateSubBoxes(in: payload) { trakType, trakPayload in
                    guard trakType == "mdia" else { return }
                    iterateSubBoxes(in: trakPayload) { mdiaType, mdiaPayload in
                        if mdiaType == "mdhd" {
                            let (ts, dur) = parseMvhdOrMdhd(mdiaPayload)
                            if ts > 0 { mdhdTimescale = ts }
                            mdhdDuration = dur
                        } else if mdiaType == "minf" {
                            iterateSubBoxes(in: mdiaPayload) { minfType, minfPayload in
                                guard minfType == "stbl" else { return }
                                iterateSubBoxes(in: minfPayload) { stblType, stblPayload in
                                    if stblType == "stsd" {
                                        let stsd = parseStsd(stblPayload)
                                        if let rate = stsd.sampleRate { info.sampleRate = rate }
                                        if let ch = stsd.channels { info.channels = ch }
                                        info.magicCookie = stsd.magicCookie
                                    }
                                }
                            }
                        }
                    }
                }
            case "mvex":
                iterateSubBoxes(in: payload) { mvexType, mvexPayload in
                    if mvexType == "trex", mvexPayload.count >= 24 {
                        info.defaultSampleDuration = readUInt32(mvexPayload, at: 12)
                        info.defaultSampleSize = readUInt32(mvexPayload, at: 16)
                    }
                }
            default:
                break
            }
        }

        if mdhdTimescale > 0 {
            info.timescale = mdhdTimescale
            if mdhdDuration > 0 {
                info.durationSeconds = Double(mdhdDuration) / Double(mdhdTimescale)
            }
        } else {
            info.timescale = UInt32(info.sampleRate)
            if mvhdDuration > 0, mvhdTimescale > 0 {
                info.durationSeconds = Double(mvhdDuration) / Double(mvhdTimescale)
            }
        }
        return info
    }

    private func parseMvhdOrMdhd(_ data: Data) -> (UInt32, UInt64) {
        guard !data.isEmpty else { return (0, 0) }
        let version = data[data.startIndex]
        if version == 0, data.count >= 20 {
            let ts = readUInt32(data, at: 12)
            let dur = UInt64(readUInt32(data, at: 16))
            return (ts, dur)
        } else if version == 1, data.count >= 32 {
            let ts = readUInt32(data, at: 20)
            let dur = readUInt64(data, at: 24)
            return (ts, dur)
        }
        return (0, 0)
    }

    private func parseStsd(_ data: Data) -> (sampleRate: Double?, channels: Int?, magicCookie: Data?) {
        guard data.count >= 16 else { return (nil, nil, nil) }
        let offset = 8
        let boxSize = Int(readUInt32(data, at: offset))
        guard boxSize >= 36, offset + boxSize <= data.count,
              let type = String(data: data.subdata(in: (offset + 4)..<(offset + 8)), encoding: .ascii),
              type == "mp4a" else {
            return (nil, nil, nil)
        }

        // MP4AudioSampleEntry: 8 bytes box header + 28 bytes AudioSampleEntry fields
        let channels = Int(readUInt16(data, at: offset + 24))
        let sampleRateFixed = readUInt32(data, at: offset + 32)
        let sampleRate = Double(sampleRateFixed >> 16)

        var magicCookie: Data?
        let children = data.subdata(in: (offset + 36)..<(offset + boxSize))
        iterateSubBoxes(in: children) { childType, childPayload in
            if childType == "esds", childPayload.count > 4 {
                magicCookie = extractAudioSpecificConfig(fromEsdsPayload: childPayload.subdata(in: 4..<childPayload.count))
            }
        }
        return (sampleRate > 0 ? sampleRate : nil, channels > 0 ? channels : nil, magicCookie)
    }

    private func extractAudioSpecificConfig(fromEsdsPayload data: Data) -> Data? {
        var offset = 0
        while offset < data.count {
            let tag = data[data.startIndex + offset]
            offset += 1

            var length = 0
            var sizeBytes = 0
            while offset < data.count && sizeBytes < 4 {
                let byte = Int(data[data.startIndex + offset])
                offset += 1
                sizeBytes += 1
                length = (length << 7) | (byte & 0x7F)
                if (byte & 0x80) == 0 { break }
            }

            guard offset + length <= data.count else { break }

            if tag == 0x05 {
                return data.subdata(in: offset..<(offset + length))
            } else if tag == 0x03 {
                guard length >= 3 else { break }
                let flags = data[data.startIndex + offset + 2]
                var skip = 3
                if (flags & 0x80) != 0 { skip += 2 }
                if (flags & 0x40) != 0, offset + skip < data.count {
                    skip += 1 + Int(data[data.startIndex + offset + skip])
                }
                if (flags & 0x20) != 0 { skip += 2 }
                offset += skip
            } else if tag == 0x04 {
                offset += 13
            } else {
                offset += length
            }
        }
        return nil
    }

    private func parseSidx(_ data: Data, boxEndOffset: Int64) {
        guard data.count >= 24 else { return }
        let version = data[data.startIndex]
        let sidxTimescale = readUInt32(data, at: 8)
        guard sidxTimescale > 0 else { return }

        var offset = 12
        let earliestPTS: UInt64
        let firstOffset: UInt64
        if version == 0 {
            earliestPTS = UInt64(readUInt32(data, at: offset))
            firstOffset = UInt64(readUInt32(data, at: offset + 4))
            offset += 8
        } else {
            guard data.count >= 32 else { return }
            earliestPTS = readUInt64(data, at: offset)
            firstOffset = readUInt64(data, at: offset + 8)
            offset += 16
        }

        let referenceCount = Int(readUInt16(data, at: offset + 2))
        offset += 4

        var runningPTS = earliestPTS
        var runningByteOffset = boxEndOffset + Int64(firstOffset)
        var parsed: [SidxEntry] = []
        parsed.reserveCapacity(referenceCount)

        for _ in 0..<referenceCount {
            guard offset + 12 <= data.count else { break }
            let word0 = readUInt32(data, at: offset)
            let referencedSize = Int64(word0 & 0x7FFF_FFFF)
            let subsegmentDuration = readUInt32(data, at: offset + 4)
            offset += 12

            parsed.append(
                SidxEntry(
                    timeSeconds: Double(runningPTS) / Double(sidxTimescale),
                    byteOffset: runningByteOffset
                )
            )
            runningPTS += UInt64(subsegmentDuration)
            runningByteOffset += referencedSize
        }

        if !parsed.isEmpty {
            sidxEntries = parsed
        }
    }

    private struct FragmentSample {
        let duration: UInt32
        let size: UInt32
    }

    private struct FragmentInfo {
        let baseDecodeTime: UInt64
        let dataOffset: Int32?
        let samples: [FragmentSample]
        let startPTS: Double
    }

    private func parseMoof(_ data: Data, moofStartOffset: Int64) throws -> FragmentInfo {
        var baseDecodeTime: UInt64 = 0
        var tfhdDuration = defaultSampleDuration
        var tfhdSize = defaultSampleSize
        var dataOffset: Int32?
        var samples: [FragmentSample] = []

        iterateSubBoxes(in: data) { type, payload in
            guard type == "traf" else { return }
            iterateSubBoxes(in: payload) { trafType, trafPayload in
                switch trafType {
                case "tfhd":
                    guard trafPayload.count >= 8 else { return }
                    let flags = readUInt32(trafPayload, at: 0) & 0x00FF_FFFF
                    var cursor = 8
                    if (flags & 0x000001) != 0 { cursor += 8 }
                    if (flags & 0x000002) != 0 { cursor += 4 }
                    if (flags & 0x000008) != 0, cursor + 4 <= trafPayload.count {
                        tfhdDuration = readUInt32(trafPayload, at: cursor)
                        cursor += 4
                    }
                    if (flags & 0x000010) != 0, cursor + 4 <= trafPayload.count {
                        tfhdSize = readUInt32(trafPayload, at: cursor)
                        cursor += 4
                    }
                case "tfdt":
                    guard trafPayload.count >= 8 else { return }
                    let version = trafPayload[trafPayload.startIndex]
                    if version == 0 {
                        baseDecodeTime = UInt64(readUInt32(trafPayload, at: 4))
                    } else if version == 1, trafPayload.count >= 12 {
                        baseDecodeTime = readUInt64(trafPayload, at: 4)
                    }
                case "trun":
                    guard trafPayload.count >= 8 else { return }
                    let flags = readUInt32(trafPayload, at: 0) & 0x00FF_FFFF
                    let sampleCount = Int(readUInt32(trafPayload, at: 4))
                    var cursor = 8
                    if (flags & 0x000001) != 0, cursor + 4 <= trafPayload.count {
                        dataOffset = Int32(bitPattern: readUInt32(trafPayload, at: cursor))
                        cursor += 4
                    }
                    if (flags & 0x000004) != 0 { cursor += 4 }

                    samples.reserveCapacity(sampleCount)
                    for _ in 0..<sampleCount {
                        var dur = tfhdDuration
                        var sz = tfhdSize
                        if (flags & 0x000100) != 0, cursor + 4 <= trafPayload.count {
                            dur = readUInt32(trafPayload, at: cursor)
                            cursor += 4
                        }
                        if (flags & 0x000200) != 0, cursor + 4 <= trafPayload.count {
                            sz = readUInt32(trafPayload, at: cursor)
                            cursor += 4
                        }
                        if (flags & 0x000400) != 0 { cursor += 4 }
                        if (flags & 0x000800) != 0 { cursor += 4 }
                        samples.append(FragmentSample(duration: dur, size: sz))
                    }
                default:
                    break
                }
            }
        }

        let startPTS = Double(baseDecodeTime) / Double(max(timescale, 1))
        return FragmentInfo(baseDecodeTime: baseDecodeTime, dataOffset: dataOffset, samples: samples, startPTS: startPTS)
    }

    private func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset]) << 8 | UInt16(data[data.startIndex + offset + 1])
    }

    private func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[data.startIndex + offset]) << 24)
            | (UInt32(data[data.startIndex + offset + 1]) << 16)
            | (UInt32(data[data.startIndex + offset + 2]) << 8)
            | UInt32(data[data.startIndex + offset + 3])
    }

    private func readUInt64(_ data: Data, at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(data[data.startIndex + offset + index])
        }
        return value
    }
}
