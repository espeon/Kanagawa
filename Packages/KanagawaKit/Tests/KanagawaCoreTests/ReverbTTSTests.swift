import Foundation
import Testing
@testable import KanagawaCore

@Test func reverbTokenizerHandlesAddedSpecialTokensAndBPEMerges() throws {
    let json = """
    {
      "model": {
        "type": "BPE",
        "vocab": {
          "a": 0,
          "b": 1,
          "ab": 2,
          "Ġ": 3,
          "Ġc": 4,
          "c": 5
        },
        "merges": [
          "a b",
          "Ġ c"
        ]
      },
      "added_tokens": [
        {"id": 100, "content": "<|text_start|>"},
        {"id": 101, "content": "<|text_end|>"}
      ]
    }
    """
    let tokenizer = try ReverbTokenizer(data: Data(json.utf8))
    let ids = tokenizer.encode("<|text_start|>ab c<|text_end|>")
    #expect(ids == [100, 2, 4, 101])
}

@Test func reverbVoiceParsesValidJSONAndRejectsMalformedCodes() throws {
    let valid = """
    {"language":"en","transcript":"hello world","speech_frames":12,"codes":[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15]}
    """
    let voice = try ReverbVoice.parse(from: Data(valid.utf8))
    #expect(voice.language == "en")
    #expect(voice.transcript == "hello world")
    #expect(voice.speechFrames == 12)
    #expect(voice.frameCount == 2)

    let badLength = #"{"language":"en","transcript":"hi","codes":[0,1,2]}"#
    #expect(throws: ReverbTTSError.self) {
        _ = try ReverbVoice.parse(from: Data(badLength.utf8))
    }

    let outOfRange = #"{"language":"en","transcript":"hi","codes":[0,1,2,3,4,5,6,1024]}"#
    #expect(throws: ReverbTTSError.self) {
        _ = try ReverbVoice.parse(from: Data(outOfRange.utf8))
    }
}

@Test func reverbTextPipelinePromptPartitionScheduleAndSilenceTrim() {
    let prompt = ReverbTextPipeline.buildPrompt(language: "en", transcript: "Ref text.", text: "Next track.")
    #expect(prompt == "<|denoise|><|lang_start|>en<|lang_end|><|instruct_start|>None<|instruct_end|><|text_start|>Ref text. Next track.<|text_end|>")

    #expect(ReverbTextPipeline.roundHalfEven(2.5) == 2)
    #expect(ReverbTextPipeline.roundHalfEven(3.5) == 4)

    let schedule = ReverbTextPipeline.commitSchedule(steps: 6)
    #expect(schedule.count == 7)
    #expect(schedule.first == 0.0)
    #expect(abs((schedule.last ?? 0) - 1.0) < 1e-9)

    let shortEst = ReverbTextPipeline.estimateTargetFrames(text: "hi", referenceText: "hello world", referenceFrames: 100)
    #expect(shortEst >= 1)

    #expect(ReverbTextPipeline.pauseAfter("Next track...") == 1.0)
    #expect(ReverbTextPipeline.pauseAfter("Ready?\"") == 0.5)
    #expect(ReverbTextPipeline.pauseAfter("Go.") == 0.375)

    let chunks = ReverbTextPipeline.partitionText(
        "First sentence. Second sentence, with a pause. Third sentence.",
        maxDuration: 3.0,
        duration: { Double($0.count) * 0.1 }
    )
    #expect(chunks.count >= 2)
    #expect(chunks.joined(separator: " ") == "First sentence. Second sentence, with a pause. Third sentence.")

    let frames = 4
    var tokens = [Int64](repeating: ReverbTextPipeline.maskCode, count: ReverbTextPipeline.codebooks * frames)
    var rng = ReverbTextPipeline.Mulberry32(seed: 42)
    let conf = [Float](repeating: -0.2, count: 2 * frames)
    let pred = (0..<(2 * frames)).map { Int64($0 + 1) }
    let held = [Float](repeating: -0.5, count: 2 * frames)
    for step in 0..<6 {
        ReverbTextPipeline.samplePass(
            tokens: &tokens,
            frames: frames,
            confidence: conf,
            prediction: pred,
            held: held,
            step: step,
            schedule: schedule,
            remaskRatio: 0.25,
            rng: &rng
        )
    }
    #expect(tokens.prefix(2 * frames).allSatisfy { $0 != ReverbTextPipeline.maskCode })
    #expect(tokens.dropFirst(2 * frames).allSatisfy { $0 == ReverbTextPipeline.maskCode })

    let silence = [Float](repeating: 0, count: 2400 * 5) // 5 * 100ms
    let tone = (0..<4800).map { Float(sin(Double($0) * 0.1) * 0.5) } // 200ms
    let trimmed = ReverbTextPipeline.trimSilence(audio: silence + tone + silence, thresholdDb: -50, keepSeconds: 0.1)
    #expect(trimmed.count < silence.count * 2 + tone.count)
    #expect(trimmed.count >= tone.count)
}

@Test func djVoiceConfigDecodesLegacyJSONWithReverbDefaults() throws {
    let legacy = #"{"provider":"pocketTTS","voiceEnabled":true}"#
    let decoded = try JSONDecoder().decode(DJVoiceConfig.self, from: Data(legacy.utf8))
    #expect(decoded.provider == .pocketTTS)
    #expect(decoded.reverbTTSModelVariant == .int4)
    #expect(decoded.reverbTTSEncoderVariant == .int8)
    #expect(decoded.reverbTTSVoiceID == "en_female_narrator")
    #expect(decoded.reverbTTSSpeed == 1.0)
    #expect(decoded.reverbTTSUseCustomVoice == false)
    #expect(decoded.reverbTTSCustomTranscript.isEmpty)
    #expect(decoded.reverbTTSCustomLanguage == "en")
}

@Test func reverbVoiceRoundTripsJSONAndComputesSpeechLength() throws {
    let codes = (0..<16).map(Int64.init)
    let original = ReverbVoice(codes: codes, transcript: "Hello there.", language: "en", speechFrames: 2)
    let data = try original.toJSONData()
    let reparsed = try ReverbVoice.parse(from: data)
    #expect(reparsed == original)

    let silence1s = [Float](repeating: 0, count: 24_000)
    let toneHalfS = (0..<12_000).map { Float(sin(Double($0) * 0.1) * 0.4) }
    // Leading 1s silence capped to 0.1s, trailing 1s silence capped to 0.2s, inner 1s pause capped to 0.5s.
    let clip = silence1s + toneHalfS + silence1s + toneHalfS + silence1s
    let measured = ReverbTextPipeline.speechLength(audio: clip)
    #expect(measured >= 1.7 && measured <= 1.9)
}

@Test func reverbModelManagerImportsCustomVoiceJSONAndRejectsInvalidData() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReverbImportTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let badFile = tempDir.appendingPathComponent("bad.json")
    try Data("{}".utf8).write(to: badFile)
    #expect(throws: Error.self) {
        _ = try ReverbTTSModelManager.importCustomVoice(from: badFile, to: tempDir)
    }
    #expect(!ReverbTTSModelManager.hasCustomVoice(at: tempDir))

    let codes = (0..<16).map(Int64.init)
    let voice = ReverbVoice(codes: codes, transcript: "Test voice.", language: "en", speechFrames: 2)
    let goodFile = tempDir.appendingPathComponent("custom_voice.json")
    try voice.toJSONData().write(to: goodFile)

    let imported = try ReverbTTSModelManager.importCustomVoice(from: goodFile, to: tempDir)
    #expect(imported == voice)
    #expect(ReverbTTSModelManager.hasCustomVoice(at: tempDir))
    let savedData = try Data(contentsOf: ReverbTTSModelManager.customVoiceURL(in: tempDir))
    #expect(try ReverbVoice.parse(from: savedData) == voice)

    let encoderURL = tempDir.appendingPathComponent("codec_encoder.pte")
    try Data([0]).write(to: encoderURL)
    #expect(ReverbTTSModelManager.installedEncoderVariant(at: tempDir) == .int8)
    try "int4".write(to: tempDir.appendingPathComponent(".encoder_variant"), atomically: true, encoding: .utf8)
    #expect(ReverbTTSModelManager.installedEncoderVariant(at: tempDir) == .int4)
    try ReverbTTSModelManager.deleteEncoder(at: tempDir)
    #expect(ReverbTTSModelManager.installedEncoderVariant(at: tempDir) == nil)
}

@Test
func reverbMLXCacheControlLinksAndClears() {
    // Safe before backend_mlx registers the metallib path.
    ReverbTTSRuntimeCache.configureMLXCacheLimit(16 * 1024 * 1024)
    ReverbTTSRuntimeCache.clearMLXCache()
    #expect(ReverbTTSRuntimeCache.mlxCacheMemoryBytes() == 0)

    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // KanagawaCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // KanagawaKit
        .deletingLastPathComponent() // Packages
    let metallibCandidates = [
        Bundle.main.bundleURL.appendingPathComponent("executorch_backend_mlx_resources.bundle/mlx-macos.metallib"),
        repoRoot.appendingPathComponent("ExecuTorchMinimal/Sources/backend_mlx_resources/mlx-macos.metallib")
    ]
    if let metallibURL = metallibCandidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
        ReverbTTSRuntimeCache.setMLXMetallibPathForTesting(metallibURL.path)
        ReverbTTSRuntimeCache.configureMLXCacheLimit(16 * 1024 * 1024)
        ReverbTTSRuntimeCache.clearMLXCache()
        #expect(ReverbTTSRuntimeCache.mlxCacheMemoryBytes() == 0)
        ReverbTTSRuntimeCache.configureMLXCacheLimit()
    }
}
