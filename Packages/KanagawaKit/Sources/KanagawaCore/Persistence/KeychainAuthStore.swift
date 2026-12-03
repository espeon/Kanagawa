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

public struct BrandAccount: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let handle: String?
    public let byline: String?
    public let avatarURL: URL?
    public let dataSyncId: String?
    public let pageId: String?
    public let isSelected: Bool

    public init(
        id: String,
        name: String,
        handle: String? = nil,
        byline: String? = nil,
        avatarURL: URL? = nil,
        dataSyncId: String? = nil,
        pageId: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.byline = byline
        self.avatarURL = avatarURL
        self.dataSyncId = dataSyncId
        self.pageId = pageId
        self.isSelected = isSelected
    }
}

public struct ImportedBrowserSession: Equatable, Sendable {
    public let cookies: [String: String]
    public let sapisid: String
    public let dataSyncId: String?

    public init(cookies: [String: String], sapisid: String, dataSyncId: String? = nil) {
        self.cookies = cookies
        self.sapisid = sapisid
        self.dataSyncId = dataSyncId
    }
}

public enum BrowserCookieImporter {
    public static func parse(_ input: String) throws -> ImportedBrowserSession {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MusicBackendError.authenticationFailed("Paste a Cookie header, Copy as cURL command, or Netscape cookies.txt export.")
        }

        var cookies: [String: String] = [:]
        var pageId: String?

        if looksLikeCURL(trimmed) {
            let unfolded = trimmed.replacingOccurrences(
                of: #"\\\r?\n"#,
                with: " ",
                options: .regularExpression
            )
            pageId = extractCURLHeader(named: "x-goog-pageid", from: unfolded)
            if let cookieHeader = extractCURLCookies(from: unfolded) {
                cookies = CookieParser.parse(cookieHeader)
            }
        } else if looksLikeNetscapeCookies(trimmed) {
            cookies = parseNetscapeCookies(trimmed)
        } else {
            let cleaned = stripCookieHeaderPrefix(trimmed)
            cookies = CookieParser.parse(cleaned)
        }

        guard !cookies.isEmpty else {
            throw MusicBackendError.authenticationFailed("Could not find any cookies in the pasted text.")
        }

        let sapisidCandidate = cookies["__Secure-3PAPISID"]
            ?? cookies["__Secure-3PSAPISID"]
            ?? cookies["SAPISID"]
            ?? cookies["__Secure-1PAPISID"]
        guard let sapisid = sapisidCandidate, !sapisid.isEmpty else {
            throw MusicBackendError.authenticationFailed(
                "Missing SAPISID or __Secure-3PAPISID cookie. Sign in to music.youtube.com in your browser and copy cookies from a music.youtube.com request."
            )
        }

        return ImportedBrowserSession(cookies: cookies, sapisid: sapisid, dataSyncId: pageId)
    }

    private static func looksLikeCURL(_ input: String) -> Bool {
        input.range(of: #"^\s*curl\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func looksLikeNetscapeCookies(_ input: String) -> Bool {
        input.split(whereSeparator: \.isNewline).contains { line in
            let s = String(line)
            if s.hasPrefix("#") { return false }
            return s.split(separator: "\t", omittingEmptySubsequences: false).count >= 7
        }
    }

    private static func parseNetscapeCookies(_ input: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in input.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 7 else { continue }
            let domain = String(cols[0]).lowercased()
            guard domain.contains("youtube.com") || domain.contains("google.com") else {
                continue
            }
            let name = String(cols[5]).trimmingCharacters(in: .whitespaces)
            let value = String(cols[6]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                result[name] = value
            }
        }
        return result
    }

    private static func stripCookieHeaderPrefix(_ input: String) -> String {
        if let range = input.range(of: #"^(?i)cookie\s*:\s*"#, options: .regularExpression) {
            return String(input[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return input
    }

    private static func extractCURLCookies(from command: String) -> String? {
        if let headerCookies = extractCURLHeader(named: "cookie", from: command), !headerCookies.isEmpty {
            return headerCookies
        }
        let tokens = tokenizeShellArguments(command)
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            if (token == "-b" || token == "--cookie"), i + 1 < tokens.count {
                return tokens[i + 1]
            }
            if token.hasPrefix("--cookie=") {
                return String(token.dropFirst("--cookie=".count))
            }
            i += 1
        }
        return nil
    }

    private static func extractCURLHeader(named targetHeader: String, from command: String) -> String? {
        let tokens = tokenizeShellArguments(command)
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            var headerString: String?
            if (token == "-H" || token == "--header"), i + 1 < tokens.count {
                headerString = tokens[i + 1]
                i += 1
            } else if token.hasPrefix("--header=") {
                headerString = String(token.dropFirst("--header=".count))
            }
            if let headerString, let colon = headerString.firstIndex(of: ":") {
                let name = headerString[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if name == targetHeader.lowercased() {
                    return headerString[headerString.index(after: colon)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            i += 1
        }
        return nil
    }

    private static func tokenizeShellArguments(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inToken = false
        var quote: Character? = nil
        var index = input.startIndex

        while index < input.endIndex {
            let ch = input[index]
            let nextIndex = input.index(after: index)

            if let activeQuote = quote {
                if activeQuote == "'" && ch == "'" {
                    quote = nil
                } else if activeQuote == "\"" && ch == "\\" && nextIndex < input.endIndex {
                    current.append(input[nextIndex])
                    index = input.index(after: nextIndex)
                    continue
                } else if activeQuote == "\"" && ch == "\"" {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "$" && nextIndex < input.endIndex && input[nextIndex] == "'" {
                inToken = true
                quote = "'"
                index = input.index(after: nextIndex)
                continue
            } else if ch == "'" || ch == "\"" {
                inToken = true
                quote = ch
            } else if ch == "\\" && nextIndex < input.endIndex {
                inToken = true
                current.append(input[nextIndex])
                index = input.index(after: nextIndex)
                continue
            } else if ch.isWhitespace {
                if inToken {
                    tokens.append(current)
                    current = ""
                    inToken = false
                }
            } else {
                inToken = true
                current.append(ch)
            }
            index = nextIndex
        }

        if inToken {
            tokens.append(current)
        }
        return tokens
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
