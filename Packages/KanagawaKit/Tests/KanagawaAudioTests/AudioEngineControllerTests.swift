import AVFAudio
import Foundation
import Testing
@testable import KanagawaAudio

@Test func engineGraphRaisesMaxFramesPerSliceBeforePrepare() {
    let controller = AudioEngineController()
    controller.prepareForTesting()

    for frames in controller.graphMaximumFramesPerSlice {
        #expect(frames >= AudioEngineController.minimumMaxFramesPerSlice)
    }

    controller.stopVoiceAudio()
}

@Test func voiceNormalizationBoostsQuietSpeechWithoutClipping() throws {
    let format = try #require(
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)
    )
    let frameCount: AVAudioFrameCount = 4800
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
    buffer.frameLength = frameCount

    let quietAmplitude: Float = 0.0316 // ~ -30 dBFS peak
    for ch in 0..<2 {
        let ptr = try #require(buffer.floatChannelData?[ch])
        for i in 0..<Int(frameCount) {
            ptr[i] = quietAmplitude * sin(2 * Float.pi * 440 * Float(i) / 48_000)
        }
    }

    AudioEngineController.normalizeVoicePCMBuffer(buffer)

    let ptr = try #require(buffer.floatChannelData?[0])
    var sumSquares: Double = 0
    var maxAbs: Float = 0
    for i in 0..<Int(frameCount) {
        let s = ptr[i]
        sumSquares += Double(s * s)
        maxAbs = max(maxAbs, abs(s))
    }
    let rmsDb = 20.0 * Float(log10(sqrt(sumSquares / Double(frameCount))))
    #expect(rmsDb > -18.0)
    #expect(rmsDb < -11.0)
    #expect(maxAbs <= 0.98)
}
