import Foundation

public enum LyricsSource: String, Codable, Sendable {
    case petitLyrics = "PetitLyrics"
    case innerTube = "YouTube Music"
    case lrclib = "LRCLIB"
}

public struct LyricsResult: Equatable, Sendable {
    public let source: LyricsSource
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String

    public init(source: LyricsSource, lines: [LyricLine], isSynced: Bool, plainText: String) {
        self.source = source
        self.lines = lines
        self.isSynced = isSynced
        self.plainText = plainText
    }
}

public actor LyricsService {
    private let petitLyrics: PetitLyricsClient
    private let lrclib: LRCLIBClient
    private let backend: any MusicBackend
    private var cache: [String: LyricsResult] = [:]

    public init(
        backend: any MusicBackend,
        petitLyrics: PetitLyricsClient = PetitLyricsClient(),
        lrclib: LRCLIBClient = LRCLIBClient()
    ) {
        self.backend = backend
        self.petitLyrics = petitLyrics
        self.lrclib = lrclib
    }

    public func lyrics(for track: Track) async -> LyricsResult? {
        if let cached = cache[track.id] {
            return cached
        }

        // 1. PetitLyrics (word-synced or line-synced)
        let petit = try? await petitLyrics.fetchLyrics(for: track)
        if let petit, petit.isSynced {
            let result = LyricsResult(
                source: .petitLyrics,
                lines: petit.lines,
                isSynced: true,
                plainText: petit.plainText
            )
            cache[track.id] = result
            return result
        }

        // 2. LRCLIB synced fallback before plain text
        let lrc = try? await lrclib.fetchLyrics(for: track)
        if let lrc, lrc.isSynced {
            let result = LyricsResult(
                source: .lrclib,
                lines: lrc.lines,
                isSynced: true,
                plainText: lrc.plainText
            )
            cache[track.id] = result
            return result
        }

        // 3. InnerTube (Musixmatch-backed plain lyrics)
        if let ytmText = try? await backend.fetchInnerTubeLyrics(videoID: track.id)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !ytmText.isEmpty {
            let lines = ytmText.components(separatedBy: .newlines).enumerated().map { idx, text in
                LyricLine(id: "ytm_\(idx)", startTime: 0, endTime: 0, text: text)
            }
            let result = LyricsResult(
                source: .innerTube,
                lines: lines,
                isSynced: false,
                plainText: ytmText
            )
            cache[track.id] = result
            return result
        }

        // 4. Plain text fallback from earlier lookups
        if let petit {
            let result = LyricsResult(
                source: .petitLyrics,
                lines: petit.lines,
                isSynced: false,
                plainText: petit.plainText
            )
            cache[track.id] = result
            return result
        }

        if let lrc {
            let result = LyricsResult(
                source: .lrclib,
                lines: lrc.lines,
                isSynced: false,
                plainText: lrc.plainText
            )
            cache[track.id] = result
            return result
        }

        return nil
    }
}
