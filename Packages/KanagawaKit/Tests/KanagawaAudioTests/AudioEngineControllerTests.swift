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

@Test func resetDeckMixControlsFlushesTimePitchEQCutoffsAndDelayState() {
    let controller = AudioEngineController()

    let initial = controller.deckMixStateForTesting(.a)
    #expect(initial.timePitchBypass)
    #expect(initial.highPassBypass)
    #expect(initial.lowPassBypass)
    #expect(initial.reverbBypass)

    controller.setDeckPlaybackRate(1.08, on: .a)
    controller.setDeckPitchCents(150.0, on: .a)
    controller.setDeckHighPass(frequencyHz: 1_250.0, on: .a)
    controller.setDeckLowPass(frequencyHz: 300.0, on: .a)
    controller.setDeckEchoDelay(delayTime: 0.35, wetDryMix: 45.0, on: .a)
    controller.setDeckReverb(wetDryMix: 36.0, on: .a)

    let active = controller.deckMixStateForTesting(.a)
    #expect(!active.timePitchBypass)
    #expect(!active.highPassBypass)
    #expect(!active.lowPassBypass)
    #expect(active.lowPassHz == 300.0)
    #expect(!active.delayBypass)
    #expect(!active.reverbBypass)

    controller.setDeckPlaybackRate(1.0, on: .a)
    controller.setDeckPitchCents(0.0, on: .a)
    #expect(controller.deckMixStateForTesting(.a).timePitchBypass)

    controller.setDeckPlaybackRate(0.92, on: .a)
    controller.resetDeckMixControls(on: .a)

    let reset = controller.deckMixStateForTesting(.a)
    #expect(reset.rate == 1.0)
    #expect(reset.pitch == 0.0)
    #expect(reset.timePitchBypass)
    #expect(reset.highPassHz == 25.0)
    #expect(reset.highPassBypass)
    #expect(reset.lowPassHz == 18_000.0)
    #expect(reset.lowPassBypass)
    #expect(reset.delayBypass)
    #expect(reset.reverbBypass)
}

@Test func voiceLevelEnvelopeTracksSilenceAndSpeechPeaks() throws {
    let format = try #require(
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)
    )
    let frameCount: AVAudioFrameCount = 9600 // 200ms: 100ms silent -> 100ms speech tone
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
    buffer.frameLength = frameCount

    let ptr = try #require(buffer.floatChannelData?[0])
    for i in 0..<4800 {
        ptr[i] = 0
    }
    for i in 4800..<9600 {
        ptr[i] = 0.25 * sin(2 * Float.pi * 220 * Float(i) / 48_000)
    }

    let envelope = AudioEngineController.voiceLevelEnvelope(from: buffer, hopSeconds: 1.0 / 30.0)
    #expect(envelope.count == 6)
    #expect(envelope.first == 0)
    #expect((envelope.last ?? 0) > 0.65)
    #expect(envelope.allSatisfy { $0 >= 0 && $0 <= 1 })
}

@Test func voiceNormalizationLiftsUltraQuietPausingTTSSpeechToBroadcastLevel() throws {
    let format = try #require(
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)
    )
    let frameCount: AVAudioFrameCount = 9600
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
    buffer.frameLength = frameCount

    // First half simulates low breath/pause noise floor; second half simulates ~ -35 dBFS neural TTS.
    for ch in 0..<2 {
        let ptr = try #require(buffer.floatChannelData?[ch])
        for i in 0..<4800 {
            ptr[i] = 0.004 * sin(2 * Float.pi * 120 * Float(i) / 48_000)
        }
        for i in 4800..<9600 {
            ptr[i] = 0.025 * sin(2 * Float.pi * 240 * Float(i) / 48_000)
        }
    }

    AudioEngineController.normalizeVoicePCMBuffer(buffer)

    let ptr = try #require(buffer.floatChannelData?[0])
    var speechSumSq: Double = 0
    var maxAbs: Float = 0
    for i in 4800..<9600 {
        let s = ptr[i]
        speechSumSq += Double(s * s)
        maxAbs = max(maxAbs, abs(s))
    }
    let speechRMSDb = 20.0 * Float(log10(sqrt(speechSumSq / 4800.0)))
    #expect(speechRMSDb > -16.5)
    #expect(speechRMSDb < -10.5)
    #expect(maxAbs <= 0.98)
}

