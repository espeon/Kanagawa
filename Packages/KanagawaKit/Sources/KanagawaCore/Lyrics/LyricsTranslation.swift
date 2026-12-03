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
    public var provider: LyricsTranslationProvider
    public var targetLanguageCode: String
    public var apiEndpoint: String
    public var model: String

    public static var defaultTargetLanguageCode: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    public init(
        isEnabled: Bool = false,
        provider: LyricsTranslationProvider = .apple,
        targetLanguageCode: String = LyricsTranslationConfig.defaultTargetLanguageCode,
        apiEndpoint: String = OpenAICompatibleLyricsTranslator.openRouterEndpoint,
        model: String = OpenAICompatibleLyricsTranslator.defaultModel
    ) {
        self.isEnabled = isEnabled
        self.provider = provider
        self.targetLanguageCode = targetLanguageCode
        self.apiEndpoint = apiEndpoint
        self.model = model
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.provider = try container.decodeIfPresent(LyricsTranslationProvider.self, forKey: .provider) ?? .apple
        self.targetLanguageCode = try container.decodeIfPresent(String.self, forKey: .targetLanguageCode)
            ?? Self.defaultTargetLanguageCode
        self.apiEndpoint = try container.decodeIfPresent(String.self, forKey: .apiEndpoint)
            ?? OpenAICompatibleLyricsTranslator.openRouterEndpoint
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
            ?? OpenAICompatibleLyricsTranslator.defaultModel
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

    public static func parseTranslationsResponse(_ content: String, expectedCount: Int) throws -> [String] {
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

        guard let data = cleaned.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            throw LyricsTranslationError.invalidResponse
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
        return parsed
    }

    public func testConnection(
        targetLanguageName: String,
        apiKey: String,
        endpoint: String,
        model: String
    ) async throws -> String {
        let translated = try await translate(
            lines: ["こんにちは世界"],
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

        let linesPayload = try JSONSerialization.data(withJSONObject: lines)
        let linesJSON = String(data: linesPayload, encoding: .utf8) ?? "[]"

        var contextHeader = ""
        if let trackTitle, !trackTitle.isEmpty {
            contextHeader += "Track: \(trackTitle)\n"
        }
        if let trackArtist, !trackArtist.isEmpty {
            contextHeader += "Artist: \(trackArtist)\n"
        }

        let systemPrompt = """
        You translate song lyrics line by line into \(targetLanguageName).
        Return ONLY valid JSON of the form {"translations":["..."]}.
        Rules:
        - Output array length MUST exactly equal the input array length (\(lines.count)).
        - Preserve poetic meaning and natural phrasing.
        - If a line is empty, instrumental (e.g. "♪"), or already in \(targetLanguageName), return "" for that index.
        - Do not merge, split, number, or add explanations.
        """
        let userPrompt = """
        \(contextHeader)Input lines (\(lines.count)):
        \(linesJSON)
        """

        let body: [String: Any] = [
            "model": trimmedModel,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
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

        return try Self.parseTranslationsResponse(content, expectedCount: lines.count)
    }
}
