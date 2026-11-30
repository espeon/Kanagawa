import Foundation
@preconcurrency import SwiftyTube
#if canImport(WebKit)
import WebKit
#endif

public struct AccountProfile: Sendable, Hashable, Codable {
    public let name: String
    public let email: String?
    public let channelHandle: String?
    public let avatarURL: URL?

    public init(
        name: String,
        email: String? = nil,
        channelHandle: String? = nil,
        avatarURL: URL? = nil
    ) {
        self.name = name
        self.email = email
        self.channelHandle = channelHandle
        self.avatarURL = avatarURL
    }
}

public struct SessionAuthState: Sendable, Hashable, Codable {
    public var cookies: [String: String]
    public var sapisid: String?
    public var visitorData: String?
    public var dataSyncId: String?

    public var isSignedIn: Bool {
        !cookies.isEmpty && (sapisid?.isEmpty == false)
    }

    public init(
        cookies: [String: String] = [:],
        sapisid: String? = nil,
        visitorData: String? = nil,
        dataSyncId: String? = nil
    ) {
        self.cookies = cookies
        self.sapisid = sapisid
        self.visitorData = visitorData
        self.dataSyncId = dataSyncId
    }
}

public actor KeychainAuthStore: AuthStateProvider {
    private let secureStore: SecureStore
    private let accountKey: String
    private var cachedState: SessionAuthState?

    public init(
        service: String = "vg.nat.Kanagawa.auth",
        accountKey: String = "session"
    ) {
        self.secureStore = SecureStore(service: service)
        self.accountKey = accountKey
    }

    public func currentState() -> SessionAuthState {
        if let cachedState {
            return cachedState
        }
        guard let data = try? secureStore.load(for: accountKey),
              let decoded = try? JSONDecoder().decode(SessionAuthState.self, from: data) else {
            return SessionAuthState()
        }
        cachedState = decoded
        return decoded
    }

    public func save(_ state: SessionAuthState) throws {
        let data = try JSONEncoder().encode(state)
        try secureStore.save(data, for: accountKey)
        cachedState = state
    }

    public func clear() throws {
        try secureStore.delete(for: accountKey)
        cachedState = SessionAuthState()
    }

    public func cookies() async -> [String: String] {
        currentState().cookies
    }

    public func sapisid() async -> String? {
        currentState().sapisid
    }

    public func visitorData() async -> String? {
        currentState().visitorData
    }

    public func dataSyncId() async -> String? {
        currentState().dataSyncId
    }
}

#if canImport(WebKit)
@MainActor
public enum WebViewAuthBridge {
    public static let desktopSafariUserAgent = LoginWebviewHarvest.userAgent

    public static func collectSession(
        from webView: WKWebView,
        maxAttempts: Int = 25,
        shouldContinue: (() -> Bool)? = nil
    ) async -> (cookies: [String: String], sapisid: String)? {
        await LoginWebviewHarvest.collectSession(
            from: webView,
            maxAttempts: maxAttempts,
            shouldContinue: shouldContinue
        )
    }
}
#endif
