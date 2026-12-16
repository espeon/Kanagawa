import Foundation
@preconcurrency import SwiftyTube

public enum LyricsTranslationProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case apple
    case openAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .apple:
            "Apple Translate (On-Device)"
        case .openAI:
            "OpenRouter / OpenAI-Compatible"
        }
    }
}

public struct LyricsTranslationConfig: Codable, Equatable, Hashable, Sendable {
    public var isEnabled: Bool
    public var romanizeCJK: Bool
    public var provider: LyricsTranslationProvider
    public var targetLanguageCode: String
    public var apiEndpoint: String
    public var model: String

    public static var defaultTargetLanguageCode: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    public init(
        isEnabled: Bool = false,
        romanizeCJK: Bool = false,
        provider: LyricsTranslationProvider = .apple,
        targetLanguageCode: String = LyricsTranslationConfig.defaultTargetLanguageCode,
        apiEndpoint: String = OpenAICompatibleLyricsTranslator.openRouterEndpoint,
        model: String = OpenAICompatibleLyricsTranslator.defaultModel
    ) {
        self.isEnabled = isEnabled
        self.romanizeCJK = romanizeCJK
        self.provider = provider
        self.targetLanguageCode = targetLanguageCode
        self.apiEndpoint = apiEndpoint
        self.model = model
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.romanizeCJK = try container.decodeIfPresent(Bool.self, forKey: .romanizeCJK) ?? false
        self.provider = try container.decodeIfPresent(LyricsTranslationProvider.self, forKey: .provider) ?? .apple
        self.targetLanguageCode = try container.decodeIfPresent(String.self, forKey: .targetLanguageCode)
            ?? Self.defaultTargetLanguageCode
        self.apiEndpoint = try container.decodeIfPresent(String.self, forKey: .apiEndpoint)
            ?? OpenAICompatibleLyricsTranslator.openRouterEndpoint
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
            ?? OpenAICompatibleLyricsTranslator.defaultModel
    }
}

public struct LyricsTranslatedLine: Equatable, Sendable {
    public let translation: String
    public let romanization: String?

    public init(translation: String, romanization: String? = nil) {
        self.translation = translation
        self.romanization = romanization
    }
}

public actor LyricsTranslationTokenStore {
    private let secureStore: SecureStore
    private let accountKey: String

    public init(
        service: String = "vg.nat.Kanagawa.translation",
        accountKey: String = "api-key"
    ) {
        self.secureStore = SecureStore(service: service)
        self.accountKey = accountKey
    }

    public func loadAPIKey() -> String? {
        guard let data = try? secureStore.load(for: accountKey),
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            return nil
        }
        return key
    }

    public func saveAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try clearAPIKey()
            return
        }
        try secureStore.save(Data(trimmed.utf8), for: accountKey)
    }

    public func clearAPIKey() throws {
        try secureStore.delete(for: accountKey)
    }
}

public enum LyricsTranslationError: Error, LocalizedError, Sendable, Equatable {
    case invalidEndpoint
    case missingModel
    case missingAPIKey
    case unauthorized
    case httpStatus(Int, String?)
    case invalidResponse
    case lineCountMismatch(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "Translation API URL is invalid."
        case .missingModel:
            "Enter a model ID in Lyrics Translation settings."
        case .missingAPIKey:
            "Enter an API key in Lyrics Translation settings."
        case .unauthorized:
            "Translation API rejected the API key."
        case let .httpStatus(code, detail):
            if let detail, !detail.isEmpty {
                "Translation HTTP \(code): \(detail)"
            } else {
                "Translation HTTP \(code)."
            }
        case .invalidResponse:
            "Translation API returned an unexpected response."
        case let .lineCountMismatch(expected, actual):
            "Translation returned \(actual) lines instead of \(expected)."
        }
    }
}

public struct OpenAICompatibleLyricsTranslator: Sendable {
    public static let openRouterEndpoint = "https://openrouter.ai/api/v1"
    public static let openAIEndpoint = "https://api.openai.com/v1"
    public static let ollamaEndpoint = "http://localhost:11434/v1"
    public static let defaultModel = "google/gemini-2.5-flash-lite"

    private static let systemPrompt = """
    You translate song lyrics into the requested target language for synchronized display.
    Input is a JSON array of objects: [{"i": 0, "text": "..."}].
    Return ONLY raw valid JSON (no markdown fences, no commentary) matching:
    {"translations": [{"i": 0, "t": "..."}]}

    Rules:
    - Output MUST contain every input index "i" in exact order, with count equal to the input array length.
    - Read the full lyrics for context, preserving tone, emotion, and natural phrasing.
    - If one sentence spans multiple lines, distribute the natural translation across those same line indices; never merge, split, or duplicate meaning across lines.
    - Translate identical repeated lines (e.g. choruses) consistently unless context changes the meaning.
    - Return "" for "t" ONLY if the line is empty, purely instrumental/symbols (e.g. "♪"), section labels (e.g. "[Chorus]"), or already 100% in the target language.
    - For mixed-language lines, translate only the non-target-language parts into a natural line in the target language.
    """

    private static let systemPromptWithRomanization = """
    You translate song lyrics into the requested target language and provide phonetic romanization for CJK lyrics for synchronized display.
    Input is a JSON array of objects: [{"i": 0, "text": "..."}].
    Return ONLY raw valid JSON (no markdown fences, no commentary) matching:
    {"translations": [{"i": 0, "t": "...", "r": "..."}]}

    Rules:
    - Output MUST contain every input index "i" in exact order, with count equal to the input array length.
    - Read the full lyrics for context, preserving tone, emotion, and natural phrasing.
    - If one sentence spans multiple lines, distribute the natural translation across those same line indices; never merge, split, or duplicate meaning across lines.
    - Translate identical repeated lines (e.g. choruses) consistently unless context changes the meaning.
    - Return "" for "t" ONLY if the line is empty, purely instrumental/symbols (e.g. "♪"), section labels (e.g. "[Chorus]"), or already 100% in the target language.
    - For mixed-language lines, translate only the non-target-language parts into a natural line in the target language.
    - For "r", provide natural space-separated phonetic romanization ONLY if the line contains Chinese, Japanese, or Korean characters (Hepburn romaji for Japanese, Pinyin with tone marks for Chinese, Revised Romanization for Korean, preserving any inline English/Latin words verbatim); otherwise return "".
    """

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func normalizedChatCompletionsURL(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            trimmed = openRouterEndpoint
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host, !host.isEmpty,
              let baseURL = components.url else {
            return nil
        }

        if baseURL.path.lowercased().hasSuffix("/chat/completions") {
            return baseURL
        }
        return baseURL.appending(path: "chat/completions")
    }

    private struct IndexedLineInput: Encodable {
        let i: Int
        let text: String
    }

    public static func parseTranslationsResponse(_ content: String, expectedCount: Int) throws -> [String] {
        let results = try parseTranslatedLinesResponse(content, expectedCount: expectedCount)
        return results.map(\.translation)
    }

    public static func parseTranslatedLinesResponse(
        _ content: String,
        expectedCount: Int
    ) throws -> [LyricsTranslatedLine] {
        var cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if let closingRange = cleaned.range(of: "```", options: .backwards) {
                cleaned = String(cleaned[..<closingRange.lowerBound])
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let json: Any
        if let directData = cleaned.data(using: .utf8),
           let directJSON = try? JSONSerialization.jsonObject(with: directData) {
            json = directJSON
        } else if let sliced = sliceJSONPayload(from: cleaned),
                  let slicedData = sliced.data(using: .utf8),
                  let slicedJSON = try? JSONSerialization.jsonObject(with: slicedData) {
            json = slicedJSON
        } else {
            throw LyricsTranslationError.invalidResponse
        }

        if let object = json as? [String: Any],
           let items = object["translations"] as? [[String: Any]] {
            return try mapIndexedTranslations(items, expectedCount: expectedCount)
        }
        if let items = json as? [[String: Any]] {
            return try mapIndexedTranslations(items, expectedCount: expectedCount)
        }

        let parsed: [String]
        if let object = json as? [String: Any],
           let array = object["translations"] as? [String] {
            parsed = array
        } else if let array = json as? [String] {
            parsed = array
        } else {
            throw LyricsTranslationError.invalidResponse
        }

        guard parsed.count == expectedCount else {
            throw LyricsTranslationError.lineCountMismatch(expected: expectedCount, actual: parsed.count)
        }
        return parsed.map { LyricsTranslatedLine(translation: $0, romanization: nil) }
    }

    private static func sliceJSONPayload(from text: String) -> String? {
        let candidates: [(Character, Character)] = [("{", "}"), ("[", "]")]
        var bestRange: Range<String.Index>?

        for (open, close) in candidates {
            guard let start = text.firstIndex(of: open),
                  let end = text.lastIndex(of: close),
                  start < end else {
                continue
            }
            if bestRange == nil || start < bestRange!.lowerBound {
                bestRange = start..<text.index(after: end)
            }
        }
        return bestRange.map { String(text[$0]) }
    }

    private static func mapIndexedTranslations(
        _ items: [[String: Any]],
        expectedCount: Int
    ) throws -> [LyricsTranslatedLine] {
        guard items.count == expectedCount else {
            throw LyricsTranslationError.lineCountMismatch(expected: expectedCount, actual: items.count)
        }
        var byIndex: [Int: LyricsTranslatedLine] = [:]
        byIndex.reserveCapacity(expectedCount)
        for item in items {
            guard let idx = item["i"] as? Int,
                  (0..<expectedCount).contains(idx),
                  byIndex[idx] == nil,
                  let translated = (item["t"] as? String) ?? (item["text"] as? String) else {
                throw LyricsTranslationError.invalidResponse
            }
            let romanization = (item["r"] as? String) ?? (item["romanization"] as? String)
            byIndex[idx] = LyricsTranslatedLine(translation: translated, romanization: romanization)
        }
        return (0..<expectedCount).map { byIndex[$0]! }
    }

    public func testConnection(
        targetLanguageName: String,
        apiKey: String,
        endpoint: String,
        model: String
    ) async throws -> String {
        let translated = try await translate(
            lines: ["世界でいちばんおひめさま"],
            targetLanguageName: targetLanguageName,
            trackTitle: nil,
            trackArtist: nil,
            apiKey: apiKey,
            endpoint: endpoint,
            model: model
        )
        return translated.first ?? ""
    }

    public func translate(
        lines: [String],
        targetLanguageName: String,
        trackTitle: String?,
        trackArtist: String?,
        apiKey: String,
        endpoint: String,
        model: String
    ) async throws -> [String] {
        let detailed = try await translateDetailed(
            lines: lines,
            targetLanguageName: targetLanguageName,
            trackTitle: trackTitle,
            trackArtist: trackArtist,
            includeRomanization: false,
            apiKey: apiKey,
            endpoint: endpoint,
            model: model
        )
        return detailed.map(\.translation)
    }

    public func translateDetailed(
        lines: [String],
        targetLanguageName: String,
        trackTitle: String?,
        trackArtist: String?,
        includeRomanization: Bool,
        apiKey: String,
        endpoint: String,
        model: String
    ) async throws -> [LyricsTranslatedLine] {
        guard !lines.isEmpty else { return [] }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            throw LyricsTranslationError.missingModel
        }

        guard let url = Self.normalizedChatCompletionsURL(from: endpoint) else {
            throw LyricsTranslationError.invalidEndpoint
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = url.host?.lowercased() ?? ""
        let isLocalHost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
        if trimmedKey.isEmpty && !isLocalHost {
            throw LyricsTranslationError.missingAPIKey
        }

        let indexedInput = lines.enumerated().map { IndexedLineInput(i: $0.offset, text: $0.element) }
        let linesPayload = try JSONEncoder().encode(indexedInput)
        let linesJSON = String(data: linesPayload, encoding: .utf8) ?? "[]"

        var contextHeader = "Target language: \(targetLanguageName)\n"
        if let trackTitle, !trackTitle.isEmpty {
            contextHeader += "Track: \(trackTitle)\n"
        }
        if let trackArtist, !trackArtist.isEmpty {
            contextHeader += "Artist: \(trackArtist)\n"
        }

        let userPrompt = """
        \(contextHeader)Input lines (\(lines.count)):
        \(linesJSON)
        """

        let prompt = includeRomanization ? Self.systemPromptWithRomanization : Self.systemPrompt

        let body: [String: Any] = [
            "model": trimmedModel,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": prompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://github.com/espeon/Kanagawa", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Kanagawa", forHTTPHeaderField: "X-Title")
        request.setValue("Kanagawa", forHTTPHeaderField: "User-Agent")
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 45
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LyricsTranslationError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw LyricsTranslationError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8)
            throw LyricsTranslationError.httpStatus(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LyricsTranslationError.invalidResponse
        }

        return try Self.parseTranslatedLinesResponse(content, expectedCount: lines.count)
    }
}
