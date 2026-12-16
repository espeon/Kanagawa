import Foundation
import Synchronization
import Testing
@testable import KanagawaCore

private final class StubTranslationURLProtocol: URLProtocol, @unchecked Sendable {
    struct CapturedRequest: Sendable {
        let method: String
        let path: String
        let authorization: String?
        let body: Data
    }

    typealias Handler = @Sendable (CapturedRequest) -> (Int, Data)

    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(host: String, handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(host: String) {
        _ = handlers.withLock { $0.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let captured = CapturedRequest(
            method: request.httpMethod ?? "POST",
            path: url.path,
            authorization: request.value(forHTTPHeaderField: "Authorization"),
            body: Self.readBody(from: request)
        )
        let (status, responseBody) = handler(captured)
        guard let http = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
            return
        }

        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !responseBody.isEmpty {
            client?.urlProtocol(self, didLoad: responseBody)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private func makeStubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubTranslationURLProtocol.self]
    return URLSession(configuration: config)
}

@Test func normalizedChatCompletionsURLHandlesPresetsAndDirectPaths() {
    #expect(
        OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: "")?.absoluteString
            == "https://openrouter.ai/api/v1/chat/completions"
    )
    #expect(
        OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: "https://openrouter.ai/api/v1/")?.absoluteString
            == "https://openrouter.ai/api/v1/chat/completions"
    )
    #expect(
        OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: "https://api.openai.com/v1/chat/completions")?.absoluteString
            == "https://api.openai.com/v1/chat/completions"
    )
    #expect(
        OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: "http://localhost:11434/v1")?.absoluteString
            == "http://localhost:11434/v1/chat/completions"
    )
    #expect(OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: "not a url") == nil)
}

@Test func parseTranslationsResponseStripsMarkdownFencesAndChecksLineCount() throws {
    let fencedIndexed = """
    ```json
    {"translations": [{"i": 1, "t": "World"}, {"i": 0, "t": "Hello"}]}
    ```
    """
    let parsedIndexed = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(fencedIndexed, expectedCount: 2)
    #expect(parsedIndexed == ["Hello", "World"])

    let topLevelIndexed = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(
        #"Here is the JSON: [{"i":0,"t":"One"},{"i":1,"text":"Two"}]"#,
        expectedCount: 2
    )
    #expect(topLevelIndexed == ["One", "Two"])

    let legacyBareArray = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(#"["One", "Two"]"#, expectedCount: 2)
    #expect(legacyBareArray == ["One", "Two"])

    #expect(throws: LyricsTranslationError.lineCountMismatch(expected: 3, actual: 2)) {
        _ = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(
            #"{"translations":[{"i":0,"t":"a"},{"i":1,"t":"b"}]}"#,
            expectedCount: 3
        )
    }

    #expect(throws: LyricsTranslationError.invalidResponse) {
        _ = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(
            #"{"translations":[{"i":0,"t":"a"},{"i":0,"t":"b"}]}"#,
            expectedCount: 2
        )
    }

    #expect(throws: LyricsTranslationError.invalidResponse) {
        _ = try OpenAICompatibleLyricsTranslator.parseTranslationsResponse(
            #"{"translations":[{"i":0,"t":"a"},{"i":5,"t":"b"}]}"#,
            expectedCount: 2
        )
    }
}

@Test func openAICompatibleTranslatorPostsChatCompletionAndDecodesTranslations() async throws {
    let host = "or-\(UUID().uuidString.lowercased()).test"
    defer { StubTranslationURLProtocol.unregister(host: host) }

    let captured = Mutex<[StubTranslationURLProtocol.CapturedRequest]>([])
    StubTranslationURLProtocol.register(host: host) { req in
        captured.withLock { $0.append(req) }
        let payload = Data(
            #"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"Good evening\"},{\"i\":1,\"t\":\"See you tomorrow\"}]}"}}]}"#.utf8
        )
        return (200, payload)
    }

    let translator = OpenAICompatibleLyricsTranslator(session: makeStubSession())
    let result = try await translator.translate(
        lines: ["こんばんは", "また明日"],
        targetLanguageName: "English",
        trackTitle: "Night Walk",
        trackArtist: "Lamp",
        apiKey: "sk-or-test-key",
        endpoint: "https://\(host)/api/v1",
        model: "google/gemini-2.5-flash-lite"
    )

    #expect(result == ["Good evening", "See you tomorrow"])

    let requests = captured.withLock { $0 }
    #expect(requests.count == 1)
    #expect(requests[0].method == "POST")
    #expect(requests[0].path == "/api/v1/chat/completions")
    #expect(requests[0].authorization == "Bearer sk-or-test-key")
    let requestJSON = try JSONSerialization.jsonObject(with: requests[0].body) as? [String: Any]
    #expect(requestJSON?["model"] as? String == "google/gemini-2.5-flash-lite")
    let messages = requestJSON?["messages"] as? [[String: Any]]
    let systemContent = messages?.first?["content"] as? String ?? ""
    let userContent = messages?.last?["content"] as? String ?? ""
    #expect(systemContent.contains(#"{"translations": [{"i": 0, "t": "..."}]}"#))
    #expect(!systemContent.contains("English"))
    #expect(!systemContent.contains("2"))
    #expect(userContent.contains("Target language: English"))
    #expect(userContent.contains(#""i":0"#) && userContent.contains(#""text":"こんばんは""#))
}

@Test func lyricsTranslationConfigDecodesLegacyDefaults() throws {
    let emptyJSON = Data("{}".utf8)
    let config = try JSONDecoder().decode(LyricsTranslationConfig.self, from: emptyJSON)
    #expect(config.isEnabled == false)
    #expect(config.romanizeCJK == false)
    #expect(config.provider == .apple)
    #expect(config.apiEndpoint == OpenAICompatibleLyricsTranslator.openRouterEndpoint)
    #expect(config.model == OpenAICompatibleLyricsTranslator.defaultModel)
}

@Test func openAICompatibleTranslatorDecodesRomanizationsWhenRequested() async throws {
    let host = "or-roman-\(UUID().uuidString.lowercased()).test"
    defer { StubTranslationURLProtocol.unregister(host: host) }

    let captured = Mutex<[StubTranslationURLProtocol.CapturedRequest]>([])
    StubTranslationURLProtocol.register(host: host) { req in
        captured.withLock { $0.append(req) }
        let payload = Data(
            #"{"choices":[{"message":{"content":"{\"translations\":[{\"i\":0,\"t\":\"I miss you\",\"r\":\"wǒ hǎo xiǎng nǐ\"},{\"i\":1,\"t\":\"\",\"r\":\"\"}]}"}}]}"#.utf8
        )
        return (200, payload)
    }

    let translator = OpenAICompatibleLyricsTranslator(session: makeStubSession())
    let result = try await translator.translateDetailed(
        lines: ["我好想你", "See you soon"],
        targetLanguageName: "English",
        trackTitle: nil,
        trackArtist: nil,
        includeRomanization: true,
        apiKey: "sk-or-test-key",
        endpoint: "https://\(host)/api/v1",
        model: "google/gemini-2.5-flash-lite"
    )

    #expect(result.count == 2)
    #expect(result[0] == LyricsTranslatedLine(translation: "I miss you", romanization: "wǒ hǎo xiǎng nǐ"))
    #expect(result[1] == LyricsTranslatedLine(translation: "", romanization: ""))

    let requests = captured.withLock { $0 }
    let requestJSON = try JSONSerialization.jsonObject(with: requests[0].body) as? [String: Any]
    let messages = requestJSON?["messages"] as? [[String: Any]]
    let systemContent = messages?.first?["content"] as? String ?? ""
    #expect(systemContent.contains(#"{"translations": [{"i": 0, "t": "...", "r": "..."}]}"#))
}

@Test func granularLanguageDetectorFindsChineseChorusInEnglishSong() {
    let lines: [(id: String, text: String)] = [
        ("0", "Walking down the empty street tonight"),
        ("1", "Thinking about the words you said"),
        ("2", "Yeah I still remember every sign"),
        ("3", "我好想你"),
        ("4", "在這座城市裡等著你"),
        ("5", "Waiting for you 在這座城市裡")
    ]

    let analyses = LyricsLanguageDetector.analyzeLines(lines, targetLanguageCode: "en")
    #expect(analyses.count == 6)

    // English lines match target -> skipped
    #expect(analyses[0].sourceLanguageIdentifier == nil)
    #expect(analyses[0].cjkLanguage == nil)
    #expect(analyses[1].sourceLanguageIdentifier == nil)
    #expect(analyses[2].sourceLanguageIdentifier == nil)

    // Pure Chinese & mixed English+Chinese chorus lines -> detected as Chinese
    #expect(analyses[3].cjkLanguage == .chineseTraditional)
    #expect(analyses[3].sourceLanguageIdentifier == "zh-Hant")
    #expect(analyses[4].cjkLanguage == .chineseTraditional)
    #expect(analyses[4].sourceLanguageIdentifier == "zh-Hant")
    #expect(analyses[5].cjkLanguage == .chineseTraditional)
    #expect(analyses[5].sourceLanguageIdentifier == "zh-Hant")
}

@Test func granularLanguageDetectorSeparatesJapaneseKoreanAndChineseAndTargetInverses() {
    let lines: [(id: String, text: String)] = [
        ("0", "世界でいちばんおひめさま"),
        ("1", "今夜"),
        ("2", "안녕하세요 오늘 밤"),
        ("3", "Don't stop dancing tonight")
    ]

    let toEnglish = LyricsLanguageDetector.analyzeLines(lines, targetLanguageCode: "en")
    #expect(toEnglish[0].cjkLanguage == .japanese)
    #expect(toEnglish[0].sourceLanguageIdentifier == "ja")
    // Pure kanji "今夜" inside a Japanese song (with Kana present) stays Japanese
    #expect(toEnglish[1].cjkLanguage == .japanese)
    #expect(toEnglish[1].sourceLanguageIdentifier == "ja")
    #expect(toEnglish[2].cjkLanguage == .korean)
    #expect(toEnglish[2].sourceLanguageIdentifier == "ko")
    #expect(toEnglish[3].sourceLanguageIdentifier == nil)

    // When target is Japanese, Japanese lines are skipped while English & Korean are detected
    let toJapanese = LyricsLanguageDetector.analyzeLines(lines, targetLanguageCode: "ja")
    #expect(toJapanese[0].sourceLanguageIdentifier == nil)
    #expect(toJapanese[1].sourceLanguageIdentifier == nil)
    #expect(toJapanese[2].sourceLanguageIdentifier == "ko")
    #expect(toJapanese[3].sourceLanguageIdentifier == "en")
}

@Test func cjkRomanizerHandlesJapaneseChineseKoreanAndSkipsPlainLatin() {
    #expect(LyricsRomanizer.romanize("Walking down the street") == nil)

    let jaMixed = LyricsRomanizer.romanize("待ってる vs 今夜", language: .japanese) ?? ""
    #expect(jaMixed.contains("matteru"))
    #expect(jaMixed.contains("vs"))
    #expect(!jaMixed.contains("buiesu"))

    let jaParticles = LyricsRomanizer.romanize("私はあなたを愛してる", language: .japanese) ?? ""
    #expect(jaParticles.contains(" wa "))

    let zhMixed = LyricsRomanizer.romanize("100分的愛 (Oh yeah)", language: .chineseTraditional) ?? ""
    #expect(zhMixed.contains("100 fēn de ài"))
    #expect(zhMixed.contains("(Oh yeah)"))

    let koLine = LyricsRomanizer.romanize("사랑해 오늘 밤", language: .korean) ?? ""
    #expect(!koLine.isEmpty)
    #expect(!LyricsRomanizer.containsCJK(koLine))
}
