import Foundation
import KanagawaCore

public struct EncodedAudioPacket: Equatable, Sendable {
    public let data: Data
    public let ptsSeconds: Double
    public let durationSeconds: Double
    public let discardPaddingNanoseconds: Int64

    public init(
        data: Data,
        ptsSeconds: Double,
        durationSeconds: Double,
        discardPaddingNanoseconds: Int64 = 0
    ) {
        self.data = data
        self.ptsSeconds = ptsSeconds
        self.durationSeconds = durationSeconds
        self.discardPaddingNanoseconds = discardPaddingNanoseconds
    }

    public var discardPaddingSamplesAt48kHz: Int {
        guard discardPaddingNanoseconds > 0 else { return 0 }
        return Int((Double(discardPaddingNanoseconds) / 1_000_000_000.0 * 48_000.0).rounded())
    }
}

public struct DemuxerHeader: Equatable, Sendable {
    public let container: AudioContainer
    public let sampleRate: Double
    public let channelCount: Int
    public let codecDelaySamples: Int
    public let magicCookie: Data?
    public let durationSeconds: Double?

    public init(
        container: AudioContainer,
        sampleRate: Double,
        channelCount: Int,
        codecDelaySamples: Int = 0,
        magicCookie: Data? = nil,
        durationSeconds: Double? = nil
    ) {
        self.container = container
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.codecDelaySamples = codecDelaySamples
        self.magicCookie = magicCookie
        self.durationSeconds = durationSeconds
    }
}

public enum DemuxerError: Error, LocalizedError, Sendable {
    case invalidHeader(String)
    case unsupportedCodec(String)
    case unexpectedEOF

    public var errorDescription: String? {
        switch self {
        case let .invalidHeader(detail):
            "Invalid container header: \(detail)"
        case let .unsupportedCodec(codec):
            "Unsupported audio codec in container: \(codec)"
        case .unexpectedEOF:
            "Unexpected end of audio stream."
        }
    }
}

public protocol AudioPacketDemuxer: Sendable {
    func parseHeader() async throws -> DemuxerHeader
    func byteOffset(forTime seconds: Double) async -> Int64?
    func seek(toTime seconds: Double) async throws
    func nextPacket() async throws -> EncodedAudioPacket?
}
