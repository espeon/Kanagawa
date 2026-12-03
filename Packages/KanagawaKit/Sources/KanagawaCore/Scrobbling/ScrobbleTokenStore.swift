import Foundation
@preconcurrency import SwiftyTube

public actor ScrobbleTokenStore {
    private let secureStore: SecureStore
    private let accountKey: String

    public init(
        service: String = "vg.nat.Kanagawa.scrobble",
        accountKey: String = "listenbrainz-token"
    ) {
        self.secureStore = SecureStore(service: service)
        self.accountKey = accountKey
    }

    public func loadToken() -> String? {
        guard let data = try? secureStore.load(for: accountKey),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    public func saveToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try clearToken()
            return
        }
        try secureStore.save(Data(trimmed.utf8), for: accountKey)
    }

    public func clearToken() throws {
        try secureStore.delete(for: accountKey)
    }
}
