import Foundation
import KanagawaCore

public enum EBMLReader {
    public struct VINT: Equatable, Sendable {
        public let value: UInt64
        public let length: Int
        public let isUnknownSize: Bool
    }

    public static func readVINT(from data: Data, at offset: Int, maskFirstBit: Bool) -> VINT? {
        guard offset >= 0, offset < data.count else { return nil }
        let first = data[data.startIndex + offset]
        guard first != 0 else { return nil }

        let length = first.leadingZeroBitCount + 1
        guard length >= 1, length <= 8, offset + length <= data.count else { return nil }

        let mask: UInt8 = maskFirstBit ? UInt8(0xFF >> length) : 0xFF
        var value = UInt64(first & mask)
        var allOnes = (first & UInt8(0xFF >> length)) == UInt8(0xFF >> length)

        for index in 1..<length {
            let byte = data[data.startIndex + offset + index]
            value = (value << 8) | UInt64(byte)
            if byte != 0xFF {
                allOnes = false
            }
        }

        return VINT(value: value, length: length, isUnknownSize: maskFirstBit && allOnes)
    }

    public static func readUInt(from data: Data, offset: Int, length: Int) -> UInt64 {
        guard length > 0, length <= 8, offset >= 0, offset + length <= data.count else { return 0 }
        var result: UInt64 = 0
        for index in 0..<length {
            result = (result << 8) | UInt64(data[data.startIndex + offset + index])
        }
        return result
    }

    public static func readInt(from data: Data, offset: Int, length: Int) -> Int64 {
        guard length > 0, length <= 8, offset >= 0, offset + length <= data.count else { return 0 }
        let first = data[data.startIndex + offset]
        var result: Int64 = (first & 0x80) != 0 ? -1 : 0
        for index in 0..<length {
            result = (result << 8) | Int64(data[data.startIndex + offset + index])
        }
        return result
    }

    public static func readFloat(from data: Data, offset: Int, length: Int) -> Double {
        guard offset >= 0, offset + length <= data.count else { return 0 }
        if length == 4 {
            let bits = UInt32(readUInt(from: data, offset: offset, length: 4))
            return Double(Float(bitPattern: bits))
        }
        if length == 8 {
            let bits = readUInt(from: data, offset: offset, length: 8)
            return Double(bitPattern: bits)
        }
        return 0
    }
}

public enum OpusTOC {
    public static func frameCount(in packet: Data) -> Int {
        guard let first = packet.first else { return 0 }
        let code = Int(first & 0x03)
        switch code {
        case 0:
            return 1
        case 1, 2:
            return 2
        case 3:
            guard packet.count >= 2 else { return 0 }
            return Int(packet[packet.startIndex + 1] & 0x3F)
        default:
            return 0
        }
    }

    public static func frameDurationSamplesAt48kHz(in packet: Data) -> Int {
        guard let first = packet.first else { return 0 }
        let config = Int(first >> 3)
        switch config {
        case 0...11:
            switch config % 4 {
            case 0: return 480
            case 1: return 960
            case 2: return 1920
            default: return 2880
            }
        case 12...15:
            return (config % 2 == 0) ? 480 : 960
        case 16...31:
            switch config % 4 {
            case 0: return 120
            case 1: return 240
            case 2: return 480
            default: return 960
            }
        default:
            return 960
        }
    }

    public static func sampleCountAt48kHz(in packet: Data) -> Int {
        frameCount(in: packet) * frameDurationSamplesAt48kHz(in: packet)
    }
}

public actor WebMOpusDemuxer: AudioPacketDemuxer {
    private enum ElementID {
        static let ebml: UInt64 = 0x1A45DFA3
        static let segment: UInt64 = 0x18538067
        static let seekHead: UInt64 = 0x114D9B74
        static let seek: UInt64 = 0x4DBB
        static let seekID: UInt64 = 0x53AB
        static let seekPosition: UInt64 = 0x53AC
        static let info: UInt64 = 0x1549A966
        static let timestampScale: UInt64 = 0x2AD7B1
        static let duration: UInt64 = 0x4489
        static let tracks: UInt64 = 0x1654AE6B
        static let trackEntry: UInt64 = 0xAE
        static let trackNumber: UInt64 = 0xD7
        static let codecID: UInt64 = 0x86
        static let codecDelay: UInt64 = 0x56AA
        static let audio: UInt64 = 0xE1
        static let samplingFrequency: UInt64 = 0xB5
        static let channels: UInt64 = 0x9F
        static let cues: UInt64 = 0x1C53BB6B
        static let cuePoint: UInt64 = 0xBB
        static let cueTime: UInt64 = 0xB3
        static let cueTrackPositions: UInt64 = 0xB7
        static let cueClusterPosition: UInt64 = 0xF1
        static let cluster: UInt64 = 0x1F43B675
        static let clusterTimestamp: UInt64 = 0xE7
        static let simpleBlock: UInt64 = 0xA3
        static let blockGroup: UInt64 = 0xA0
        static let block: UInt64 = 0xA1
        static let discardPadding: UInt64 = 0x75A2
    }

    private struct CueEntry: Sendable {
        let timeSeconds: Double
        let fileOffset: Int64
    }

    private struct ElementHeader {
        let id: UInt64
        let payloadOffset: Int64
        let payloadSize: Int64?
        let totalEndOffset: Int64?
    }

    private let reader: any ByteRangeReader
    private var fileCursor: Int64 = 0
    private var segmentPayloadOffset: Int64 = 0
    private var firstClusterOffset: Int64 = 0
    private var timestampScaleNs: UInt64 = 1_000_000
    private var opusTrackNumber: UInt64 = 1
    private var header: DemuxerHeader?
    private var cues: [CueEntry] = []

    // Cluster streaming state
    private var currentClusterEnd: Int64?
    private var currentClusterTimestampTicks: Int64 = 0
    private var pendingPackets: [EncodedAudioPacket] = []

    public init(reader: any ByteRangeReader) {
        self.reader = reader
    }

    public func parseHeader() async throws -> DemuxerHeader {
        if let header { return header }

        fileCursor = 0
        guard let ebml = try await readElementHeader(at: 0), ebml.id == ElementID.ebml else {
            throw DemuxerError.invalidHeader("Missing EBML header")
        }
        guard let ebmlEnd = ebml.totalEndOffset else {
            throw DemuxerError.invalidHeader("EBML header has unknown size")
        }

        guard let segment = try await readElementHeader(at: ebmlEnd), segment.id == ElementID.segment else {
            throw DemuxerError.invalidHeader("Missing Segment element")
        }
        segmentPayloadOffset = segment.payloadOffset

        var cursor = segment.payloadOffset
        let segmentLimit = segment.totalEndOffset ?? Int64.max

        var foundOpusTrack = false
        var sampleRate: Double = 48_000
        var channels = 2
        var codecDelaySamples = 312
        var durationTicks: Double?
        var cuesSeekOffset: Int64?

        while cursor < segmentLimit {
            guard let child = try await readElementHeader(at: cursor) else { break }
            if child.id == ElementID.cluster {
                firstClusterOffset = cursor
                break
            }
            guard let childEnd = child.totalEndOffset, let payloadSize = child.payloadSize else {
                break
            }

            if payloadSize > 0, payloadSize <= 4 * 1024 * 1024 {
                let payload = try await reader.read(offset: child.payloadOffset, length: Int(payloadSize))
                switch child.id {
                case ElementID.seekHead:
                    cuesSeekOffset = parseSeekHeadForCues(payload)
                case ElementID.info:
                    let (scale, dur) = parseInfo(payload)
                    timestampScaleNs = scale
                    durationTicks = dur
                case ElementID.tracks:
                    if let parsed = try parseTracks(payload) {
                        opusTrackNumber = parsed.trackNumber
                        sampleRate = parsed.sampleRate
                        channels = parsed.channels
                        codecDelaySamples = parsed.codecDelaySamples
                        foundOpusTrack = true
                    }
                case ElementID.cues:
                    parseCues(payload)
                default:
                    break
                }
            }
            cursor = childEnd
        }

        guard foundOpusTrack else {
            throw DemuxerError.unsupportedCodec("No A_OPUS track found in WebM container")
        }

        if cues.isEmpty, let cuesSeekOffset {
            let absCuesOffset = segmentPayloadOffset + cuesSeekOffset
            if let cuesElem = try await readElementHeader(at: absCuesOffset),
               cuesElem.id == ElementID.cues,
               let size = cuesElem.payloadSize,
               size > 0, size <= 4 * 1024 * 1024 {
                let payload = try await reader.read(offset: cuesElem.payloadOffset, length: Int(size))
                parseCues(payload)
            }
        }

        let durationSeconds = durationTicks.map { $0 * Double(timestampScaleNs) / 1_000_000_000.0 }
        let parsedHeader = DemuxerHeader(
            container: .webmOpus,
            sampleRate: sampleRate,
            channelCount: channels,
            codecDelaySamples: codecDelaySamples,
            magicCookie: nil,
            durationSeconds: durationSeconds
        )
        self.header = parsedHeader
        self.fileCursor = firstClusterOffset
        self.currentClusterEnd = nil
        self.pendingPackets.removeAll()
        return parsedHeader
    }

    public func byteOffset(forTime seconds: Double) async -> Int64? {
        guard !cues.isEmpty else { return nil }
        var candidate: CueEntry?
        for entry in cues {
            if entry.timeSeconds <= seconds {
                candidate = entry
            } else {
                break
            }
        }
        return candidate?.fileOffset ?? cues.first?.fileOffset
    }

    public func seek(toTime seconds: Double) async throws {
        if header == nil {
            _ = try await parseHeader()
        }
        pendingPackets.removeAll()
        currentClusterEnd = nil

        if seconds <= 0 {
            fileCursor = firstClusterOffset
            return
        }

        if let cueOffset = await byteOffset(forTime: seconds) {
            fileCursor = cueOffset
            return
        }

        fileCursor = firstClusterOffset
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

        while true {
            if let clusterEnd = currentClusterEnd, fileCursor >= clusterEnd {
                currentClusterEnd = nil
            }

            guard let element = try await readElementHeader(at: fileCursor) else {
                return nil
            }

            if element.id == ElementID.cluster {
                currentClusterEnd = element.totalEndOffset
                currentClusterTimestampTicks = 0
                fileCursor = element.payloadOffset
                continue
            }

            guard let size = element.payloadSize, let endOffset = element.totalEndOffset else {
                return nil
            }
            fileCursor = endOffset

            switch element.id {
            case ElementID.clusterTimestamp:
                let payload = try await reader.read(offset: element.payloadOffset, length: Int(size))
                currentClusterTimestampTicks = Int64(EBMLReader.readUInt(from: payload, offset: 0, length: payload.count))
            case ElementID.simpleBlock:
                let payload = try await reader.read(offset: element.payloadOffset, length: Int(size))
                let packets = decodeBlockPayload(payload, discardPaddingNs: 0)
                if !packets.isEmpty {
                    pendingPackets.append(contentsOf: packets)
                    return pendingPackets.removeFirst()
                }
            case ElementID.blockGroup:
                let payload = try await reader.read(offset: element.payloadOffset, length: Int(size))
                let packets = decodeBlockGroup(payload)
                if !packets.isEmpty {
                    pendingPackets.append(contentsOf: packets)
                    return pendingPackets.removeFirst()
                }
            default:
                break
            }
        }
    }

    // MARK: - Private Parsing Helpers

    private func readElementHeader(at offset: Int64) async throws -> ElementHeader? {
        let probe = try await reader.read(offset: offset, length: 16)
        guard !probe.isEmpty else { return nil }
        guard let idVint = EBMLReader.readVINT(from: probe, at: 0, maskFirstBit: false) else {
            return nil
        }
        guard let sizeVint = EBMLReader.readVINT(from: probe, at: idVint.length, maskFirstBit: true) else {
            return nil
        }
        let payloadOffset = offset + Int64(idVint.length + sizeVint.length)
        let payloadSize: Int64? = sizeVint.isUnknownSize ? nil : Int64(sizeVint.value)
        let totalEndOffset = payloadSize.map { payloadOffset + $0 }
        return ElementHeader(
            id: idVint.value,
            payloadOffset: payloadOffset,
            payloadSize: payloadSize,
            totalEndOffset: totalEndOffset
        )
    }

    private func iterateChildren(in data: Data, handler: (UInt64, Data) throws -> Void) rethrows {
        var offset = 0
        while offset < data.count {
            guard let idVint = EBMLReader.readVINT(from: data, at: offset, maskFirstBit: false),
                  let sizeVint = EBMLReader.readVINT(from: data, at: offset + idVint.length, maskFirstBit: true) else {
                break
            }
            let payloadStart = offset + idVint.length + sizeVint.length
            let payloadLength = Int(sizeVint.value)
            guard !sizeVint.isUnknownSize, payloadStart + payloadLength <= data.count else { break }
            let slice = data.subdata(in: payloadStart..<(payloadStart + payloadLength))
            try handler(idVint.value, slice)
            offset = payloadStart + payloadLength
        }
    }

    private func parseSeekHeadForCues(_ data: Data) -> Int64? {
        var foundOffset: Int64?
        iterateChildren(in: data) { id, child in
            guard id == ElementID.seek else { return }
            var entryID: UInt64?
            var entryPos: Int64?
            iterateChildren(in: child) { subID, subData in
                if subID == ElementID.seekID {
                    entryID = EBMLReader.readUInt(from: subData, offset: 0, length: subData.count)
                } else if subID == ElementID.seekPosition {
                    entryPos = Int64(EBMLReader.readUInt(from: subData, offset: 0, length: subData.count))
                }
            }
            if entryID == ElementID.cues, let entryPos {
                foundOffset = entryPos
            }
        }
        return foundOffset
    }

    private func parseInfo(_ data: Data) -> (UInt64, Double?) {
        var scale: UInt64 = 1_000_000
        var duration: Double?
        iterateChildren(in: data) { id, child in
            if id == ElementID.timestampScale {
                let parsed = EBMLReader.readUInt(from: child, offset: 0, length: child.count)
                if parsed > 0 { scale = parsed }
            } else if id == ElementID.duration {
                duration = EBMLReader.readFloat(from: child, offset: 0, length: child.count)
            }
        }
        return (scale, duration)
    }

    private func parseTracks(_ data: Data) throws -> (trackNumber: UInt64, sampleRate: Double, channels: Int, codecDelaySamples: Int)? {
        var result: (UInt64, Double, Int, Int)?
        iterateChildren(in: data) { id, entryData in
            guard id == ElementID.trackEntry else { return }
            var trackNo: UInt64 = 1
            var codec = ""
            var delayNs: UInt64?
            var rate: Double = 48_000
            var ch = 2

            iterateChildren(in: entryData) { subID, subData in
                switch subID {
                case ElementID.trackNumber:
                    trackNo = EBMLReader.readUInt(from: subData, offset: 0, length: subData.count)
                case ElementID.codecID:
                    codec = String(data: subData, encoding: .utf8) ?? ""
                case ElementID.codecDelay:
                    delayNs = EBMLReader.readUInt(from: subData, offset: 0, length: subData.count)
                case ElementID.audio:
                    iterateChildren(in: subData) { audioID, audioData in
                        if audioID == ElementID.samplingFrequency {
                            let parsed = EBMLReader.readFloat(from: audioData, offset: 0, length: audioData.count)
                            if parsed > 0 { rate = parsed }
                        } else if audioID == ElementID.channels {
                            let parsed = Int(EBMLReader.readUInt(from: audioData, offset: 0, length: audioData.count))
                            if parsed > 0 { ch = parsed }
                        }
                    }
                default:
                    break
                }
            }

            if codec == "A_OPUS" {
                let delaySamples = delayNs.map { Int((Double($0) / 1_000_000_000.0 * 48_000.0).rounded()) } ?? 312
                result = (trackNo, rate, ch, delaySamples)
            }
        }
        return result
    }

    private func parseCues(_ data: Data) {
        var parsed: [CueEntry] = []
        iterateChildren(in: data) { id, pointData in
            guard id == ElementID.cuePoint else { return }
            var ticks: UInt64?
            var clusterPos: Int64?

            iterateChildren(in: pointData) { subID, subData in
                if subID == ElementID.cueTime {
                    ticks = EBMLReader.readUInt(from: subData, offset: 0, length: subData.count)
                } else if subID == ElementID.cueTrackPositions {
                    iterateChildren(in: subData) { posID, posData in
                        if posID == ElementID.cueClusterPosition {
                            clusterPos = Int64(EBMLReader.readUInt(from: posData, offset: 0, length: posData.count))
                        }
                    }
                }
            }

            if let ticks, let clusterPos {
                let seconds = Double(ticks) * Double(timestampScaleNs) / 1_000_000_000.0
                parsed.append(CueEntry(timeSeconds: seconds, fileOffset: segmentPayloadOffset + clusterPos))
            }
        }
        cues = parsed.sorted { $0.timeSeconds < $1.timeSeconds }
    }

    private func decodeBlockGroup(_ data: Data) -> [EncodedAudioPacket] {
        var blockData: Data?
        var discardPaddingNs: Int64 = 0

        iterateChildren(in: data) { id, child in
            if id == ElementID.block {
                blockData = child
            } else if id == ElementID.discardPadding {
                discardPaddingNs = EBMLReader.readInt(from: child, offset: 0, length: child.count)
            }
        }

        guard let blockData else { return [] }
        return decodeBlockPayload(blockData, discardPaddingNs: discardPaddingNs)
    }

    private func decodeBlockPayload(_ data: Data, discardPaddingNs: Int64) -> [EncodedAudioPacket] {
        guard let trackVint = EBMLReader.readVINT(from: data, at: 0, maskFirstBit: true),
              trackVint.value == opusTrackNumber else {
            return []
        }
        let headerEnd = trackVint.length + 3
        guard data.count > headerEnd else { return [] }

        let relativeTicks = EBMLReader.readInt(from: data, offset: trackVint.length, length: 2)
        let flags = data[data.startIndex + trackVint.length + 2]
        let lacing = (flags >> 1) & 0x03
        let basePTS = Double(currentClusterTimestampTicks + relativeTicks) * Double(timestampScaleNs) / 1_000_000_000.0

        let frames = extractLacedFrames(from: data, startOffset: headerEnd, lacing: lacing)
        var packets: [EncodedAudioPacket] = []
        packets.reserveCapacity(frames.count)
        var runningPTS = basePTS

        for (index, frame) in frames.enumerated() {
            let samples = OpusTOC.sampleCountAt48kHz(in: frame)
            let duration = Double(samples) / 48_000.0
            let isLast = (index == frames.count - 1)
            packets.append(
                EncodedAudioPacket(
                    data: frame,
                    ptsSeconds: runningPTS,
                    durationSeconds: duration,
                    discardPaddingNanoseconds: isLast ? discardPaddingNs : 0
                )
            )
            runningPTS += duration
        }
        return packets
    }

    private func extractLacedFrames(from data: Data, startOffset: Int, lacing: UInt8) -> [Data] {
        guard startOffset < data.count else { return [] }
        if lacing == 0 {
            return [data.subdata(in: startOffset..<data.count)]
        }

        let frameCount = Int(data[data.startIndex + startOffset]) + 1
        var cursor = startOffset + 1
        guard frameCount > 0, cursor <= data.count else { return [] }

        var sizes: [Int] = []
        sizes.reserveCapacity(frameCount)

        if lacing == 2 { // Fixed-size lacing
            let remaining = data.count - cursor
            guard remaining % frameCount == 0 else { return [] }
            sizes = Array(repeating: remaining / frameCount, count: frameCount)
        } else if lacing == 1 { // Xiph lacing
            for _ in 0..<(frameCount - 1) {
                var size = 0
                while cursor < data.count {
                    let byte = Int(data[data.startIndex + cursor])
                    cursor += 1
                    size += byte
                    if byte < 255 { break }
                }
                sizes.append(size)
            }
            let consumed = sizes.reduce(0, +)
            sizes.append(max(0, data.count - cursor - consumed))
        } else { // EBML lacing (3)
            guard let firstSize = EBMLReader.readVINT(from: data, at: cursor, maskFirstBit: true) else {
                return []
            }
            cursor += firstSize.length
            var previousSize = Int64(firstSize.value)
            sizes.append(Int(previousSize))

            for _ in 1..<(frameCount - 1) {
                guard let deltaVint = EBMLReader.readVINT(from: data, at: cursor, maskFirstBit: true) else {
                    return []
                }
                cursor += deltaVint.length
                let bias = Int64((UInt64(1) << (7 * deltaVint.length - 1)) - 1)
                previousSize += Int64(deltaVint.value) - bias
                sizes.append(Int(max(0, previousSize)))
            }
            let consumed = sizes.reduce(0, +)
            sizes.append(max(0, data.count - cursor - consumed))
        }

        var frames: [Data] = []
        frames.reserveCapacity(sizes.count)
        for size in sizes {
            guard size > 0, cursor + size <= data.count else { break }
            frames.append(data.subdata(in: cursor..<(cursor + size)))
            cursor += size
        }
        return frames
    }
}
