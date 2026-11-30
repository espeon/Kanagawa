import AVFAudio
import Foundation
import Testing
@testable import KanagawaAudio

@Test func trimsLeadingCodecDelayAndTrailingDiscardPadding() {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
    buffer.frameLength = 960

    if let channels = buffer.floatChannelData {
        for index in 0..<960 {
            channels[0][index] = Float(index)
            channels[1][index] = Float(index) * 2
        }
    }

    let trimmed = PCMBufferTrimmer.trim(buffer, leadingFrames: 312, trailingFrames: 148)
    #expect(trimmed?.frameLength == 500)
    #expect(trimmed?.floatChannelData?[0][0] == 312)
    #expect(trimmed?.floatChannelData?[1][0] == 624)
    #expect(trimmed?.floatChannelData?[0][499] == 811)

    let untouched = PCMBufferTrimmer.trim(buffer, leadingFrames: 0, trailingFrames: 0)
    #expect(untouched?.frameLength == 960)

    let emptied = PCMBufferTrimmer.trim(buffer, leadingFrames: 900, trailingFrames: 60)
    #expect(emptied == nil)
}

@Test func coreAudioOpusAndAACDecodersInitializeCleanly() throws {
    let opus = try OpusPacketDecoder(sampleRate: 48_000, channelCount: 2)
    #expect(opus.outputFormat.sampleRate == 48_000)

    let aac = try AACPacketDecoder(sampleRate: 44_100, channelCount: 2, magicCookie: Data([0x12, 0x10]))
    #expect(aac.outputFormat.sampleRate == 48_000)
}
