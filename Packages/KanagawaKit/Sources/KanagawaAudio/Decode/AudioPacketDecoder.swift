import AudioToolbox
@preconcurrency import AVFAudio
import Foundation
import os

public enum AudioDecoderError: Error, LocalizedError, Sendable {
    case unsupportedInputFormat
    case converterCreationFailed
    case conversionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedInputFormat:
            "Could not construct CoreAudio input format for compressed packet."
        case .converterCreationFailed:
            "Failed to create AVAudioConverter for 48kHz Float32 output."
        case let .conversionFailed(reason):
            "Audio packet decode failed: \(reason)"
        }
    }
}

public protocol AudioPacketDecoder {
    var outputFormat: AVAudioFormat { get }
    func decode(_ packet: EncodedAudioPacket) throws -> AVAudioPCMBuffer
    func reset()
}

final class CoreAudioPacketConverter: AudioPacketDecoder {
    let outputFormat: AVAudioFormat
    private let inputFormat: AVAudioFormat
    private let converter: AVAudioConverter
    private let fallbackFrameCapacity: AVAudioFrameCount

    init(
        inputFormat: AVAudioFormat,
        fallbackFrameCapacity: AVAudioFrameCount = 2880
    ) throws {
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ) else {
            throw AudioDecoderError.unsupportedInputFormat
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioDecoderError.converterCreationFailed
        }
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        self.converter = converter
        self.fallbackFrameCapacity = fallbackFrameCapacity
    }

    func decode(_ packet: EncodedAudioPacket) throws -> AVAudioPCMBuffer {
        guard !packet.data.isEmpty else {
            return AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 0)!
        }

        let maxBytes = max(packet.data.count, 4096)
        let compressed = AVAudioCompressedBuffer(
            format: inputFormat,
            packetCapacity: 1,
            maximumPacketSize: maxBytes
        )
        compressed.packetCount = 1
        compressed.byteLength = UInt32(packet.data.count)
        packet.data.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                compressed.data.copyMemory(from: base, byteCount: packet.data.count)
            }
        }

        let variableFrames = UInt32(max(1, Int((packet.durationSeconds * inputFormat.sampleRate).rounded())))
        if let descs = compressed.packetDescriptions {
            descs[0] = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: variableFrames,
                mDataByteSize: UInt32(packet.data.count)
            )
        }

        let estimatedOutFrames = AVAudioFrameCount(
            max(Int(fallbackFrameCapacity), Int((packet.durationSeconds * outputFormat.sampleRate).rounded()) + 512)
        )
        guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: estimatedOutFrames) else {
            throw AudioDecoderError.conversionFailed("Could not allocate PCM buffer.")
        }

        let fed = OSAllocatedUnfairLock(initialState: false)
        var conversionError: NSError?
        let status = converter.convert(to: pcm, error: &conversionError) { _, outStatus in
            let alreadyFed = fed.withLock { state -> Bool in
                let previous = state
                state = true
                return previous
            }
            if alreadyFed {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return compressed
        }

        if let conversionError {
            throw AudioDecoderError.conversionFailed(conversionError.localizedDescription)
        }
        if status == .error {
            throw AudioDecoderError.conversionFailed("AVAudioConverter returned error status.")
        }

        return pcm
    }

    func reset() {
        converter.reset()
    }
}

public final class OpusPacketDecoder: AudioPacketDecoder {
    private let inner: CoreAudioPacketConverter

    public var outputFormat: AVAudioFormat { inner.outputFormat }

    public init(sampleRate: Double = 48_000, channelCount: Int = 2) throws {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate > 0 ? sampleRate : 48_000,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 0,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(max(channelCount, 1)),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            throw AudioDecoderError.unsupportedInputFormat
        }
        self.inner = try CoreAudioPacketConverter(inputFormat: format, fallbackFrameCapacity: 2880)
    }

    public func decode(_ packet: EncodedAudioPacket) throws -> AVAudioPCMBuffer {
        try inner.decode(packet)
    }

    public func reset() {
        inner.reset()
    }
}

public final class AACPacketDecoder: AudioPacketDecoder {
    private let inner: CoreAudioPacketConverter

    public var outputFormat: AVAudioFormat { inner.outputFormat }

    public init(sampleRate: Double = 44_100, channelCount: Int = 2, magicCookie: Data? = nil) throws {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate > 0 ? sampleRate : 44_100,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(max(channelCount, 1)),
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            throw AudioDecoderError.unsupportedInputFormat
        }
        if let magicCookie, !magicCookie.isEmpty {
            format.magicCookie = magicCookie
        }
        self.inner = try CoreAudioPacketConverter(inputFormat: format, fallbackFrameCapacity: 2048)
    }

    public func decode(_ packet: EncodedAudioPacket) throws -> AVAudioPCMBuffer {
        try inner.decode(packet)
    }

    public func reset() {
        inner.reset()
    }
}

public enum PCMBufferTrimmer {
    public static func trim(
        _ buffer: AVAudioPCMBuffer,
        leadingFrames: AVAudioFrameCount,
        trailingFrames: AVAudioFrameCount
    ) -> AVAudioPCMBuffer? {
        let totalTrim = leadingFrames + trailingFrames
        if totalTrim == 0 {
            return buffer
        }
        guard totalTrim < buffer.frameLength else {
            return nil
        }

        let remaining = buffer.frameLength - totalTrim
        guard let trimmed = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: remaining) else {
            return nil
        }
        trimmed.frameLength = remaining

        let channelCount = Int(buffer.format.channelCount)
        if let srcChannels = buffer.floatChannelData, let dstChannels = trimmed.floatChannelData {
            let byteCount = Int(remaining) * MemoryLayout<Float>.size
            for ch in 0..<channelCount {
                let srcPtr = srcChannels[ch].advanced(by: Int(leadingFrames))
                memcpy(dstChannels[ch], srcPtr, byteCount)
            }
            return trimmed
        }

        return nil
    }
}
