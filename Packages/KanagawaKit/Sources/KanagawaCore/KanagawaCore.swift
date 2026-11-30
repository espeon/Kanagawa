import SwiftyTube

public enum KanagawaCore {
    public static let version = "0.1.0"

    public static func resolvePlayerTitle(videoID: String) async throws -> String? {
        let client = InnerTubeClient(config: .music)
        let response: PlayerResponse = try await client.playerResponse(videoId: videoID)
        return response.videoDetails?.title
    }
}
