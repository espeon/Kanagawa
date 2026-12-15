import Foundation

public enum PCMToWAVEncoder {
    /// Encodes normalized mono Float32 PCM samples into a 16-bit PCM RIFF/WAVE container.
    public static func encode(samples: [Float], sampleRate: Int, channels: Int = 1) -> Data {
        let bitsPerSample = 16
        let bytesPerSample = bitsPerSample / 8
        let byteRate = sampleRate * channels * bytesPerSample
        let blockAlign = channels * bytesPerSample
        let dataByteCount = samples.count * bytesPerSample
        let chunkSize = 36 + dataByteCount

        var data = Data(capacity: 44 + dataByteCount)

        func appendASCII(_ string: String) {
            data.append(contentsOf: string.utf8)
        }

        func appendUInt32LE(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        func appendUInt16LE(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendUInt32LE(UInt32(chunkSize))
        appendASCII("WAVE")

        appendASCII("fmt ")
        appendUInt32LE(16) // PCM subchunk size
        appendUInt16LE(1)  // PCM format
        appendUInt16LE(UInt16(channels))
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(byteRate))
        appendUInt16LE(UInt16(blockAlign))
        appendUInt16LE(UInt16(bitsPerSample))

        appendASCII("data")
        appendUInt32LE(UInt32(dataByteCount))

        for sample in samples {
            let clamped = min(max(sample, -1.0), 1.0)
            var intSample = Int16((clamped * Float(Int16.max)).rounded()).littleEndian
            withUnsafeBytes(of: &intSample) { data.append(contentsOf: $0) }
        }

        return data
    }
}

public struct PocketTTSVoiceOption: Identifiable, Hashable, Sendable {
    public let index: Int
    public let name: String
    public var id: Int { index }

    public static let allVoices: [PocketTTSVoiceOption] = [
        PocketTTSVoiceOption(index: 0, name: "Alba"),
        PocketTTSVoiceOption(index: 1, name: "Marius"),
        PocketTTSVoiceOption(index: 2, name: "Javert"),
        PocketTTSVoiceOption(index: 3, name: "Jean"),
        PocketTTSVoiceOption(index: 4, name: "Fantine"),
        PocketTTSVoiceOption(index: 5, name: "Cosette"),
        PocketTTSVoiceOption(index: 6, name: "Eponine"),
        PocketTTSVoiceOption(index: 7, name: "Azelma")
    ]
}

public enum PocketTTSModelError: Error, LocalizedError, Sendable {
    case modelNotDownloaded
    case missingHuggingFaceToken
    case voiceCloningWeightsRequired
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded:
            "Pocket TTS model weights are not downloaded yet. Download them in DJ settings."
        case .missingHuggingFaceToken:
            "Enter a Hugging Face token to download the gated kyutai/pocket-tts voice-cloning weights."
        case .voiceCloningWeightsRequired:
            "Reference-audio cloning requires the Voice Cloning model variant. Download it in DJ settings."
        case let .downloadFailed(reason):
            "Pocket TTS download failed: \(reason)"
        }
    }
}

public enum PocketTTSModelManager {
    public static let standardRepoBaseURL = "https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/resolve/main"
    public static let voiceCloningRepoBaseURL = "https://huggingface.co/kyutai/pocket-tts/resolve/main"
    private static let variantMarkerFilename = ".variant"

    private struct DownloadSpec: Sendable {
        let baseURL: String
        let remotePath: String
        let relativeDestination: String
        let requiresAuth: Bool
    }

    private static func downloadSpecs(for variant: PocketTTSModelVariant) -> [DownloadSpec] {
        let modelBase = variant == .voiceCloning ? voiceCloningRepoBaseURL : standardRepoBaseURL
        let needsAuth = variant == .voiceCloning

        let coreFiles = [
            DownloadSpec(
                baseURL: modelBase,
                remotePath: "tts_b6369a24.safetensors",
                relativeDestination: "model.safetensors",
                requiresAuth: needsAuth
            ),
            DownloadSpec(
                baseURL: modelBase,
                remotePath: "tokenizer.model",
                relativeDestination: "tokenizer.model",
                requiresAuth: needsAuth
            )
        ]

        let voiceFiles = PocketTTSVoiceOption.allVoices.map { voice in
            let lower = voice.name.lowercased()
            return DownloadSpec(
                baseURL: standardRepoBaseURL,
                remotePath: "embeddings/\(lower).safetensors",
                relativeDestination: "voices/\(lower).safetensors",
                requiresAuth: false
            )
        }

        return coreFiles + voiceFiles
    }

    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Kanagawa/DJ/PocketTTS", isDirectory: true)
    }

    public static func isInstalled(at directory: URL = defaultDirectoryURL) -> Bool {
        let fm = FileManager.default
        let modelExists = fm.fileExists(atPath: directory.appendingPathComponent("model.safetensors").path)
        let tokenizerExists = fm.fileExists(atPath: directory.appendingPathComponent("tokenizer.model").path)
        let albaExists = fm.fileExists(atPath: directory.appendingPathComponent("voices/alba.safetensors").path)
        return modelExists && tokenizerExists && albaExists
    }

    public static func installedVariant(at directory: URL = defaultDirectoryURL) -> PocketTTSModelVariant? {
        guard isInstalled(at: directory) else { return nil }
        let markerURL = directory.appendingPathComponent(variantMarkerFilename)
        if let raw = try? String(contentsOf: markerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = PocketTTSModelVariant(rawValue: raw) {
            return parsed
        }
        return .standard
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

    public static func buildDownloadRequest(
        for url: URL,
        requiresAuth: Bool,
        huggingFaceToken: String
    ) -> URLRequest {
        var request = URLRequest(url: url)
        let trimmedToken = huggingFaceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresAuth, !trimmedToken.isEmpty {
            request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    public static func downloadModel(
        variant: PocketTTSModelVariant = .standard,
        huggingFaceToken: String = "",
        to directory: URL = defaultDirectoryURL,
        session: URLSession = .shared,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws {
        let trimmedToken = huggingFaceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if variant == .voiceCloning && trimmedToken.isEmpty {
            throw PocketTTSModelError.missingHuggingFaceToken
        }

        let fm = FileManager.default
        let voicesDir = directory.appendingPathComponent("voices", isDirectory: true)
        try fm.createDirectory(at: voicesDir, withIntermediateDirectories: true)

        let specs = downloadSpecs(for: variant)
        let totalCount = Double(specs.count)
        for (index, spec) in specs.enumerated() {
            try Task.checkCancellation()
            guard let url = URL(string: "\(spec.baseURL)/\(spec.remotePath)") else {
                throw PocketTTSModelError.downloadFailed("Invalid URL for \(spec.remotePath)")
            }

            let destination = directory.appendingPathComponent(spec.relativeDestination)
            onProgress(Double(index) / totalCount, spec.relativeDestination)

            let request = buildDownloadRequest(
                for: url,
                requiresAuth: spec.requiresAuth,
                huggingFaceToken: trimmedToken
            )
            let (tempURL, response) = try await session.download(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? fm.removeItem(at: tempURL)
                if http.statusCode == 401 || http.statusCode == 403 {
                    throw PocketTTSModelError.downloadFailed(
                        "HTTP \(http.statusCode) for \(spec.remotePath). Accept kyutai/pocket-tts terms on Hugging Face and check your token."
                    )
                }
                throw PocketTTSModelError.downloadFailed("HTTP \(http.statusCode) for \(spec.remotePath)")
            }

            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: tempURL, to: destination)
            onProgress(Double(index + 1) / totalCount, spec.relativeDestination)
        }

        let markerURL = directory.appendingPathComponent(variantMarkerFilename)
        try variant.rawValue.write(to: markerURL, atomically: true, encoding: .utf8)
    }

    public static func deleteModel(at directory: URL = defaultDirectoryURL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
    }
}

public actor PocketTTSRuntimeCache {
    public static let shared = PocketTTSRuntimeCache()

    private var loadedPath: String?
    private var engine: PocketTtsEngine?

    public func unload() {
        engine?.unload()
        engine = nil
        loadedPath = nil
    }

    public func synthesize(
        text: String,
        modelDirectory: URL,
        voiceIndex: Int,
        useReferenceAudio: Bool,
        referenceAudioPath: String?
    ) throws -> Data {
        guard PocketTTSModelManager.isInstalled(at: modelDirectory) else {
            throw PocketTTSModelError.modelNotDownloaded
        }

        if useReferenceAudio {
            guard PocketTTSModelManager.installedVariant(at: modelDirectory) == .voiceCloning else {
                throw PocketTTSModelError.voiceCloningWeightsRequired
            }
            guard let referenceAudioPath,
                  !referenceAudioPath.isEmpty,
                  FileManager.default.fileExists(atPath: referenceAudioPath) else {
                throw DJVoiceError.unreadableReferenceAudio
            }
        }

        let activeEngine = try ensureEngine(at: modelDirectory)
        let result: SynthesisResult

        if useReferenceAudio, let referenceAudioPath {
            result = try activeEngine.synthesizeWithReferenceWav(text: text, wavPath: referenceAudioPath)
        } else {
            let clampedIdx = min(max(voiceIndex, 0), PocketTTSVoiceOption.allVoices.count - 1)
            let voiceName = PocketTTSVoiceOption.allVoices[clampedIdx].name.lowercased()
            let voiceURL = modelDirectory.appendingPathComponent("voices/\(voiceName).safetensors")
            result = try activeEngine.synthesizeWithVoiceFile(text: text, voiceFilePath: voiceURL.path)
        }

        guard !result.audioData.isEmpty else {
            throw DJVoiceError.emptyAudioData
        }
        return result.audioData
    }

    private func ensureEngine(at modelDirectory: URL) throws -> PocketTtsEngine {
        let targetPath = modelDirectory.path
        if loadedPath == targetPath, let existing = engine, existing.isReady() {
            return existing
        }
        engine?.unload()
        let created = try PocketTtsEngine(modelPath: targetPath)
        engine = created
        loadedPath = targetPath
        return created
    }
}

public struct PocketTTSVoiceProvider: DJVoiceProvider {
    private let modelDirectory: URL
    private let voiceIndex: Int
    private let useReferenceAudio: Bool
    private let referenceAudioPath: String?

    public init(
        modelDirectory: URL = PocketTTSModelManager.defaultDirectoryURL,
        voiceIndex: Int = 0,
        useReferenceAudio: Bool = false,
        referenceAudioPath: String? = nil
    ) {
        self.modelDirectory = modelDirectory
        self.voiceIndex = voiceIndex
        self.useReferenceAudio = useReferenceAudio
        self.referenceAudioPath = referenceAudioPath
    }

    public func synthesize(text: String) async throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DJVoiceError.emptyText }
        return try await PocketTTSRuntimeCache.shared.synthesize(
            text: trimmed,
            modelDirectory: modelDirectory,
            voiceIndex: voiceIndex,
            useReferenceAudio: useReferenceAudio,
            referenceAudioPath: referenceAudioPath
        )
    }
}
