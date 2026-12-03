import Foundation

public enum LyricsSource: String, Codable, Sendable {
    case appleMusic = "Apple Music"
    case appleMusicLyricsPlus = "Apple Music via LyricsPlus"
    case lyricsPlus = "LyricsPlus"
    case petitLyrics = "PetitLyrics"
    case innerTube = "YouTube Music"
    case lrclib = "LRCLIB"

    public var attributionText: String {
        switch self {
        case .appleMusic:
            "Lyrics from Apple Music via lrc.red"
        case .appleMusicLyricsPlus:
            "Lyrics from Apple Music via LyricsPlus"
        case .lyricsPlus, .petitLyrics, .innerTube, .lrclib:
            "Lyrics via \(rawValue)"
        }
    }
}

public struct LyricsResult: Equatable, Sendable {
    public let source: LyricsSource
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String
    public let isrc: String?

    public init(
        source: LyricsSource,
        lines: [LyricLine],
        isSynced: Bool,
        plainText: String,
        isrc: String? = nil
    ) {
        self.source = source
        self.lines = lines
        self.isSynced = isSynced
        self.plainText = plainText
        self.isrc = isrc
    }
}

public actor LyricsService {
    private let lrcRed: LRCRedClient
    private let lyricsPlus: LyricsPlusClient
    private let petitLyrics: PetitLyricsClient
    private let lrclib: LRCLIBClient
    private let backend: any MusicBackend
    private var cache: [String: LyricsResult] = [:]

    public init(
        backend: any MusicBackend,
        lrcRed: LRCRedClient = LRCRedClient(),
        lyricsPlus: LyricsPlusClient = LyricsPlusClient(),
        petitLyrics: PetitLyricsClient = PetitLyricsClient(),
        lrclib: LRCLIBClient = LRCLIBClient()
    ) {
        self.backend = backend
        self.lrcRed = lrcRed
        self.lyricsPlus = lyricsPlus
        self.petitLyrics = petitLyrics
        self.lrclib = lrclib
    }

    public func lyrics(for track: Track) async -> LyricsResult? {
        if let cached = cache[track.id] {
            return cached
        }

        // 1. lrc.red (Apple Music TTML, word/line-synced with multipart & background vocals)
        let apple = try? await lrcRed.fetchLyrics(for: track)
        let resolvedISRC = apple?.isrc
        if let apple, apple.isSynced {
            let result = LyricsResult(
                source: .appleMusic,
                lines: apple.lines,
                isSynced: true,
                plainText: apple.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        // 2. LyricsPlus fallback (Apple Music word-synced / multipart)
        let plus = try? await lyricsPlus.fetchLyrics(for: track)
        if let plus, plus.isSynced {
            let result = LyricsResult(
                source: lyricsPlusSource(for: plus.provider),
                lines: plus.lines,
                isSynced: true,
                plainText: plus.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        // 3. PetitLyrics (word-synced or line-synced)
        let petit = try? await petitLyrics.fetchLyrics(for: track)
        if let petit, petit.isSynced {
            let result = LyricsResult(
                source: .petitLyrics,
                lines: petit.lines,
                isSynced: true,
                plainText: petit.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        // 4. LRCLIB synced fallback before plain text
        let lrc = try? await lrclib.fetchLyrics(for: track)
        if let lrc, lrc.isSynced {
            let result = LyricsResult(
                source: .lrclib,
                lines: lrc.lines,
                isSynced: true,
                plainText: lrc.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        // 5. InnerTube (Musixmatch-backed plain lyrics)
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
                plainText: ytmText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        // 6. Plain text fallback from earlier lookups
        if let apple {
            let result = LyricsResult(
                source: .appleMusic,
                lines: apple.lines,
                isSynced: false,
                plainText: apple.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        if let plus {
            let result = LyricsResult(
                source: lyricsPlusSource(for: plus.provider),
                lines: plus.lines,
                isSynced: false,
                plainText: plus.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        if let petit {
            let result = LyricsResult(
                source: .petitLyrics,
                lines: petit.lines,
                isSynced: false,
                plainText: petit.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        if let lrc {
            let result = LyricsResult(
                source: .lrclib,
                lines: lrc.lines,
                isSynced: false,
                plainText: lrc.plainText,
                isrc: resolvedISRC
            )
            cache[track.id] = result
            return result
        }

        return nil
    }

    private func lyricsPlusSource(for provider: String?) -> LyricsSource {
        guard let provider else { return .appleMusicLyricsPlus }
        let isAppleBacked = provider.localizedCaseInsensitiveContains("apple")
            || provider.localizedCaseInsensitiveContains("lrc.red")
        return isAppleBacked ? .appleMusicLyricsPlus : .lyricsPlus
    }
}
