import Foundation

public enum AudioContainer: String, Hashable, Codable, Sendable {
    case webmOpus
    case fmp4AAC

    public var displayName: String {
        switch self {
        case .webmOpus: "WebM / Opus"
        case .fmp4AAC: "fMP4 / AAC"
        }
    }

    public static func detect(itag: Int, mimeType: String) -> AudioContainer? {
        switch itag {
        case 774, 251, 250, 249:
            return .webmOpus
        case 141, 140, 139:
            return .fmp4AAC
        default:
            let lower = mimeType.lowercased()
            if lower.contains("webm") || lower.contains("opus") {
                return .webmOpus
            }
            if lower.contains("mp4") || lower.contains("aac") {
                return .fmp4AAC
            }
            return nil
        }
    }
}

public struct ResolvedStream: Hashable, Codable, Sendable {
    public let trackID: String
    public let url: URL
    public let itag: Int
    public let container: AudioContainer
    public let mimeType: String
    public let bitrate: Int
    public let duration: TimeInterval?
    public let loudnessDb: Double?
    public let clientName: String
    public let userAgent: String?
    public let contentKind: TrackContentKind?
    public let expiresAt: Date

    public init(
        trackID: String,
        url: URL,
        itag: Int,
        container: AudioContainer,
        mimeType: String,
        bitrate: Int,
        duration: TimeInterval? = nil,
        loudnessDb: Double? = nil,
        clientName: String,
        userAgent: String? = nil,
        contentKind: TrackContentKind? = nil,
        expiresAt: Date
    ) {
        self.trackID = trackID
        self.url = url
        self.itag = itag
        self.container = container
        self.mimeType = mimeType
        self.bitrate = bitrate
        self.duration = duration
        self.loudnessDb = loudnessDb
        self.clientName = clientName
        self.userAgent = userAgent
        self.contentKind = contentKind
        self.expiresAt = expiresAt
    }

    public func isExpired(now: Date = Date(), safetyMargin: TimeInterval = 60) -> Bool {
        now.addingTimeInterval(safetyMargin) >= expiresAt
    }
}
