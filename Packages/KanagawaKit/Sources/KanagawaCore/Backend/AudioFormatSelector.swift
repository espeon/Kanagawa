import Foundation

public struct AudioFormatCandidate: Hashable, Sendable {
    public let itag: Int
    public let mimeType: String
    public let bitrate: Int
    public let audioChannels: Int
    public let url: String?

    public init(
        itag: Int,
        mimeType: String,
        bitrate: Int,
        audioChannels: Int = 2,
        url: String? = nil
    ) {
        self.itag = itag
        self.mimeType = mimeType
        self.bitrate = bitrate
        self.audioChannels = audioChannels
        self.url = url
    }
}

public enum AudioFormatSelector: Sendable {
    public static func priorityRank(for candidate: AudioFormatCandidate, preferAAC: Bool = false) -> Int {
        if preferAAC {
            switch candidate.itag {
            case 141: return 400
            case 774: return 300
            case 140: return 200
            case 251: return 100
            default: break
            }
        } else {
            switch candidate.itag {
            case 774: return 400
            case 141: return 300
            case 251: return 200
            case 140: return 100
            default: break
            }
        }

        guard let container = AudioContainer.detect(itag: candidate.itag, mimeType: candidate.mimeType) else {
            return 0
        }
        switch (container, preferAAC) {
        case (.fmp4AAC, true), (.webmOpus, false):
            return 50
        case (.webmOpus, true), (.fmp4AAC, false):
            return 25
        }
    }

    public static func selectBest(
        from candidates: [AudioFormatCandidate],
        preferAAC: Bool = false,
        requireURL: Bool = false
    ) -> AudioFormatCandidate? {
        let pool = requireURL
            ? candidates.filter { ($0.url?.isEmpty == false) }
            : candidates
        let supported = pool.filter { priorityRank(for: $0, preferAAC: preferAAC) > 0 }
        return supported.max { lhs, rhs in
            let lhsRank = priorityRank(for: lhs, preferAAC: preferAAC)
            let rhsRank = priorityRank(for: rhs, preferAAC: preferAAC)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.audioChannels != rhs.audioChannels {
                return lhs.audioChannels < rhs.audioChannels
            }
            return lhs.bitrate < rhs.bitrate
        }
    }
}
