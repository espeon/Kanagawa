import Foundation

public enum DJVoiceError: Error, LocalizedError, Sendable, Equatable {
    case missingAPIKey
    case missingModel
    case invalidEndpoint
    case emptyText
    case unauthorized
    case httpStatus(Int, String?)
    case emptyAudioData
    case unreadableReferenceAudio

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Enter an API key for the selected DJ voice provider."
        case .missingModel:
            "Enter a voice model ID in DJ settings."
        case .invalidEndpoint:
            "Voice API URL is invalid."
        case .emptyText:
            "Cannot synthesize empty DJ script."
        case .unauthorized:
            "Voice API rejected the API key."
        case let .httpStatus(code, detail):
            if let detail, !detail.isEmpty {
                "Voice API HTTP \(code): \(detail)"
            } else {
                "Voice API HTTP \(code)."
            }
        case .emptyAudioData:
            "Voice API returned empty audio data."
        case .unreadableReferenceAudio:
            "Selected reference audio file could not be read."
        }
    }
}

public protocol DJVoiceProvider: Sendable {
    func synthesize(text: String) async throws -> Data
}

public struct OpenRouterVoiceProvider: DJVoiceProvider {
    public static let speechEndpoint = URL(string: "https://openrouter.ai/api/v1/audio/speech")!

    private let apiKey: String
    private let model: String
    private let endpoint: URL
    private let session: URLSession

    public init(
        apiKey: String,
        model: String = "fish-audio/s3-pro:free",
        endpoint: URL = OpenRouterVoiceProvider.speechEndpoint,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoint = endpoint
        self.session = session
    }

    public func buildRequest(text: String) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { throw DJVoiceError.emptyText }
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        guard !model.isEmpty else { throw DJVoiceError.missingModel }

        let body: [String: Any] = [
            "model": model,
            "input": trimmedText,
            "response_format": "mp3",
            "provider": [
                "only": ["fish-audio"]
            ]
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func synthesize(text: String) async throws -> Data {
        let request = try buildRequest(text: text)
        let (data, response) = try await session.data(for: request)
        return try Self.validateAudioResponse(data: data, response: response)
    }

    static func validateAudioResponse(data: Data, response: URLResponse) throws -> Data {
        guard let http = response as? HTTPURLResponse else {
            throw DJVoiceError.emptyAudioData
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw DJVoiceError.unauthorized
            }
            let detail = Self.extractErrorDetail(from: data)
            throw DJVoiceError.httpStatus(http.statusCode, detail)
        }
        guard !data.isEmpty else {
            throw DJVoiceError.emptyAudioData
        }
        return data
    }

    private static func extractErrorDetail(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let msg = error["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
            if let detail = json["detail"] as? String {
                return detail
            }
        }
        if let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return String(text.prefix(180))
        }
        return nil
    }
}

public struct FishAudioNativeVoiceProvider: DJVoiceProvider {
    public static let ttsEndpoint = URL(string: "https://api.fish.audio/v1/tts")!

    private let apiKey: String
    private let referenceID: String
    private let referenceAudioPath: String?
    private let referenceTranscript: String
    private let endpoint: URL
    private let session: URLSession

    public init(
        apiKey: String,
        referenceID: String = "",
        referenceAudioPath: String? = nil,
        referenceTranscript: String = "",
        endpoint: URL = FishAudioNativeVoiceProvider.ttsEndpoint,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.referenceID = referenceID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.referenceAudioPath = referenceAudioPath
        self.referenceTranscript = referenceTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoint = endpoint
        self.session = session
    }

    public func buildRequest(text: String) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { throw DJVoiceError.emptyText }
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }

        var body: [String: Any] = [
            "text": trimmedText,
            "format": "mp3"
        ]

        if !referenceID.isEmpty {
            body["reference_id"] = referenceID
        } else if let referenceAudioPath, !referenceAudioPath.isEmpty {
            let fileURL = URL(fileURLWithPath: referenceAudioPath)
            guard let audioData = try? Data(contentsOf: fileURL), !audioData.isEmpty else {
                throw DJVoiceError.unreadableReferenceAudio
            }
            body["references"] = [
                [
                    "audio": audioData.base64EncodedString(),
                    "text": referenceTranscript
                ]
            ]
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func synthesize(text: String) async throws -> Data {
        let request = try buildRequest(text: text)
        let (data, response) = try await session.data(for: request)
        return try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
    }
}

public struct GradiumVoiceProvider: DJVoiceProvider {
    public static let defaultBaseURL = "https://api.gradium.ai/api"
    public static let usBaseURL = "https://us.api.gradium.ai/api"
    public static let euBaseURL = "https://eu.api.gradium.ai/api"

    private let apiKey: String
    private let voiceID: String
    private let baseURL: String
    private let session: URLSession

    public init(
        apiKey: String,
        voiceID: String,
        baseURL: String = GradiumVoiceProvider.defaultBaseURL,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.voiceID = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public static func normalizedBaseURL(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            trimmed = defaultBaseURL
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return components.url
    }

    public func buildRequest(text: String) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { throw DJVoiceError.emptyText }
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        guard !voiceID.isEmpty else { throw DJVoiceError.missingModel }
        guard let root = Self.normalizedBaseURL(from: baseURL) else {
            throw DJVoiceError.invalidEndpoint
        }

        let endpointURL: URL
        if root.path.lowercased().hasSuffix("/speech/tts") {
            endpointURL = root
        } else {
            endpointURL = root.appending(path: "post/speech/tts")
        }

        let body: [String: Any] = [
            "text": trimmedText,
            "voice_id": voiceID,
            "output_format": "wav",
            "only_audio": true
        ]

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func synthesize(text: String) async throws -> Data {
        let request = try buildRequest(text: text)
        let (data, response) = try await session.data(for: request)
        return try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
    }

    public func fetchVoices(limit: Int = 50) async throws -> [GradiumVoice] {
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        guard let root = Self.normalizedBaseURL(from: baseURL) else {
            throw DJVoiceError.invalidEndpoint
        }

        var components = URLComponents(url: root.appending(path: "voices"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "skip", value: "0"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components?.url else {
            throw DJVoiceError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")

        let (data, response) = try await session.data(for: request)
        let validated = try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
        return Self.parseVoicesResponse(validated)
    }

    public static func parseVoicesResponse(_ data: Data) -> [GradiumVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rawList: [[String: Any]]
        if let array = json as? [[String: Any]] {
            rawList = array
        } else if let obj = json as? [String: Any],
                  let voices = obj["voices"] as? [[String: Any]] {
            rawList = voices
        } else {
            return []
        }

        return rawList.compactMap { item in
            let id = (item["uid"] as? String) ?? (item["voice_id"] as? String) ?? (item["id"] as? String)
            guard let id, !id.isEmpty else { return nil }
            let name = (item["name"] as? String) ?? id
            let language = item["language"] as? String
            let description = item["description"] as? String
            return GradiumVoice(id: id, name: name, language: language, description: description)
        }
    }
}

public struct InworldVoiceProvider: DJVoiceProvider {
    public static let synthesizeEndpoint = URL(string: "https://api.inworld.ai/tts/v1/voice")!
    public static let cloneEndpoint = URL(string: "https://api.inworld.ai/voices/v1/voices:clone")!
    public static let voicesEndpoint = URL(string: "https://api.inworld.ai/voices/v1/voices")!

    private let apiKey: String
    private let voiceID: String
    private let modelID: String
    private let session: URLSession

    public init(
        apiKey: String,
        voiceID: String = "Ashley",
        modelID: String = "inworld-tts-2",
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.voiceID = voiceID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    private var authorizationHeaderValue: String {
        if apiKey.lowercased().hasPrefix("basic ") {
            return apiKey
        }
        return "Basic \(apiKey)"
    }

    public func buildSynthesizeRequest(text: String) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { throw DJVoiceError.emptyText }
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        guard !voiceID.isEmpty, !modelID.isEmpty else { throw DJVoiceError.missingModel }

        let body: [String: Any] = [
            "text": trimmedText,
            "voiceId": voiceID,
            "modelId": modelID,
            "audioConfig": [
                "audioEncoding": "MP3"
            ]
        ]

        var request = URLRequest(url: Self.synthesizeEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func parseAudioContentResponse(_ data: Data) throws -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base64 = json["audioContent"] as? String,
              let decoded = Data(base64Encoded: base64),
              !decoded.isEmpty else {
            throw DJVoiceError.emptyAudioData
        }
        return decoded
    }

    public func synthesize(text: String) async throws -> Data {
        let request = try buildSynthesizeRequest(text: text)
        let (data, response) = try await session.data(for: request)
        let validated = try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
        return try Self.parseAudioContentResponse(validated)
    }

    public func buildCloneRequest(
        displayName: String,
        langCode: String,
        audioData: Data,
        description: String? = nil
    ) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        guard !audioData.isEmpty else { throw DJVoiceError.unreadableReferenceAudio }

        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLang = langCode.trimmingCharacters(in: .whitespacesAndNewlines)

        var body: [String: Any] = [
            "displayName": cleanName.isEmpty ? "Kanagawa DJ" : cleanName,
            "langCode": cleanLang.isEmpty ? "EN_US" : cleanLang,
            "audioSamples": [
                ["content": audioData.base64EncodedString()]
            ]
        ]
        if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["description"] = description.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var request = URLRequest(url: Self.cloneEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func parseCloneResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DJVoiceError.emptyAudioData
        }
        if let voiceID = json["voiceId"] as? String, !voiceID.isEmpty {
            return voiceID
        }
        if let voice = json["voice"] as? [String: Any],
           let voiceID = voice["voiceId"] as? String,
           !voiceID.isEmpty {
            return voiceID
        }
        throw DJVoiceError.emptyAudioData
    }

    public func cloneVoice(
        displayName: String,
        langCode: String,
        audioFileURL: URL,
        description: String? = nil
    ) async throws -> String {
        let didStartAccessing = audioFileURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                audioFileURL.stopAccessingSecurityScopedResource()
            }
        }
        guard let audioData = try? Data(contentsOf: audioFileURL), !audioData.isEmpty else {
            throw DJVoiceError.unreadableReferenceAudio
        }

        let request = try buildCloneRequest(
            displayName: displayName,
            langCode: langCode,
            audioData: audioData,
            description: description
        )
        let (data, response) = try await session.data(for: request)
        let validated = try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
        return try Self.parseCloneResponse(validated)
    }

    public func fetchVoices() async throws -> [InworldVoice] {
        guard !apiKey.isEmpty else { throw DJVoiceError.missingAPIKey }
        var request = URLRequest(url: Self.voicesEndpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        let validated = try OpenRouterVoiceProvider.validateAudioResponse(data: data, response: response)
        return Self.parseVoicesResponse(validated)
    }

    public static func parseVoicesResponse(_ data: Data) -> [InworldVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rawList: [[String: Any]]
        if let array = json as? [[String: Any]] {
            rawList = array
        } else if let obj = json as? [String: Any],
                  let voices = obj["voices"] as? [[String: Any]] {
            rawList = voices
        } else {
            return []
        }

        return rawList.compactMap { item in
            let id = (item["voiceId"] as? String) ?? (item["id"] as? String) ?? (item["name"] as? String)
            guard let id, !id.isEmpty else { return nil }
            let name = (item["displayName"] as? String) ?? (item["name"] as? String) ?? id
            let description = item["description"] as? String
            return InworldVoice(id: id, name: name, description: description)
        }
    }
}
