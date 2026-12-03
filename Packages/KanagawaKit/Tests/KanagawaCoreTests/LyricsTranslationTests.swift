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
    #expect(config.provider == .apple)
    #expect(config.apiEndpoint == OpenAICompatibleLyricsTranslator.openRouterEndpoint)
    #expect(config.model == OpenAICompatibleLyricsTranslator.defaultModel)
}
