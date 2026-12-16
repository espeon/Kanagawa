import Foundation
import KanagawaCore
import Observation
import Translation

@MainActor
@Observable
final class LyricsTranslationStore {
    private static let configDefaultsKey = "kanagawa.lyricsTranslationConfig"

    struct LanguageOption: Identifiable, Hashable {
        let code: String
        let label: String
        var id: String { code }
    }

    static let supportedLanguages: [LanguageOption] = [
        LanguageOption(code: "en", label: "English"),
        LanguageOption(code: "ja", label: "Japanese"),
        LanguageOption(code: "ko", label: "Korean"),
        LanguageOption(code: "zh-Hans", label: "Chinese (Simplified)"),
        LanguageOption(code: "zh-Hant", label: "Chinese (Traditional)"),
        LanguageOption(code: "es", label: "Spanish"),
        LanguageOption(code: "fr", label: "French"),
        LanguageOption(code: "de", label: "German"),
        LanguageOption(code: "pt", label: "Portuguese"),
        LanguageOption(code: "it", label: "Italian"),
        LanguageOption(code: "ru", label: "Russian"),
        LanguageOption(code: "vi", label: "Vietnamese"),
        LanguageOption(code: "id", label: "Indonesian"),
        LanguageOption(code: "th", label: "Thai")
    ]

    struct PendingAppleLine: Sendable {
        let id: String
        let text: String
    }

    struct PendingAppleTranslationJob: Sendable {
        let cacheKey: String
        let trackID: String
        let isSynced: Bool
        let sourceLanguage: Locale.Language
        let lines: [PendingAppleLine]
    }

    var config: LyricsTranslationConfig {
        didSet {
            persistConfig()
            lastErrorMessage = nil
        }
    }

    var apiKey: String {
        didSet {
            let value = apiKey
            Task { [tokenStore] in
                try? await tokenStore.saveAPIKey(value)
            }
        }
    }

    private(set) var syncedTranslationsByKey: [String: [String: String]] = [:]
    private(set) var plainTranslationsByKey: [String: [String: String]] = [:]
    private(set) var syncedRomanizationsByKey: [String: [String: String]] = [:]
    private(set) var plainRomanizationsByKey: [String: [String: String]] = [:]
    private(set) var isTranslating = false
    private(set) var isTestingConnection = false
    private(set) var lastErrorMessage: String?
    var appleSessionConfig: TranslationSession.Configuration?

    private let translator: OpenAICompatibleLyricsTranslator
    private let tokenStore: LyricsTranslationTokenStore

    @ObservationIgnored private var pendingAppleJob: PendingAppleTranslationJob?
    @ObservationIgnored private var pendingAppleBatches: [PendingAppleTranslationJob] = []
    @ObservationIgnored private var openAITranslationTask: Task<Void, Never>?

    init(
        translator: OpenAICompatibleLyricsTranslator = OpenAICompatibleLyricsTranslator(),
        tokenStore: LyricsTranslationTokenStore = LyricsTranslationTokenStore()
    ) {
        self.translator = translator
        self.tokenStore = tokenStore

        if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(LyricsTranslationConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = LyricsTranslationConfig()
        }
        self.apiKey = ""

        Task { [weak self] in
            guard let self else { return }
            if let loaded = await self.tokenStore.loadAPIKey() {
                self.apiKey = loaded
            }
        }
    }

    var isAnyLyricsAssistActive: Bool {
        config.isEnabled || config.romanizeCJK
    }

    func toggleEnabled() {
        config.isEnabled.toggle()
    }

    func toggleRomanizeCJK() {
        config.romanizeCJK.toggle()
    }

    func selectTargetLanguage(_ code: String) {
        config.targetLanguageCode = code
        if !config.isEnabled {
            config.isEnabled = true
        }
    }

    func clearCache() {
        syncedTranslationsByKey.removeAll()
        plainTranslationsByKey.removeAll()
        syncedRomanizationsByKey.removeAll()
        plainRomanizationsByKey.removeAll()
        pendingAppleJob = nil
        pendingAppleBatches.removeAll()
        lastErrorMessage = nil
    }

    func syncedTranslations(for trackID: String) -> [String: String] {
        guard config.isEnabled else { return [:] }
        return syncedTranslationsByKey[cacheKey(for: trackID)] ?? [:]
    }

    func plainLineTranslations(for trackID: String) -> [String: String] {
        guard config.isEnabled else { return [:] }
        return plainTranslationsByKey[cacheKey(for: trackID)] ?? [:]
    }

    func syncedRomanizations(for trackID: String) -> [String: String] {
        guard config.romanizeCJK else { return [:] }
        if isUsingOpenAIRomanization,
           let openAIRoman = syncedRomanizationsByKey[openAIRomanizationCacheKey(for: trackID)] {
            return openAIRoman
        }
        return syncedRomanizationsByKey[onDeviceRomanizationCacheKey(for: trackID)] ?? [:]
    }

    func plainLineRomanizations(for trackID: String) -> [String: String] {
        guard config.romanizeCJK else { return [:] }
        if isUsingOpenAIRomanization,
           let openAIRoman = plainRomanizationsByKey[openAIRomanizationCacheKey(for: trackID)] {
            return openAIRoman
        }
        return plainRomanizationsByKey[onDeviceRomanizationCacheKey(for: trackID)] ?? [:]
    }

    private var isUsingOpenAIRomanization: Bool {
        config.isEnabled
            && config.provider == .openAI
            && UserDefaults.standard.bool(forKey: "developerModeEnabled")
    }

    func targetLanguageDisplayName() -> String {
        if let option = Self.supportedLanguages.first(where: { $0.code == config.targetLanguageCode }) {
            return option.label
        }
        return Locale.current.localizedString(forIdentifier: config.targetLanguageCode) ?? config.targetLanguageCode
    }

    @discardableResult
    func testOpenAIConnection() async -> Result<String, Error> {
        isTestingConnection = true
        lastErrorMessage = nil
        defer { isTestingConnection = false }

        do {
            let sample = try await translator.testConnection(
                targetLanguageName: targetLanguageDisplayName(),
                apiKey: apiKey,
                endpoint: config.apiEndpoint,
                model: config.model
            )
            AppLogStore.shared.log(
                "Translation API verified model=\(config.model)",
                level: .info,
                category: "LyricsTranslation"
            )
            return .success(sample)
        } catch {
            lastErrorMessage = error.localizedDescription
            AppLogStore.shared.log(
                "Translation API test failed: \(error.localizedDescription)",
                level: .warning,
                category: "LyricsTranslation"
            )
            return .failure(error)
        }
    }

    func translateIfNeeded(track: Track?, lyrics: LyricsResult?) {
        openAITranslationTask?.cancel()
        openAITranslationTask = nil
        pendingAppleJob = nil
        pendingAppleBatches.removeAll()

        guard isAnyLyricsAssistActive, let track, let lyrics else {
            isTranslating = false
            return
        }

        let sourcePairs = Self.extractSourcePairs(from: lyrics)
        let analyses = LyricsLanguageDetector.analyzeLines(
            sourcePairs,
            targetLanguageCode: config.targetLanguageCode
        )

        let onDeviceRomanKey = onDeviceRomanizationCacheKey(for: track.id)
        if config.romanizeCJK {
            let needsOnDevice = lyrics.isSynced
                ? (syncedRomanizationsByKey[onDeviceRomanKey] == nil)
                : (plainRomanizationsByKey[onDeviceRomanKey] == nil)
            if needsOnDevice {
                let romanized = LyricsRomanizer.romanizeLines(sourcePairs, analyses: analyses)
                if lyrics.isSynced {
                    syncedRomanizationsByKey[onDeviceRomanKey] = romanized
                } else {
                    plainRomanizationsByKey[onDeviceRomanKey] = romanized
                }
            }
        }

        guard config.isEnabled else {
            isTranslating = false
            return
        }

        let key = cacheKey(for: track.id)
        if lyrics.isSynced {
            if syncedTranslationsByKey[key] != nil {
                isTranslating = false
                return
            }
        } else if plainTranslationsByKey[key] != nil {
            isTranslating = false
            return
        }

        guard !sourcePairs.isEmpty else {
            if lyrics.isSynced {
                syncedTranslationsByKey[key] = [:]
            } else {
                plainTranslationsByKey[key] = [:]
            }
            isTranslating = false
            return
        }

        let translatableLines = analyses.filter { $0.sourceLanguageIdentifier != nil }
        guard !translatableLines.isEmpty else {
            if lyrics.isSynced {
                syncedTranslationsByKey[key] = [:]
            } else {
                plainTranslationsByKey[key] = [:]
            }
            isTranslating = false
            return
        }

        lastErrorMessage = nil
        isTranslating = true

        switch config.provider {
        case .openAI:
            guard UserDefaults.standard.bool(forKey: "developerModeEnabled") else {
                isTranslating = false
                return
            }
            let snapshotConfig = config
            let keyValue = apiKey
            let languageName = targetLanguageDisplayName()
            let lineTexts = sourcePairs.map(\.text)
            let onDeviceFallback = syncedOrPlainOnDeviceRomanizations(
                key: onDeviceRomanKey,
                isSynced: lyrics.isSynced
            ) ?? LyricsRomanizer.romanizeLines(sourcePairs, analyses: analyses)
            let openAIRomanKey = openAIRomanizationCacheKey(for: track.id)

            openAITranslationTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let translatedLines = try await self.translator.translateDetailed(
                        lines: lineTexts,
                        targetLanguageName: languageName,
                        trackTitle: track.title,
                        trackArtist: track.artist,
                        includeRomanization: snapshotConfig.romanizeCJK,
                        apiKey: keyValue,
                        endpoint: snapshotConfig.apiEndpoint,
                        model: snapshotConfig.model
                    )
                    guard !Task.isCancelled else { return }
                    self.storeOpenAIResults(
                        translatedLines,
                        sourcePairs: sourcePairs,
                        translationCacheKey: key,
                        romanizationCacheKey: snapshotConfig.romanizeCJK ? openAIRomanKey : nil,
                        onDeviceRomanizations: onDeviceFallback,
                        isSynced: lyrics.isSynced
                    )
                    self.isTranslating = false
                } catch is CancellationError {
                    self.isTranslating = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.lastErrorMessage = error.localizedDescription
                    self.isTranslating = false
                    AppLogStore.shared.log(
                        "OpenAI lyrics translation failed track=\(track.id): \(error.localizedDescription)",
                        level: .warning,
                        category: "LyricsTranslation"
                    )
                }
            }
        case .apple:
            let batches = buildAppleTranslationBatches(
                from: translatableLines,
                cacheKey: key,
                trackID: track.id,
                isSynced: lyrics.isSynced
            )
            guard let firstBatch = batches.first else {
                if lyrics.isSynced {
                    syncedTranslationsByKey[key] = [:]
                } else {
                    plainTranslationsByKey[key] = [:]
                }
                isTranslating = false
                return
            }
            pendingAppleBatches = Array(batches.dropFirst())
            scheduleAppleBatch(firstBatch)
        }
    }

    private func buildAppleTranslationBatches(
        from translatableLines: [LyricsLanguageDetector.LineAnalysis],
        cacheKey: String,
        trackID: String,
        isSynced: Bool
    ) -> [PendingAppleTranslationJob] {
        var orderedLanguageCodes: [String] = []
        var linesByLanguageCode: [String: [PendingAppleLine]] = [:]

        for line in translatableLines {
            guard let code = line.sourceLanguageIdentifier else { continue }
            if linesByLanguageCode[code] == nil {
                orderedLanguageCodes.append(code)
            }
            linesByLanguageCode[code, default: []].append(
                PendingAppleLine(id: line.id, text: line.text)
            )
        }

        return orderedLanguageCodes.compactMap { code in
            guard let lines = linesByLanguageCode[code], !lines.isEmpty else { return nil }
            return PendingAppleTranslationJob(
                cacheKey: cacheKey,
                trackID: trackID,
                isSynced: isSynced,
                sourceLanguage: Locale.Language(identifier: code),
                lines: lines
            )
        }
    }

    private func scheduleAppleBatch(_ batch: PendingAppleTranslationJob) {
        pendingAppleJob = batch
        let target = Locale.Language(identifier: config.targetLanguageCode)
        if var existing = appleSessionConfig,
           existing.source == batch.sourceLanguage,
           existing.target == target {
            existing.invalidate()
            appleSessionConfig = existing
        } else {
            appleSessionConfig = TranslationSession.Configuration(
                source: batch.sourceLanguage,
                target: target
            )
        }
    }

    private func consumePendingAppleJob() -> PendingAppleTranslationJob? {
        let job = pendingAppleJob
        pendingAppleJob = nil
        return job
    }

    private func finishAppleTranslation(
        job: PendingAppleTranslationJob,
        responsePairs: [(id: String?, text: String)],
        errorMessage: String?
    ) {
        if let errorMessage {
            lastErrorMessage = errorMessage
            AppLogStore.shared.log(
                "Apple lyrics translation failed track=\(job.trackID) source=\(job.sourceLanguage.minimalIdentifier): \(errorMessage)",
                level: .warning,
                category: "LyricsTranslation"
            )
        } else {
            var map = (job.isSynced
                ? syncedTranslationsByKey[job.cacheKey]
                : plainTranslationsByKey[job.cacheKey]) ?? [:]
            for pair in responsePairs {
                if let id = pair.id {
                    let trimmed = pair.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        map[id] = trimmed
                    }
                }
            }
            if job.isSynced {
                syncedTranslationsByKey[job.cacheKey] = map
            } else {
                plainTranslationsByKey[job.cacheKey] = map
            }
            lastErrorMessage = nil
        }

        if !pendingAppleBatches.isEmpty {
            let nextBatch = pendingAppleBatches.removeFirst()
            scheduleAppleBatch(nextBatch)
        } else {
            isTranslating = false
        }
    }

    nonisolated(nonsending) static func executeAppleTranslation(
        session: TranslationSession,
        store: LyricsTranslationStore
    ) async {
        guard let job = await MainActor.run(body: { store.consumePendingAppleJob() }) else { return }

        let requests = job.lines.map { line in
            TranslationSession.Request(sourceText: line.text, clientIdentifier: line.id)
        }

        // TranslationSession is non-Sendable while translations(from:) is @concurrent under Swift 6.2;
        // .translationTask gives exclusive access to this session for the duration of the callback.
        nonisolated(unsafe) let translationSession = session

        do {
            let responses = try await translationSession.translations(from: requests)
            let pairs = responses.map { ($0.clientIdentifier, $0.targetText) }
            await MainActor.run {
                store.finishAppleTranslation(job: job, responsePairs: pairs, errorMessage: nil)
            }
        } catch {
            await MainActor.run {
                store.finishAppleTranslation(
                    job: job,
                    responsePairs: [],
                    errorMessage: error.localizedDescription
                )
            }
        }
    }

    private static func extractSourcePairs(from lyrics: LyricsResult) -> [(id: String, text: String)] {
        if lyrics.isSynced {
            return lyrics.lines.compactMap { line in
                let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != "♪" else { return nil }
                return (line.id, line.text)
            }
        } else {
            let rawLines = lyrics.plainText.components(separatedBy: .newlines)
            return rawLines.enumerated().compactMap { index, text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return (String(index), text)
            }
        }
    }

    private func syncedOrPlainOnDeviceRomanizations(key: String, isSynced: Bool) -> [String: String]? {
        isSynced ? syncedRomanizationsByKey[key] : plainRomanizationsByKey[key]
    }

    private func storeOpenAIResults(
        _ results: [LyricsTranslatedLine],
        sourcePairs: [(id: String, text: String)],
        translationCacheKey: String,
        romanizationCacheKey: String?,
        onDeviceRomanizations: [String: String],
        isSynced: Bool
    ) {
        var translationMap: [String: String] = [:]
        var romanizationMap: [String: String] = [:]

        for (pair, item) in zip(sourcePairs, results) {
            let trimmedTranslation = item.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTranslation.isEmpty {
                translationMap[pair.id] = trimmedTranslation
            }

            if romanizationCacheKey != nil, LyricsRomanizer.containsCJK(pair.text) {
                let llmRoman = item.romanization?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !llmRoman.isEmpty,
                   llmRoman.caseInsensitiveCompare(pair.text.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
                    romanizationMap[pair.id] = llmRoman
                } else if let fallback = onDeviceRomanizations[pair.id] {
                    romanizationMap[pair.id] = fallback
                }
            }
        }

        if isSynced {
            syncedTranslationsByKey[translationCacheKey] = translationMap
            if let romanizationCacheKey {
                syncedRomanizationsByKey[romanizationCacheKey] = romanizationMap
            }
        } else {
            plainTranslationsByKey[translationCacheKey] = translationMap
            if let romanizationCacheKey {
                plainRomanizationsByKey[romanizationCacheKey] = romanizationMap
            }
        }
    }

    private func cacheKey(for trackID: String) -> String {
        let modelPart = config.provider == .openAI ? config.model.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let romanPart = config.provider == .openAI ? "|\(config.romanizeCJK)" : ""
        return "\(trackID)|\(config.provider.rawValue)|\(config.targetLanguageCode)|\(modelPart)\(romanPart)"
    }

    private func onDeviceRomanizationCacheKey(for trackID: String) -> String {
        "\(trackID)|onDevice"
    }

    private func openAIRomanizationCacheKey(for trackID: String) -> String {
        let modelPart = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(trackID)|openAI|\(modelPart)"
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }
}
