import Foundation
#if canImport(ExecuTorch)
import ExecuTorch
#endif
#if canImport(MLXMemoryControl)
import MLXMemoryControl
#endif

public enum ReverbModelVariant: String, CaseIterable, Codable, Identifiable, Sendable {
    case int4
    case int8

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .int4:
            "MLX INT4 (~256 MB total)"
        case .int8:
            "MLX INT8 (~376 MB total)"
        }
    }

    var remoteBackbonePath: String {
        switch self {
        case .int4:
            "model/executorch/mlx/int4/reverb_mlx_int4.pte"
        case .int8:
            "model/executorch/mlx/int8/reverb_mlx_int8.pte"
        }
    }
}

public enum ReverbEncoderVariant: String, CaseIterable, Codable, Identifiable, Sendable {
    case int8
    case int4

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .int8:
            "CoreML INT8 (~176 MB)"
        case .int4:
            "CoreML INT4 (~136 MB)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .int8: "INT8"
        case .int4: "INT4"
        }
    }

    var remoteEncoderPath: String {
        switch self {
        case .int8:
            "encoder/coreml/int8/codec_encoder_coreml_int8.pte"
        case .int4:
            "encoder/coreml/int4/codec_encoder_coreml_int4.pte"
        }
    }
}

public struct ReverbTTSVoiceOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let language: String

    public var fileName: String { "\(id).json" }

    public static let allVoices: [ReverbTTSVoiceOption] = [
        ReverbTTSVoiceOption(id: "en_female_narrator", displayName: "English — Female Narrator", language: "en"),
        ReverbTTSVoiceOption(id: "en_male_narrator_1", displayName: "English — Male Narrator 1", language: "en"),
        ReverbTTSVoiceOption(id: "en_male_narrator_2", displayName: "English — Male Narrator 2", language: "en"),
        ReverbTTSVoiceOption(id: "en_female_whisper", displayName: "English — Female Whisper", language: "en"),
        ReverbTTSVoiceOption(id: "en_male_angry", displayName: "English — Male Angry", language: "en"),
        ReverbTTSVoiceOption(id: "de_female_standard", displayName: "German — Female", language: "de"),
        ReverbTTSVoiceOption(id: "de_male_standard", displayName: "German — Male", language: "de"),
        ReverbTTSVoiceOption(id: "es_male_standard_1", displayName: "Spanish — Male 1", language: "es"),
        ReverbTTSVoiceOption(id: "es_male_standard_2", displayName: "Spanish — Male 2", language: "es"),
        ReverbTTSVoiceOption(id: "fr_female_standard", displayName: "French — Female", language: "fr"),
        ReverbTTSVoiceOption(id: "fr_male_standard", displayName: "French — Male", language: "fr"),
        ReverbTTSVoiceOption(id: "it_male_standard", displayName: "Italian — Male", language: "it"),
        ReverbTTSVoiceOption(id: "it_male_expressive", displayName: "Italian — Male Expressive", language: "it"),
        ReverbTTSVoiceOption(id: "pl_male_standard", displayName: "Polish — Male", language: "pl"),
        ReverbTTSVoiceOption(id: "pt_female_standard", displayName: "Portuguese — Female", language: "pt"),
        ReverbTTSVoiceOption(id: "pt_male_standard", displayName: "Portuguese — Male", language: "pt")
    ]

    public static let supportedLanguages: [(code: String, name: String)] = [
        ("en", "English"),
        ("de", "German"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("it", "Italian"),
        ("pl", "Polish"),
        ("pt", "Portuguese")
    ]

    public static func resolved(id: String) -> ReverbTTSVoiceOption {
        allVoices.first(where: { $0.id == id }) ?? allVoices[0]
    }
}

public struct ReverbVoice: Equatable, Sendable {
    public let codes: [Int64]
    public let transcript: String
    public let language: String
    public let speechFrames: Int?

    public var frameCount: Int {
        codes.count / ReverbTextPipeline.codebooks
    }

    public init(codes: [Int64], transcript: String, language: String, speechFrames: Int? = nil) {
        self.codes = codes
        self.transcript = transcript
        self.language = language
        self.speechFrames = speechFrames
    }

    public static func parse(from data: Data) throws -> ReverbVoice {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawCodes = json["codes"] as? [Int],
              !rawCodes.isEmpty,
              rawCodes.count % ReverbTextPipeline.codebooks == 0,
              rawCodes.allSatisfy({ $0 >= 0 && $0 < ReverbTextPipeline.codes }),
              let transcript = json["transcript"] as? String,
              !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let language = json["language"] as? String else {
            throw ReverbTTSError.invalidVoiceFile
        }
        let speechFrames = (json["speech_frames"] as? Int).flatMap { $0 > 0 ? $0 : nil }
        return ReverbVoice(
            codes: rawCodes.map(Int64.init),
            transcript: transcript,
            language: language,
            speechFrames: speechFrames
        )
    }

    public func toJSONData() throws -> Data {
        var object: [String: Any] = [
            "language": language,
            "transcript": transcript,
            "frames": frameCount,
            "codes": codes.map(Int.init)
        ]
        if let speechFrames, speechFrames > 0 {
            object["speech_frames"] = speechFrames
        }
        return try JSONSerialization.data(withJSONObject: object)
    }
}

public enum ReverbTTSError: Error, LocalizedError, Sendable {
    case modelNotDownloaded
    case encoderNotDownloaded
    case missingTranscript
    case invalidReferenceDuration(Double)
    case downloadFailed(String)
    case invalidVoiceFile
    case runtimeUnavailable
    case simulatorUnsupported
    case unexpectedOutput(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded:
            "Reverb-TTS model weights are not downloaded yet. Download them in DJ settings."
        case .encoderNotDownloaded:
            "Reverb-TTS voice cloning encoder is not downloaded yet (~168 MB). Download it in DJ settings."
        case .missingTranscript:
            "Enter the exact transcript of the reference audio clip before encoding."
        case let .invalidReferenceDuration(seconds):
            String(format: "Reference audio must be 1 to 20 seconds (got %.1fs).", seconds)
        case let .downloadFailed(reason):
            "Reverb-TTS download failed: \(reason)"
        case .invalidVoiceFile:
            "Reverb-TTS voice JSON file is invalid."
        case .runtimeUnavailable:
            "ExecuTorch runtime is unavailable in this build."
        case .simulatorUnsupported:
            "Reverb-TTS MLX GPU backend runs on physical iOS devices and Apple Silicon Macs, not the iOS Simulator."
        case let .unexpectedOutput(detail):
            "Reverb-TTS returned unexpected tensor output: \(detail)"
        }
    }
}

public enum ReverbTextPipeline {
    public static let sampleRate = 24_000
    public static let frameRate = 25
    public static let frameSamples = sampleRate / frameRate // 960
    public static let codebooks = 8
    public static let codes = 1024
    public static let maskCode: Int64 = 1024
    public static let defaultSteps = 6
    public static let defaultRemaskRatio: Double = 0.25
    public static let minFrames = 10

    private static let tShift: Double = 0.1
    private static let codebookPenalty: Double = 5.0
    private static let positionTemperature: Double = 5.0
    private static let blipWindows = 12
    private static let soundGapWindows = 20

    private static let pauseMilliseconds: [String: Double] = [
        ".": 375, "?": 500, "!": 250, ";": 400, "...": 1000, ",": 130, ":": 250, "-": 200
    ]

    public struct Mulberry32: Sendable {
        private var state: UInt32

        public init(seed: UInt32) {
            self.state = seed
        }

        public mutating func next() -> Double {
            state &+= 0x6D2B79F5
            var t = state
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            let value = t ^ (t >> 14)
            return Double(value) / 4_294_967_296.0
        }
    }

    public static func buildPrompt(language: String, transcript: String, text: String) -> String {
        "<|denoise|><|lang_start|>\(language)<|lang_end|><|instruct_start|>None<|instruct_end|>"
            + "<|text_start|>\(transcript) \(text)<|text_end|>"
    }

    public static func spokenWeight(_ text: String) -> Double {
        var weight = 0.0
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator:
                weight += 0.2
            case .nonspacingMark, .spacingMark, .enclosingMark:
                break
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
                 .initialPunctuation, .finalPunctuation, .otherPunctuation,
                 .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
                weight += 0.5
            case .decimalNumber, .letterNumber, .otherNumber:
                weight += 3.5
            default:
                weight += 1.0
            }
        }
        return weight
    }

    public static func estimateTargetFrames(
        text: String,
        referenceText: String,
        referenceFrames: Int
    ) -> Int {
        var frames = (spokenWeight(text) / max(spokenWeight(referenceText), 1.0)) * Double(referenceFrames)
        if frames < 50 {
            frames = 50 * pow(max(frames, 0) / 50.0, 1.0 / 3.0)
        }
        return max(1, Int(floor(frames)))
    }

    public static func roundHalfEven(_ value: Double) -> Int {
        let rounded = value.rounded()
        return (rounded - value == 0.5 && Int(rounded) % 2 != 0) ? Int(rounded) - 1 : Int(rounded)
    }

    public static func commitSchedule(steps: Int) -> [Double] {
        guard steps > 0 else { return [0, 1] }
        return (0...steps).map { i in
            let t = Double(i) / Double(steps)
            return (tShift * t) / (1.0 - (1.0 - tShift) * t)
        }
    }

    public static func samplePass(
        tokens: inout [Int64],
        frames: Int,
        confidence: [Float],
        prediction: [Int64],
        held: [Float],
        step: Int,
        schedule: [Double],
        remaskRatio: Double,
        rng: inout Mulberry32
    ) {
        let slots = 2 * frames
        let isLast = step == schedule.count - 2
        var scores = [Double](repeating: 0, count: slots)
        var masked: [Int] = []
        var kept: [Int] = []

        for i in 0..<slots {
            let gumbel = -log(-log(rng.next() + 1e-10) + 1e-10)
            if tokens[i] != maskCode {
                kept.append(i)
                continue
            }
            let penalty = codebookPenalty * Double(i / frames)
            scores[i] = (Double(confidence[i]) - penalty) / positionTemperature + gumbel
            masked.append(i)
        }

        let share = Int(ceil(Double(slots) * (schedule[step + 1] - schedule[step])))
        let count = isLast ? masked.count : min(masked.count, share)
        masked.sort { scores[$0] > scores[$1] }
        for idx in masked.prefix(count) {
            tokens[idx] = prediction[idx]
        }

        if isLast || remaskRatio <= 0 { return }
        kept.sort { held[$0] < held[$1] }
        let remaskCount = max(0, min(kept.count, roundHalfEven(remaskRatio * Double(count))))
        for idx in kept.prefix(remaskCount) {
            tokens[idx] = maskCode
        }
    }

    public static func trimSilence(
        audio: [Float],
        sampleRate: Int = sampleRate,
        thresholdDb: Double = -50.0,
        keepSeconds: Double = 0.1
    ) -> [Float] {
        let window = max(1, sampleRate / 100)
        let windows = audio.count / window
        var sounds: [(first: Int, last: Int, loud: Int)] = []

        for w in 0..<windows {
            let start = w * window
            var energy = 0.0
            for i in start..<(start + window) {
                let s = Double(audio[i])
                energy += s * s
            }
            let rms = sqrt(energy / Double(window))
            if 20.0 * log10(rms + 1e-10) < thresholdDb { continue }
            if let last = sounds.last, w - last.last <= soundGapWindows {
                sounds[sounds.count - 1] = (first: last.first, last: w, loud: last.loud + 1)
            } else {
                sounds.append((first: w, last: w, loud: 1))
            }
        }
        guard !sounds.isEmpty else { return audio }

        if sounds.count > 1 && sounds[0].loud <= blipWindows { sounds.removeFirst() }
        if sounds.count > 1 && sounds[sounds.count - 1].loud <= blipWindows { sounds.removeLast() }
        let margin = roundHalfEven(keepSeconds * 100.0)
        let startIdx = max(sounds[0].first - margin, 0) * window
        let endIdx = min(sounds[sounds.count - 1].last + 1 + margin, windows) * window
        guard startIdx < endIdx, endIdx <= audio.count else { return audio }
        return Array(audio[startIdx..<endIdx])
    }

    /// Speaking time in seconds after leveling to RMS 0.1 and capping internal pauses.
    public static func speechLength(
        audio: [Float],
        sampleRate: Int = sampleRate,
        maxPause: Double = 0.5,
        lead: Double = 0.1,
        trail: Double = 0.2
    ) -> Double {
        let window = sampleRate / 100
        guard window > 0 else { return Double(audio.count) / Double(max(sampleRate, 1)) }
        let windows = audio.count / window
        guard windows > 0 else { return Double(audio.count) / Double(sampleRate) }

        var energies = [Double](repeating: 0, count: windows)
        var total = 0.0
        for w in 0..<windows {
            let start = w * window
            var energy = 0.0
            for i in start..<(start + window) {
                let s = Double(audio[i])
                energy += s * s
            }
            energies[w] = energy
            total += energy
        }

        let gain = 0.1 / max(sqrt(total / Double(windows * window)), 1e-8)
        let cap = roundHalfEven(maxPause * 100.0)
        var first = -1
        var last = -1
        var kept = 0
        for w in 0..<windows {
            let rms = gain * sqrt(energies[w] / Double(window))
            if 20.0 * log10(rms + 1e-10) < -50.0 { continue }
            kept += first < 0 ? 1 : 1 + min(w - last - 1, cap)
            if first < 0 { first = w }
            last = w
        }
        guard first >= 0 else { return Double(audio.count) / Double(sampleRate) }
        let edges = min(first, roundHalfEven(lead * 100.0)) + min(windows - 1 - last, roundHalfEven(trail * 100.0))
        return Double(kept + edges) / 100.0
    }

    public static func pauseAfter(_ chunk: String) -> Double {
        let trimmed = chunk.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'”’»)]}")))
        let mark: String = if trimmed.hasSuffix("...") {
            "..."
        } else if let last = trimmed.last {
            String(last)
        } else {
            ""
        }
        return (pauseMilliseconds[mark] ?? 0) / 1000.0
    }

    public static func partitionText(
        _ text: String,
        maxDuration: Double = 20.0,
        duration: (String) -> Double,
        fits: ((String) -> Bool)? = nil
    ) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }

        let eosMarks = CharacterSet(charactersIn: ".?!;…|।॥¿¡。．！？；")
        let pauseMarks = CharacterSet(charactersIn: ",:—«»、，：〜～")
        let closers = CharacterSet(charactersIn: "\"'”’»)]}")

        func splitAfter(_ input: [String], marks: CharacterSet) -> [[String]] {
            var runs: [[String]] = [[]]
            for word in input {
                runs[runs.count - 1].append(word)
                let stripped = word.trimmingCharacters(in: closers)
                if let last = stripped.unicodeScalars.last, marks.contains(last) {
                    runs.append([])
                }
            }
            return runs.filter { !$0.isEmpty }
        }

        func unitFits(_ candidate: [String]) -> Bool {
            let joined = candidate.joined(separator: " ")
            return duration(joined) <= maxDuration && (fits?(joined) ?? true)
        }

        var queue = splitAfter(words, marks: eosMarks).map { (words: $0, level: 0) }
        var chunks: [String] = []
        var current: [String] = []

        while !queue.isEmpty {
            let unit = queue.removeFirst()
            if unitFits(current + unit.words) {
                current.append(contentsOf: unit.words)
            } else if !current.isEmpty {
                chunks.append(current.joined(separator: " "))
                current.removeAll()
                queue.insert(unit, at: 0)
            } else if unit.words.count == 1 {
                chunks.append(unit.words[0])
            } else {
                var nextLevel = unit.level + 1
                var pieces: [[String]] = nextLevel == 1 ? splitAfter(unit.words, marks: pauseMarks) : []
                if pieces.count < 2 {
                    nextLevel = 2
                    pieces = unit.words.map { [$0] }
                }
                queue.insert(contentsOf: pieces.map { (words: $0, level: nextLevel) }, at: 0)
            }
        }
        if !current.isEmpty {
            chunks.append(current.joined(separator: " "))
        }
        return chunks
    }
}

public enum ReverbTTSModelManager {
    public static let modelRepoBaseURL = "https://huggingface.co/software-mansion/Reverb-TTS/resolve/main"
    public static let codecRepoBaseURL = "https://huggingface.co/software-mansion/higgs-audio-v2-tokenizer-Reverb/resolve/main"

    private static let backboneFilename = "backbone.pte"
    private static let codecDecoderFilename = "codec_decoder.pte"
    private static let codecEncoderFilename = "codec_encoder.pte"
    private static let customVoiceFilename = "custom_voice.json"
    private static let tokenizerFilename = "tokenizer.json"
    private static let variantMarkerFilename = ".variant"
    private static let encoderVariantMarkerFilename = ".encoder_variant"
    private static let remoteCodecDecoderPath = "decoder/coreml/int8/codec_decoder_coreml_int8.pte"

    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Kanagawa/DJ/ReverbTTS", isDirectory: true)
    }

    public static func isInstalled(at directory: URL = defaultDirectoryURL) -> Bool {
        let fm = FileManager.default
        let hasBackbone = fm.fileExists(atPath: directory.appendingPathComponent(backboneFilename).path)
        let hasDecoder = fm.fileExists(atPath: directory.appendingPathComponent(codecDecoderFilename).path)
        let hasTokenizer = fm.fileExists(atPath: directory.appendingPathComponent(tokenizerFilename).path)
        let hasVoice = fm.fileExists(
            atPath: directory.appendingPathComponent("voices/\(ReverbTTSVoiceOption.allVoices[0].fileName)").path
        )
        return hasBackbone && hasDecoder && hasTokenizer && hasVoice
    }

    public static func isEncoderInstalled(at directory: URL = defaultDirectoryURL) -> Bool {
        FileManager.default.fileExists(atPath: codecEncoderURL(in: directory).path)
    }

    public static func installedEncoderVariant(at directory: URL = defaultDirectoryURL) -> ReverbEncoderVariant? {
        guard isEncoderInstalled(at: directory) else { return nil }
        let marker = directory.appendingPathComponent(encoderVariantMarkerFilename)
        if let raw = try? String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = ReverbEncoderVariant(rawValue: raw) {
            return parsed
        }
        return .int8
    }

    public static func hasCustomVoice(at directory: URL = defaultDirectoryURL) -> Bool {
        FileManager.default.fileExists(atPath: customVoiceURL(in: directory).path)
    }

    public static func installedVariant(at directory: URL = defaultDirectoryURL) -> ReverbModelVariant? {
        guard isInstalled(at: directory) else { return nil }
        let marker = directory.appendingPathComponent(variantMarkerFilename)
        if let raw = try? String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = ReverbModelVariant(rawValue: raw) {
            return parsed
        }
        return .int4
    }

    public static func installedByteCount(at directory: URL = defaultDirectoryURL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public static func downloadModel(
        variant: ReverbModelVariant = .int4,
        to directory: URL = defaultDirectoryURL,
        session: URLSession = .shared,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws {
        let fm = FileManager.default
        let voicesDir = directory.appendingPathComponent("voices", isDirectory: true)
        try fm.createDirectory(at: voicesDir, withIntermediateDirectories: true)

        var specs: [(url: String, dest: String, label: String)] = [
            ("\(modelRepoBaseURL)/\(variant.remoteBackbonePath)", backboneFilename, "Reverb backbone (\(variant.rawValue))"),
            ("\(codecRepoBaseURL)/\(remoteCodecDecoderPath)", codecDecoderFilename, "Codec decoder (CoreML int8)"),
            ("\(modelRepoBaseURL)/model/tokenizer.json", tokenizerFilename, "tokenizer.json")
        ]
        for voice in ReverbTTSVoiceOption.allVoices {
            specs.append(("\(modelRepoBaseURL)/voices/\(voice.fileName)", "voices/\(voice.fileName)", "voices/\(voice.fileName)"))
        }

        let total = Double(specs.count)
        for (index, spec) in specs.enumerated() {
            try Task.checkCancellation()
            guard let url = URL(string: spec.url) else {
                throw ReverbTTSError.downloadFailed("Invalid URL for \(spec.label)")
            }
            let destination = directory.appendingPathComponent(spec.dest)
            onProgress(Double(index) / total, spec.label)

            let (tempURL, response) = try await session.download(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? fm.removeItem(at: tempURL)
                throw ReverbTTSError.downloadFailed("HTTP \(http.statusCode) downloading \(spec.label)")
            }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: tempURL, to: destination)
            onProgress(Double(index + 1) / total, spec.label)
        }

        let marker = directory.appendingPathComponent(variantMarkerFilename)
        try variant.rawValue.write(to: marker, atomically: true, encoding: .utf8)
    }

    public static func deleteModel(at directory: URL = defaultDirectoryURL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
    }

    public static func downloadEncoder(
        variant: ReverbEncoderVariant = .int8,
        to directory: URL = defaultDirectoryURL,
        session: URLSession = .shared,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let url = URL(string: "\(codecRepoBaseURL)/\(variant.remoteEncoderPath)") else {
            throw ReverbTTSError.downloadFailed("Invalid encoder URL")
        }
        onProgress(0.05, "Codec encoder (\(variant.displayName))")
        let (tempURL, response) = try await session.download(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            try? fm.removeItem(at: tempURL)
            throw ReverbTTSError.downloadFailed("HTTP \(http.statusCode) downloading codec encoder")
        }
        let destination = codecEncoderURL(in: directory)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
        let marker = directory.appendingPathComponent(encoderVariantMarkerFilename)
        try variant.rawValue.write(to: marker, atomically: true, encoding: .utf8)
        onProgress(1.0, "Codec encoder ready (\(variant.shortLabel))")
    }

    public static func deleteEncoder(at directory: URL = defaultDirectoryURL) throws {
        let fm = FileManager.default
        let url = codecEncoderURL(in: directory)
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        let marker = directory.appendingPathComponent(encoderVariantMarkerFilename)
        if fm.fileExists(atPath: marker.path) {
            try fm.removeItem(at: marker)
        }
    }

    public static func importCustomVoice(
        from sourceURL: URL,
        to directory: URL = defaultDirectoryURL
    ) throws -> ReverbVoice {
        let data = try Data(contentsOf: sourceURL)
        let voice = try ReverbVoice.parse(from: data)
        let destination = customVoiceURL(in: directory)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try voice.toJSONData().write(to: destination, options: .atomic)
        return voice
    }

    public static func deleteCustomVoice(at directory: URL = defaultDirectoryURL) throws {
        let url = customVoiceURL(in: directory)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func backboneURL(in directory: URL) -> URL {
        directory.appendingPathComponent(backboneFilename)
    }

    static func codecDecoderURL(in directory: URL) -> URL {
        directory.appendingPathComponent(codecDecoderFilename)
    }

    static func codecEncoderURL(in directory: URL) -> URL {
        directory.appendingPathComponent(codecEncoderFilename)
    }

    public static func customVoiceURL(in directory: URL = defaultDirectoryURL) -> URL {
        directory.appendingPathComponent("voices/\(customVoiceFilename)")
    }

    static func tokenizerURL(in directory: URL) -> URL {
        directory.appendingPathComponent(tokenizerFilename)
    }

    static func voiceURL(id: String, in directory: URL) -> URL {
        let option = ReverbTTSVoiceOption.resolved(id: id)
        return directory.appendingPathComponent("voices/\(option.fileName)")
    }
}

public actor ReverbTTSRuntimeCache {
    public static let shared = ReverbTTSRuntimeCache()
    public static let mlxCacheLimitBytes = 64 * 1024 * 1024

    public static func configureMLXCacheLimit(_ bytes: Int = mlxCacheLimitBytes) {
        #if canImport(MLXMemoryControl)
        _ = et_mlx_set_cache_limit(max(0, bytes))
        #endif
    }

    public static func clearMLXCache() {
        #if canImport(MLXMemoryControl)
        et_mlx_clear_cache()
        #endif
    }

    public static func mlxCacheMemoryBytes() -> Int {
        #if canImport(MLXMemoryControl)
        return Int(et_mlx_get_cache_memory())
        #else
        return 0
        #endif
    }

    public static func setMLXMetallibPathForTesting(_ path: String) {
        #if canImport(MLXMemoryControl)
        path.withCString { et_mlx_set_metallib_path($0) }
        #endif
    }

    private var loadedDirectoryPath: String?
    #if canImport(ExecuTorch) && !targetEnvironment(simulator)
    private var backbone: Module?
    private var decoder: Module?
    private var encoder: Module?
    private var encoderDirectoryPath: String?
    #endif
    private var tokenizer: ReverbTokenizer?
    private var voiceCache: [String: ReverbVoice] = [:]

    public func unload() {
        #if canImport(ExecuTorch) && !targetEnvironment(simulator)
        let hadBackbone = backbone != nil
        backbone = nil
        decoder = nil
        encoder = nil
        encoderDirectoryPath = nil
        #else
        let hadBackbone = false
        #endif
        tokenizer = nil
        voiceCache.removeAll()
        loadedDirectoryPath = nil
        if hadBackbone {
            Self.clearMLXCache()
        }
    }

    public func unloadEncoder() {
        #if canImport(ExecuTorch) && !targetEnvironment(simulator)
        encoder = nil
        encoderDirectoryPath = nil
        #endif
    }

    public func invalidateCustomVoice(in modelDirectory: URL = ReverbTTSModelManager.defaultDirectoryURL) {
        voiceCache.removeValue(forKey: "\(modelDirectory.path):custom_voice")
    }

    public func cacheCustomVoice(_ voice: ReverbVoice, in modelDirectory: URL = ReverbTTSModelManager.defaultDirectoryURL) {
        voiceCache["\(modelDirectory.path):custom_voice"] = voice
    }

    public func encodeAndSaveCustomVoice(
        samples: [Float],
        transcript: String,
        language: String,
        modelDirectory: URL = ReverbTTSModelManager.defaultDirectoryURL
    ) throws -> ReverbVoice {
        let cleanTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTranscript.isEmpty else {
            throw ReverbTTSError.missingTranscript
        }
        guard ReverbTTSModelManager.isEncoderInstalled(at: modelDirectory) else {
            throw ReverbTTSError.encoderNotDownloaded
        }
        #if targetEnvironment(simulator)
        throw ReverbTTSError.simulatorUnsupported
        #elseif !canImport(ExecuTorch)
        throw ReverbTTSError.runtimeUnavailable
        #else
        let frameCount = samples.count / ReverbTextPipeline.frameSamples
        let durationSeconds = Double(samples.count) / Double(ReverbTextPipeline.sampleRate)
        guard frameCount >= 25, frameCount <= 500 else {
            throw ReverbTTSError.invalidReferenceDuration(durationSeconds)
        }

        let clip = Array(samples.prefix(frameCount * ReverbTextPipeline.frameSamples))
        let activeEncoder = try ensureEncoderLoaded(at: modelDirectory)
        let audioTensor = Tensor<Float>(clip, shape: [frameCount, ReverbTextPipeline.frameSamples])
        let outputs = try activeEncoder.forward(Value(audioTensor))
        guard let codesTensor: Tensor<Int64> = outputs.first?.tensor() else {
            throw ReverbTTSError.unexpectedOutput("codec encoder returned no int64 tensor")
        }
        let codes = codesTensor.scalars()
        let expected = ReverbTextPipeline.codebooks * frameCount
        guard codes.count == expected else {
            throw ReverbTTSError.unexpectedOutput("codec encoder returned \(codes.count) codes, expected \(expected)")
        }

        let speechFrames = max(
            1,
            ReverbTextPipeline.roundHalfEven(
                ReverbTextPipeline.speechLength(audio: clip) * Double(ReverbTextPipeline.frameRate)
            )
        )
        let voice = ReverbVoice(
            codes: codes,
            transcript: cleanTranscript,
            language: language,
            speechFrames: speechFrames
        )

        let destination = ReverbTTSModelManager.customVoiceURL(in: modelDirectory)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try voice.toJSONData().write(to: destination, options: .atomic)
        voiceCache["\(modelDirectory.path):custom_voice"] = voice
        return voice
        #endif
    }

    public func synthesize(
        text: String,
        modelDirectory: URL,
        voiceID: String,
        useCustomVoice: Bool = false,
        speed: Double = 1.0,
        steps: Int = ReverbTextPipeline.defaultSteps,
        remaskRatio: Double = ReverbTextPipeline.defaultRemaskRatio,
        seed: UInt32? = nil
    ) throws -> Data {
        guard ReverbTTSModelManager.isInstalled(at: modelDirectory) else {
            throw ReverbTTSError.modelNotDownloaded
        }
        #if targetEnvironment(simulator)
        throw ReverbTTSError.simulatorUnsupported
        #elseif !canImport(ExecuTorch)
        throw ReverbTTSError.runtimeUnavailable
        #else
        let (activeBackbone, activeDecoder, activeTokenizer) = try ensureLoaded(at: modelDirectory)
        defer { Self.clearMLXCache() }
        let voice = try loadVoice(id: voiceID, useCustomVoice: useCustomVoice, in: modelDirectory)
        let clampedSpeed = min(max(speed, 0.5), 2.0)
        let paceFrames = voice.speechFrames ?? voice.frameCount
        let maxChunkDuration = 20.0

        func targetFrames(for chunk: String) -> Int {
            let raw = Double(
                ReverbTextPipeline.estimateTargetFrames(
                    text: chunk,
                    referenceText: voice.transcript,
                    referenceFrames: paceFrames
                )
            ) / clampedSpeed
            return max(ReverbTextPipeline.minFrames, ReverbTextPipeline.roundHalfEven(raw))
        }

        let chunks = ReverbTextPipeline.partitionText(
            text,
            maxDuration: maxChunkDuration,
            duration: { Double(targetFrames(for: $0)) / Double(ReverbTextPipeline.frameRate) }
        )
        guard !chunks.isEmpty else {
            throw DJVoiceError.emptyText
        }

        let baseSeed = seed ?? UInt32.random(in: 0...UInt32.max)
        let schedule = ReverbTextPipeline.commitSchedule(steps: steps)
        let refFrames = voice.frameCount
        let refTensor = Tensor<Int64>(voice.codes, shape: [ReverbTextPipeline.codebooks, refFrames])
        let refFramesTensor = Tensor<Int64>([Int64(refFrames)], shape: [1])

        var combinedSamples: [Float] = []
        for (chunkIndex, chunk) in chunks.enumerated() {
            let prompt = ReverbTextPipeline.buildPrompt(
                language: voice.language,
                transcript: voice.transcript,
                text: chunk
            )
            let ids = activeTokenizer.encode(prompt)
            let idsTensor = Tensor<Int64>(ids, shape: [ids.count])

            let prefillOutputs = try activeBackbone.execute("prefill", Value(idsTensor), Value(refTensor))
            guard let cacheValue = prefillOutputs.first else {
                throw ReverbTTSError.unexpectedOutput("prefill returned no K/V cache")
            }

            let frames = targetFrames(for: chunk)
            let slots = 2 * frames
            var tokens = [Int64](repeating: ReverbTextPipeline.maskCode, count: ReverbTextPipeline.codebooks * frames)
            var rng = ReverbTextPipeline.Mulberry32(seed: baseSeed &+ UInt32(chunkIndex))

            for step in 0..<steps {
                let tokenTensor = Tensor<Int64>(tokens, shape: [ReverbTextPipeline.codebooks, frames])
                let stepOutputs = try activeBackbone.execute("step", Value(tokenTensor), cacheValue)
                guard stepOutputs.count >= 3,
                      let confTensor: Tensor<Float> = stepOutputs[0].tensor(),
                      let predTensor: Tensor<Int64> = stepOutputs[1].tensor(),
                      let heldTensor: Tensor<Float> = stepOutputs[2].tensor() else {
                    throw ReverbTTSError.unexpectedOutput("step expected [float, int64, float]")
                }
                ReverbTextPipeline.samplePass(
                    tokens: &tokens,
                    frames: frames,
                    confidence: confTensor.scalars(),
                    prediction: predTensor.scalars(),
                    held: heldTensor.scalars(),
                    step: step,
                    schedule: schedule,
                    remaskRatio: remaskRatio,
                    rng: &rng
                )
            }

            let polishInput = Tensor<Int64>(tokens, shape: [ReverbTextPipeline.codebooks, frames])
            let polishOutputs = try activeBackbone.execute("polish", Value(polishInput), Value(refFramesTensor), cacheValue)
            guard let fineTensor: Tensor<Int64> = polishOutputs.first?.tensor() else {
                throw ReverbTTSError.unexpectedOutput("polish returned no int64 tensor")
            }
            let fine = fineTensor.scalars()
            let expectedFine = (ReverbTextPipeline.codebooks - 2) * frames
            guard fine.count >= expectedFine else {
                throw ReverbTTSError.unexpectedOutput("polish returned \(fine.count) elements, expected \(expectedFine)")
            }
            tokens.replaceSubrange(slots..<(slots + expectedFine), with: fine.prefix(expectedFine))

            let decodeInput = Tensor<Int64>(tokens, shape: [ReverbTextPipeline.codebooks, frames])
            let decodeOutputs = try activeDecoder.forward(Value(decodeInput))
            guard let audioTensor: Tensor<Float> = decodeOutputs.first?.tensor() else {
                throw ReverbTTSError.unexpectedOutput("codec decoder returned no float tensor")
            }

            var audio = audioTensor.scalars()
            let endCutSamples = Int(0.2 * Double(ReverbTextPipeline.sampleRate))
            let endIdx = max(0, audio.count - endCutSamples)
            audio = ReverbTextPipeline.trimSilence(audio: Array(audio.prefix(endIdx)))
            combinedSamples.append(contentsOf: audio)

            let pauseSamples = Int((ReverbTextPipeline.pauseAfter(chunk) * Double(ReverbTextPipeline.sampleRate)).rounded())
            if pauseSamples > 0 {
                combinedSamples.append(contentsOf: repeatElement(0, count: pauseSamples))
            }
            Self.clearMLXCache()
        }

        guard !combinedSamples.isEmpty else {
            throw DJVoiceError.emptyAudioData
        }
        return PCMToWAVEncoder.encode(samples: combinedSamples, sampleRate: ReverbTextPipeline.sampleRate, channels: 1)
        #endif
    }

    #if canImport(ExecuTorch) && !targetEnvironment(simulator)
    private func ensureEncoderLoaded(at directory: URL) throws -> Module {
        let targetPath = directory.path
        if encoderDirectoryPath == targetPath, let encoder {
            return encoder
        }
        let newEncoder = Module(filePath: ReverbTTSModelManager.codecEncoderURL(in: directory).path, loadMode: .mmap)
        try newEncoder.load("forward")
        self.encoder = newEncoder
        self.encoderDirectoryPath = targetPath
        return newEncoder
    }

    private func ensureLoaded(at directory: URL) throws -> (Module, Module, ReverbTokenizer) {
        let targetPath = directory.path
        if loadedDirectoryPath == targetPath,
           let backbone,
           let decoder,
           let tokenizer {
            return (backbone, decoder, tokenizer)
        }
        unload()
        let newBackbone = Module(filePath: ReverbTTSModelManager.backboneURL(in: directory).path, loadMode: .mmap)
        try newBackbone.load("prefill")
        Self.configureMLXCacheLimit()
        try newBackbone.load("step")
        try newBackbone.load("polish")

        let newDecoder = Module(filePath: ReverbTTSModelManager.codecDecoderURL(in: directory).path, loadMode: .mmap)
        try newDecoder.load("forward")

        let newTokenizer = try ReverbTokenizer(fileURL: ReverbTTSModelManager.tokenizerURL(in: directory))

        self.backbone = newBackbone
        self.decoder = newDecoder
        self.tokenizer = newTokenizer
        self.loadedDirectoryPath = targetPath
        return (newBackbone, newDecoder, newTokenizer)
    }
    #endif

    private func loadVoice(id: String, useCustomVoice: Bool, in directory: URL) throws -> ReverbVoice {
        if useCustomVoice {
            let cacheKey = "\(directory.path):custom_voice"
            if let cached = voiceCache[cacheKey] {
                return cached
            }
            let url = ReverbTTSModelManager.customVoiceURL(in: directory)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ReverbTTSError.invalidVoiceFile
            }
            let parsed = try ReverbVoice.parse(from: Data(contentsOf: url))
            voiceCache[cacheKey] = parsed
            return parsed
        }
        let option = ReverbTTSVoiceOption.resolved(id: id)
        let cacheKey = "\(directory.path):\(option.id)"
        if let cached = voiceCache[cacheKey] {
            return cached
        }
        let data = try Data(contentsOf: ReverbTTSModelManager.voiceURL(id: option.id, in: directory))
        let parsed = try ReverbVoice.parse(from: data)
        voiceCache[cacheKey] = parsed
        return parsed
    }
}

public struct ReverbTTSVoiceProvider: DJVoiceProvider {
    private let modelDirectory: URL
    private let voiceID: String
    private let useCustomVoice: Bool
    private let speed: Double

    public init(
        modelDirectory: URL = ReverbTTSModelManager.defaultDirectoryURL,
        voiceID: String = ReverbTTSVoiceOption.allVoices[0].id,
        useCustomVoice: Bool = false,
        speed: Double = 1.0
    ) {
        self.modelDirectory = modelDirectory
        self.voiceID = voiceID
        self.useCustomVoice = useCustomVoice
        self.speed = speed
    }

    public func synthesize(text: String) async throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DJVoiceError.emptyText }
        return try await ReverbTTSRuntimeCache.shared.synthesize(
            text: trimmed,
            modelDirectory: modelDirectory,
            voiceID: voiceID,
            useCustomVoice: useCustomVoice,
            speed: speed
        )
    }
}
