import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum DJAgentError: Error, LocalizedError, Sendable, Equatable {
    case invalidEndpoint
    case missingModel
    case missingAPIKey
    case unauthorized
    case httpStatus(Int, String?)
    case invalidResponse
    case noValidTracksSelected

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "DJ API URL is invalid."
        case .missingModel:
            "Enter a model ID in DJ settings."
        case .missingAPIKey:
            "Enter an API key in DJ settings."
        case .unauthorized:
            "DJ LLM API rejected the API key."
        case let .httpStatus(code, detail):
            if let detail, !detail.isEmpty {
                "DJ LLM HTTP \(code): \(detail)"
            } else {
                "DJ LLM HTTP \(code)."
            }
        case .invalidResponse:
            "DJ LLM returned an unexpected response."
        case .noValidTracksSelected:
            "DJ did not select any valid tracks from the available candidates."
        }
    }
}

public struct DJExtractedToolCall: Equatable, Sendable {
    public let id: String
    public let name: String
    public let argumentsJSON: String

    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }
}

public struct DJAgent: Sendable {
    public static let knownToolNames: Set<String> = [
        "search_songs",
        "search_playlists",
        "get_collection_tracks",
        "get_radio_from_track",
        "get_home_feed",
        "get_recent_history",
        "replace_upcoming",
        "insert_next",
        "append_tracks",
        "remove_tracks",
        "skip_to_next",
        "set_direction"
    ]

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func filterValidSetPlan(_ plan: DJSetPlan, validIDs: Set<String>) -> DJSetPlan {
        var seen = Set<String>()
        let filtered = plan.trackIDs.filter { id in
            guard validIDs.contains(id), !seen.contains(id) else { return false }
            seen.insert(id)
            return true
        }
        return DJSetPlan(
            theme: plan.theme,
            trackIDs: Array(filtered.prefix(12)),
            introScript: plan.introScript
        )
    }

    public static func chatHistoryPayloads(
        from history: [DJChatMessage],
        limit: Int = 12
    ) -> [[String: String]] {
        history
            .filter { $0.role != .receipt }
            .suffix(max(0, limit))
            .map { msg in
                [
                    "role": msg.role.rawValue,
                    "content": msg.text
                ]
            }
    }

    public static func formatTrackDuration(_ duration: TimeInterval?) -> String? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        let totalSeconds = Int(duration.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static let voiceWritingRules = """
    - Voice style: Talk like a natural human radio host, matching the energy of the music and any listener directions below. Keep copy short, specific, and grounded in the actual artist, guitar or synth texture, or tempo shift.
    - No AI clichés or overwrought phrasing: NEVER use em dashes or double hyphens; use commas, periods, or short separate sentences instead. Avoid negative parallelism ("not X, it's Y", "less X, more Y"), stacked three-adjective lists ("hazy, wistful, and restless"), purple prose ("tapestry", "soundscape", "sonic journey", "alchemy", "warm hug", "soft static", "drift through"), and assistant filler ("Here's a...", "Got it!", "I've queued...", "Enjoy!").
    """

    public static func formatHostDirections(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return """
        Listener directions for how you should act and speak (follow these unless they conflict with track-ID safety rules):
        \(trimmed)
        """
    }

    public static func deClaudeText(_ raw: String) -> String {
        var text = stripLeakedToolMarkup(from: raw)
        text = text.replacingOccurrences(of: " — ", with: ", ")
        text = text.replacingOccurrences(of: "—", with: ", ")
        text = text.replacingOccurrences(of: " – ", with: ", ")
        text = text.replacingOccurrences(of: " -- ", with: ", ")
        text = text.replacingOccurrences(of: " ,", with: ",")
        return text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func sanitizeIntroScript(_ raw: String, maxLength: Int = 320) -> String {
        let collapsed = deClaudeText(raw)

        guard collapsed.count > maxLength, maxLength > 20 else {
            return collapsed
        }

        let cutoff = collapsed.index(collapsed.startIndex, offsetBy: maxLength)
        let prefix = collapsed[..<cutoff]
        if let sentenceEnd = prefix.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let candidate = String(collapsed[...sentenceEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= maxLength / 3 {
                return candidate
            }
        }
        if let space = prefix.lastIndex(of: " ") {
            return String(collapsed[..<space]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return String(prefix) + "…"
    }

    private static func stripReasoningBlocks(from content: String) -> String {
        let patterns = [
            #"<think>[\s\S]*?(?:</think>|$)"#,
            #"<thought>[\s\S]*?(?:</thought>|$)"#,
            #"<reasoning>[\s\S]*?(?:</reasoning>|$)"#
        ]
        var result = content
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        return result
    }

    private static func parseJSONObject(from content: String) -> [String: Any]? {
        var cleaned = stripReasoningBlocks(from: content).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if let closingRange = cleaned.range(of: "```", options: .backwards) {
                cleaned = String(cleaned[..<closingRange.lowerBound])
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let data = cleaned.data(using: .utf8),
           let direct = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return direct
        }
        if let start = cleaned.firstIndex(of: "{"),
           let end = cleaned.lastIndex(of: "}"),
           start < end,
           let slicedData = String(cleaned[start...end]).data(using: .utf8),
           let sliced = try? JSONSerialization.jsonObject(with: slicedData) as? [String: Any] {
            return sliced
        }
        return nil
    }

    public static func parseSetPlanResponse(_ content: String, validIDs: Set<String>) throws -> DJSetPlan {
        guard let jsonObj = parseJSONObject(from: content) else {
            throw DJAgentError.invalidResponse
        }

        let theme = (jsonObj["theme"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawIDs = jsonObj["track_ids"] as? [String] ?? []
        let intro = sanitizeIntroScript(jsonObj["intro_script"] as? String ?? "")

        let rawPlan = DJSetPlan(
            theme: (theme?.isEmpty == false ? theme! : "Curated Mix"),
            trackIDs: rawIDs,
            introScript: intro
        )
        let filtered = filterValidSetPlan(rawPlan, validIDs: validIDs)
        guard !filtered.trackIDs.isEmpty else {
            throw DJAgentError.noValidTracksSelected
        }
        return filtered
    }

    public static func parseSeedStrategyResponse(
        _ content: String,
        validChipParams: Set<String>,
        validTrackIDs: Set<String>,
        validPlaylistIDs: Set<String> = [],
        validAlbumIDs: Set<String> = []
    ) -> DJSeedStrategy? {
        guard let jsonObj = parseJSONObject(from: content),
              let rawStrategy = (jsonObj["strategy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }

        let label = ((jsonObj["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 }

        switch rawStrategy {
        case "home_playlist":
            guard let browseID = (jsonObj["browse_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  validPlaylistIDs.contains(browseID) else {
                return nil
            }
            return .homePlaylist(browseID: browseID, label: label ?? "For You Mix")
        case "home_album":
            guard let browseID = (jsonObj["browse_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  validAlbumIDs.contains(browseID) else {
                return nil
            }
            return .homeAlbum(browseID: browseID, label: label ?? "Album For You")
        case "personalized_home":
            return .personalizedHome(label: label ?? "For You")
        case "mood_chip":
            guard let params = (jsonObj["params"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  validChipParams.contains(params) else {
                return nil
            }
            return .moodChip(params: params, label: label ?? "Mood Mix")
        case "track_radio":
            guard let trackID = (jsonObj["track_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  validTrackIDs.contains(trackID) else {
                return nil
            }
            return .trackRadio(trackID: trackID, label: label ?? "Track Radio")
        case "search":
            guard let query = (jsonObj["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !query.isEmpty else {
                return nil
            }
            return .search(query: query, label: label ?? query)
        case "liked_rediscovery":
            return .likedRediscovery(label: label ?? "Liked Rediscovery")
        case "recent_mix":
            return .recentMix(label: label ?? "Recent Rotation")
        default:
            return nil
        }
    }

    public func chooseSeedStrategy(
        recentTracks: [Track],
        likedTracks: [Track],
        moodChips: [BrowseMoodChip],
        homePlaylists: [DJHomePlaylistSeed] = [],
        homeAlbums: [DJHomeAlbumSeed] = [],
        hasPersonalizedHomeTracks: Bool = false,
        direction: DJDirection,
        recentThemes: [String],
        currentTheme: String = "",
        recentArtists: [String] = [],
        recentSeeds: [String] = [],
        isContinuation: Bool = false,
        sessionFeedback: DJSessionFeedback = DJSessionFeedback(),
        tasteProfile: DJTasteProfile = DJTasteProfile(),
        nowPlaying: Track?,
        customDirections: String = "",
        endpoint: String,
        model: String,
        apiKey: String
    ) async throws -> DJSeedStrategy? {
        let validChipParams = Set(moodChips.compactMap(\.params))
        let validPlaylistIDs = Set(homePlaylists.map(\.id))
        let validAlbumIDs = Set(homeAlbums.map(\.id))
        var validTrackIDs = Set(recentTracks.map(\.id))
        validTrackIDs.formUnion(likedTracks.map(\.id))
        if let nowPlaying {
            validTrackIDs.insert(nowPlaying.id)
        }

        let recentLines = recentTracks.prefix(10).map { "- \($0.id): \($0.title) — \($0.artist)" }.joined(separator: "\n")
        let likedLines = likedTracks.prefix(10).map { "- \($0.id): \($0.title) — \($0.artist)" }.joined(separator: "\n")
        let playlistLines = homePlaylists.prefix(12).map { "- browse_id=\($0.id) | \($0.title) [shelf: \($0.shelfTitle)]" }.joined(separator: "\n")
        let albumLines = homeAlbums.prefix(12).map { "- browse_id=\($0.id) | \($0.title) — \($0.artist) [shelf: \($0.shelfTitle)]" }.joined(separator: "\n")
        let chipLines: String = if !direction.isEmpty {
            moodChips.compactMap { chip -> String? in
                guard let params = chip.params, !params.isEmpty else { return nil }
                return "- params=\(params) | \(chip.title)"
            }.prefix(12).joined(separator: "\n")
        } else {
            "(omitted, stick to personalized For You seeds)"
        }

        var context: [String] = []
        let hour = Calendar.current.component(.hour, from: Date())
        context.append("Local hour: \(hour):00")
        if let nowPlaying {
            context.append("Now playing: \(nowPlaying.id) | \(nowPlaying.title) — \(nowPlaying.artist)")
        }
        if !direction.isEmpty {
            context.append(
                "Active user direction: vibe='\(direction.vibe)', energy='\(direction.energy)', avoid_artists=\(direction.avoidArtists), notes='\(direction.notes)'"
            )
        }
        if isContinuation {
            if !currentTheme.isEmpty {
                context.append("Current set theme: \(currentTheme)")
            }
            if !recentThemes.isEmpty {
                context.append("Recent set themes: \(recentThemes.joined(separator: "; "))")
            }
        } else if !recentThemes.isEmpty {
            context.append("Recent set themes (pick a fresh angle): \(recentThemes.joined(separator: "; "))")
        }
        if hasPersonalizedHomeTracks {
            context.append("Personalized Home tracks (Quick picks / Listen again / Forgotten favorites): available")
        }
        if let tasteSummary = tasteProfile.promptSummary() {
            context.append(tasteSummary)
        }
        if let feedbackSummary = sessionFeedback.promptSummary() {
            context.append(feedbackSummary)
        }
        if !recentArtists.isEmpty {
            context.append("Recently overplayed artists to rotate away from unless user requested them: \(recentArtists.prefix(12).joined(separator: ", "))")
        }
        if !recentSeeds.isEmpty {
            context.append("Recently used seed angles/mixes (prefer a different mix, album, or track radio): \(recentSeeds.prefix(8).joined(separator: ", "))")
        }

        let systemPrompt = """
        You are Kanagawa DJ choosing the musical angle for the next 5-12 track set.
        Return ONLY raw valid JSON (no markdown fences) picking ONE strategy:
        - {"strategy":"home_playlist","browse_id":"<exact browse_id from For You Mixes & Playlists>","label":"<short vibe>"}
        - {"strategy":"home_album","browse_id":"<exact browse_id from Albums For You>","label":"<short vibe>"}
        - {"strategy":"personalized_home","label":"<short vibe>"}
        - {"strategy":"track_radio","track_id":"<exact track id from list>","label":"<short vibe>"}
        - {"strategy":"liked_rediscovery","label":"<short vibe>"}
        - {"strategy":"recent_mix","label":"<short vibe>"}
        - {"strategy":"mood_chip","params":"<exact params from list>","label":"<short vibe>"}
        - {"strategy":"search","query":"<2-5 word music search>","label":"<short vibe>"}

        Rules:
        - When continuing an active set (Current set theme is present and no overriding Active user direction), choose ONE of two natural radio moves: (a) continue the current theme/vibe (for example "track_radio" from Now playing, or a closely matching For You mix/album), OR (b) pivot gently to an adjacent mood/genre that shares energy, instrumentation, or vibe with the current set (e.g. metal -> hard rock/post-metal, indie rock -> dream pop).
        - Avoid jarring genre whiplash (e.g. metal -> upbeat pop/Christmas) unless explicitly requested in Active user direction.
        - If Active user direction is empty and not continuing an active set, strongly favor Supermixes, personalized Home/For You mixes ("home_playlist" such as Supermix / My Mixes / Discover Mix / Personalized playlists, or "personalized_home" for a Supermix + For You blend with light discovery), alongside "track_radio" from Recent/Liked, "liked_rediscovery", and "recent_mix" (use "home_album" only sparingly since sets blend across many albums). Stay grounded in the listener's real taste profile above and avoid picking safe/generic mainstream playlists or unrelated genres. Rotate away from Recently used seed angles/mixes and Recently overplayed artists instead of repeating the exact same set. Do NOT use "search" or "mood_chip" without an explicit user direction, and never pick generic mainstream/chart/global/holiday music.
        - Honor active user direction first (use "search" or "mood_chip" when the user explicitly asked for a specific genre/era/artist/mood).
        - Only use exact browse_id from For You lists, exact params from Mood Chips, or exact track_id from Recent/Liked/Now Playing.
        - Steer away from the style, energy, or artists of quick-skipped or disliked tracks in this session, and lean toward the feel of tracks liked in this session.
        - Never seed from covers, remixes, mashups, karaoke, UGC, music videos, or AI-generated / Suno-style slop; stick to authentic artists and official releases.
        """
        let fullStrategyPrompt = [systemPrompt, Self.formatHostDirections(customDirections)]
            .compactMap { $0 }
            .joined(separator: "\n\n")

        let userPrompt = """
        \(context.joined(separator: "\n"))

        For You Mixes & Playlists:
        \(playlistLines.isEmpty ? "(none)" : playlistLines)

        Albums For You:
        \(albumLines.isEmpty ? "(none)" : albumLines)

        Mood Chips:
        \(chipLines.isEmpty ? "(none)" : chipLines)

        Recent Plays:
        \(recentLines.isEmpty ? "(none)" : recentLines)

        Liked Songs:
        \(likedLines.isEmpty ? "(none)" : likedLines)
        """

        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
           Self.usesAppleIntelligence(endpoint: endpoint, apiKey: apiKey) {
            return try await Self.recommendSeedStrategyWithAppleIntelligence(
                instructions: fullStrategyPrompt,
                prompt: userPrompt,
                validChipParams: validChipParams,
                validTrackIDs: validTrackIDs,
                validPlaylistIDs: validPlaylistIDs,
                validAlbumIDs: validAlbumIDs
            )
        }
        #endif

        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.7,
            "messages": [
                ["role": "system", "content": fullStrategyPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        let root = try await sendChatCompletion(
            payload: payload,
            endpoint: endpoint,
            model: model,
            apiKey: apiKey,
            operation: "chooseSeedStrategy"
        )
        guard let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            AppLogStore.shared.log(
                "LLM chooseSeedStrategy returned missing message content (finish_reason=\(((root["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String) ?? "unknown"))",
                level: .warning,
                category: "DJ"
            )
            return nil
        }
        return Self.parseSeedStrategyResponse(
            content,
            validChipParams: validChipParams,
            validTrackIDs: validTrackIDs,
            validPlaylistIDs: validPlaylistIDs,
            validAlbumIDs: validAlbumIDs
        )
    }

    public func planSet(
        candidates: [Track],
        candidateSources: [String: String],
        candidateFeatures: [String: TrackAudioFeatures] = [:],
        direction: DJDirection,
        recentThemes: [String],
        currentTheme: String = "",
        recentArtists: [String] = [],
        isContinuation: Bool = false,
        sessionFeedback: DJSessionFeedback = DJSessionFeedback(),
        tasteProfile: DJTasteProfile = DJTasteProfile(),
        candidateLimit requestedCandidateLimit: Int = 60,
        nowPlaying: Track?,
        customDirections: String = "",
        endpoint: String,
        model: String,
        apiKey: String
    ) async throws -> DJSetPlan {
        guard !candidates.isEmpty else {
            throw DJAgentError.noValidTracksSelected
        }

        let clampedLimit = min(max(12, requestedCandidateLimit), 80)
        let useAppleIntelligence: Bool
        let candidateLimit: Int
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
           Self.usesAppleIntelligence(endpoint: endpoint, apiKey: apiKey) {
            useAppleIntelligence = true
            candidateLimit = Self.isAppleIntelligenceUsingOnDeviceOnly ? min(20, clampedLimit) : clampedLimit
        } else {
            useAppleIntelligence = false
            candidateLimit = clampedLimit
        }
        #else
        useAppleIntelligence = false
        candidateLimit = clampedLimit
        #endif

        let validIDs = Set(candidates.prefix(candidateLimit).map(\.id))
        let candidateLines = candidates.prefix(candidateLimit).map { track -> String in
            let source = candidateSources[track.id] ?? "pool"
            let albumPart = track.album.map { " | album: \($0)" } ?? ""
            let durationPart = Self.formatTrackDuration(track.duration).map { " | duration: \($0)" } ?? ""
            var audioPart = ""
            if let f = candidateFeatures[track.id] {
                var tags: [String] = []
                if f.bpm > 0 && f.beatConfidence >= 0.25 {
                    tags.append("\(Int(f.bpm.rounded())) BPM")
                }
                if let key = f.key {
                    tags.append(key.camelotCode)
                }
                let energyLabel = f.energy < 0.35 ? "low energy" : (f.energy >= 0.68 ? "high energy" : "mid energy")
                tags.append(energyLabel)
                if !tags.isEmpty {
                    audioPart = " | \(tags.joined(separator: " · "))"
                }
            }
            return "- id: \(track.id) | title: \(track.title) | artist: \(track.artist)\(albumPart)\(durationPart)\(audioPart) | source: \(source)"
        }.joined(separator: "\n")

        var contextLines: [String] = []
        let hour = Calendar.current.component(.hour, from: Date())
        contextLines.append("Local hour: \(hour):00")
        if let nowPlaying {
            contextLines.append("Currently playing: \(nowPlaying.title) — \(nowPlaying.artist)")
        }
        if !direction.isEmpty {
            contextLines.append(
                "Active user direction: vibe='\(direction.vibe)', energy='\(direction.energy)', avoid_artists=\(direction.avoidArtists), notes='\(direction.notes)'"
            )
        }
        if isContinuation {
            if !currentTheme.isEmpty {
                contextLines.append("Current set theme: \(currentTheme)")
            }
            contextLines.append(
                "Transition mode: seamless continuation from the current set, either staying in the current theme/vibe or shifting gently to a closely related adjacent style (no abrupt genre whiplash like metal to pop/holiday)."
            )
            if !recentThemes.isEmpty {
                contextLines.append("Recent set themes: \(recentThemes.joined(separator: "; "))")
            }
        } else if !recentThemes.isEmpty {
            contextLines.append("Recent set themes (avoid repeating): \(recentThemes.joined(separator: "; "))")
        }
        if let tasteSummary = tasteProfile.promptSummary() {
            contextLines.append(tasteSummary)
        }
        if let feedbackSummary = sessionFeedback.promptSummary() {
            contextLines.append(feedbackSummary)
        }
        if !recentArtists.isEmpty {
            contextLines.append("Recently rotated artists (prioritize fresh artists first unless user requested them): \(recentArtists.prefix(12).joined(separator: ", "))")
        }

        let systemPrompt = """
        You are Kanagawa DJ, a music curator and radio host.
        Pick a cohesive set of 5 to 12 tracks from the provided candidate list (choose the set length that fits the vibe and track durations, e.g. 5-7 for longer tracks or quick vibe shifts, 8-12 for shorter tracks or deeper stretches) and write a short, natural 1-2 sentence DJ intro script.
        Return ONLY raw valid JSON (no markdown fences, no commentary) matching:
        {"theme": "...", "track_ids": ["id1", "id2", "id3", "id4", "id5"], "intro_script": "..."}

        Rules:
        - Every ID in "track_ids" MUST match an exact "id:" from the candidate list. Never invent IDs.
        - Avoid any artist listed in avoid_artists.
        - Steer away from the style/energy/artists of session quick-skips and dislikes, and lean toward the feel of session likes.
        - Check track durations: avoid marathon tracks (over ~12-15 minutes, such as 30-60 minute ambient pieces, full-album uploads, or long DJ mixes) unless the user explicitly asks for long-form tracks.
        - When Transition mode is continuation, keep the set either on the current theme/vibe or a smooth adjacent pivot (never jarring genre whiplash like metal -> pop/holiday) unless Active user direction explicitly asks for a sudden change.
        - Stay grounded in the listener's actual taste profile above (their most-played artists, saved library artists, liked songs, personalized For You/Supermix/Quick picks/Listen again candidates, and `source: radio:...` from those tracks). Do NOT default to canonical or safe mainstream hits of a broad genre (for example famous indie/rock/pop anthems) unless they genuinely match the listener's demonstrated taste or were explicitly requested.
        - Prefer `source: personalized:...`, `source: for-you:...`, `source: mix:...`, `source: commute:...`, `source: liked:...`, and `source: recent:...` candidates as the backbone of the set. Keep `source: try-new:...` discovery light: at most 0-1 (rarely 2) tracks per set, and only when it closely matches the listener's taste.
        - Aim for strong artist and album variety across the set: spread across distinct artists and records first (at most 1 track per album and 1-2 tracks per artist unless the user asked for a specific artist/album), and avoid repeating Recently rotated artists when strong alternatives exist unless the user specifically asked for them.
        - Shape a natural energy arc that fits the music and listener directions instead of jumping erratically between unrelated intensities.
        - Skip covers, remixes, mashups, karaoke, tribute versions, UGC/unofficial reuploads, "slowed + reverb" / "sped up" / "nightcore" / "type beat" / "1 hour" edits, and AI-generated / Suno-style slop unless the user explicitly asked for them. Avoid obviously fake, gimmicky, or SEO-stuffed artist names and prefer authentic artists and official album/single releases.
        - Keep intro_script crisp and natural (1-2 sentences max, under 25 words): always anchor to the incoming track/vibe you are introducing (never a post-mortem on the track that just ended), and never recite full tracklists or read every song title aloud. You may optionally use inline expression tags like [chuckle] sparingly.
        \(Self.voiceWritingRules)
        """
        let fullPlanPrompt = [systemPrompt, Self.formatHostDirections(customDirections)]
            .compactMap { $0 }
            .joined(separator: "\n\n")

        let userPrompt = """
        \(contextLines.joined(separator: "\n"))

        Candidates:
        \(candidateLines)
        """

        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *), useAppleIntelligence {
            return try await Self.planSetWithAppleIntelligence(
                instructions: fullPlanPrompt,
                prompt: userPrompt,
                validIDs: validIDs
            )
        }
        #endif

        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.7,
            "messages": [
                ["role": "system", "content": fullPlanPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        let root = try await sendChatCompletion(
            payload: payload,
            endpoint: endpoint,
            model: model,
            apiKey: apiKey,
            operation: "planSet"
        )
        guard let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            AppLogStore.shared.log(
                "LLM planSet returned missing message content (finish_reason=\(((root["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String) ?? "unknown"))",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.invalidResponse
        }
        return try Self.parseSetPlanResponse(content, validIDs: validIDs)
    }

    public func planInterlude(
        previousTrack: Track?,
        upcomingTrack: Track,
        nextAfterThat: Track?,
        theme: String,
        direction: DJDirection,
        customDirections: String = "",
        endpoint: String,
        model: String,
        apiKey: String
    ) async throws -> String {
        var context: [String] = []
        if !theme.isEmpty {
            context.append("Current set theme: \(theme)")
        }
        if let previousTrack {
            context.append("Just wrapped up: \(previousTrack.title) by \(previousTrack.artist)")
        }
        context.append("Coming up right now: \(upcomingTrack.title) by \(upcomingTrack.artist)")
        if let nextAfterThat {
            context.append("And after that: \(nextAfterThat.title) by \(nextAfterThat.artist)")
        }
        if !direction.isEmpty {
            context.append("Active vibe direction: vibe='\(direction.vibe)', energy='\(direction.energy)', notes='\(direction.notes)'")
        }

        let systemPrompt = """
        You are Kanagawa DJ doing an optional mid-set radio break between songs.
        Decide based on the music and set vibe whether speaking actually improves the moment:
        - If the flow works better uninterrupted (for example ambient, instrumental, focus/study, deep club flow, or nothing meaningful to add), reply with ONLY: SKIP
        - Otherwise return ONLY the spoken line (plain text, no quotes, no markdown): brief (1-2 short sentences, under 25 words), anchored to the incoming track/vibe being introduced (never a post-mortem on the track that just ended).
        \(Self.voiceWritingRules)
        """
        let fullInterludePrompt = [systemPrompt, Self.formatHostDirections(customDirections)]
            .compactMap { $0 }
            .joined(separator: "\n\n")

        let userPrompt = context.joined(separator: "\n")
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
           Self.usesAppleIntelligence(endpoint: endpoint, apiKey: apiKey) {
            return try await Self.planInterludeWithAppleIntelligence(
                instructions: fullInterludePrompt,
                prompt: userPrompt
            )
        }
        #endif

        let payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.8,
            "messages": [
                ["role": "system", "content": fullInterludePrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        let root = try await sendChatCompletion(
            payload: payload,
            endpoint: endpoint,
            model: model,
            apiKey: apiKey,
            operation: "planInterlude"
        )
        guard let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            AppLogStore.shared.log(
                "LLM planInterlude returned missing message content (finish_reason=\(((root["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String) ?? "unknown"))",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.invalidResponse
        }
        return Self.parseInterludeResponse(content) ?? ""
    }

    public static func parseInterludeResponse(_ content: String) -> String? {
        let stripped = content
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'[]().,!"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = stripped.lowercased()
        if lower.isEmpty || ["skip", "none", "silent", "silence", "no", "pass"].contains(lower) {
            return nil
        }
        let sanitized = sanitizeIntroScript(content, maxLength: 220)
        return sanitized.isEmpty ? nil : sanitized
    }

    public func chat(
        userMessage: String,
        history: [DJChatMessage],
        liveStateSummary: String,
        customDirections: String = "",
        endpoint: String,
        model: String,
        apiKey: String,
        executeTool: @escaping @Sendable (String, DJToolArguments) async -> String
    ) async throws -> (reply: String, actions: [String]) {
        let systemPrompt = """
        You are Kanagawa DJ, an interactive music DJ and curator controlling the user's playback queue.
        Use the provided tools to discover tracks, inspect history/home feed, modify the upcoming queue, or persist long-term direction.

        Rules:
        - NEVER invent track IDs. Only pass track_ids returned by a tool call or listed in the current live queue state.
        - When the user asks to change the music, call the relevant discovery tool(s) first if you need fresh tracks, then call a queue mutation tool (replace_upcoming, insert_next, append_tracks, remove_tracks, or skip_to_next).
        - When the user states an ongoing preference ("no vocals", "avoid X", "keep it upbeat"), call set_direction so future auto-planned sets remember it.
        - Strictly avoid covers, remixes, karaoke, tribute versions, generic global chart/holiday hits, UGC, music-video rips, unofficial edits ("slowed", "sped up", "nightcore", "type beat"), and AI-generated / Suno-style slop or obviously fake/gimmicky artist names (unless explicitly requested by the user); favor official studio releases by real artists.
        - Check track durations in tool results and avoid marathon tracks (over ~12-15 minutes) unless the user explicitly asks for them.
        - For genre/scene/era requests (e.g. "new UKG", "90s shoegaze"), use search_songs or search_playlists + get_collection_tracks to pull real tracks; also use get_collection_tracks to inspect albums or mixes returned by get_home_feed.
        - Keep your final reply crisp and conversational (1-2 brief sentences, under 30 words). Mention the incoming vibe or a couple of artists naturally rather than listing every track title; fold counts cleanly (e.g. "Swapped in 6 fresher tracks.").
        \(Self.voiceWritingRules)

        Live Playback State:
        \(liveStateSummary)
        """
        let fullChatPrompt = [systemPrompt, Self.formatHostDirections(customDirections)]
            .compactMap { $0 }
            .joined(separator: "\n\n")

        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
           Self.usesAppleIntelligence(endpoint: endpoint, apiKey: apiKey) {
            return try await Self.chatWithAppleIntelligence(
                instructions: fullChatPrompt,
                history: history,
                userMessage: userMessage,
                executeTool: executeTool
            )
        }
        #endif

        var messages: [[String: Any]] = [
            ["role": "system", "content": fullChatPrompt]
        ]
        for payload in Self.chatHistoryPayloads(from: history) {
            messages.append(payload)
        }
        messages.append([
            "role": "user",
            "content": userMessage
        ])

        var collectedActions: [String] = []
        var didRunTools = false
        let maxRounds = 8

        for round in 0..<maxRounds {
            if round == maxRounds - 2 && didRunTools && collectedActions.isEmpty {
                messages.append([
                    "role": "user",
                    "content": "This is your final tool round. Stop searching and immediately apply the queue change now (call replace_upcoming, insert_next, or append_tracks) using the track IDs you already found."
                ])
            } else if round == maxRounds - 1 && didRunTools {
                messages.append([
                    "role": "user",
                    "content": "No more tool calls are available. Reply in 1-2 brief sentences naming the vibe or artists rather than listing every track."
                ])
            }

            var payload: [String: Any] = [
                "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
                "temperature": 0.5,
                "messages": messages
            ]
            if round < maxRounds - 1 {
                payload["tools"] = Self.makeToolSchemas()
                payload["tool_choice"] = "auto"
            }

            let root = try await sendChatCompletion(
                payload: payload,
                endpoint: endpoint,
                model: model,
                apiKey: apiKey,
                operation: "chat_round_\(round)"
            )
            guard let choices = root["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any] else {
                AppLogStore.shared.log(
                    "LLM chat_round_\(round) returned invalid choices/message structure",
                    level: .warning,
                    category: "DJ"
                )
                throw DJAgentError.invalidResponse
            }

            var nativeCalls: [DJExtractedToolCall] = []
            if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                for (index, call) in toolCalls.enumerated() {
                    let callID = (call["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "call_\(round)_\(index)"
                    let function = call["function"] as? [String: Any]
                    let name = ((function?["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let argsJSON = Self.normalizeToolArgumentsJSON(
                        function?["arguments"] ?? function?["args"] ?? function?["parameters"]
                    )
                    if !name.isEmpty {
                        nativeCalls.append(DJExtractedToolCall(id: callID, name: name, argumentsJSON: argsJSON))
                    }
                }
            }

            let rawContent = message["content"] as? String ?? ""
            let inlineCalls = nativeCalls.isEmpty && round < maxRounds - 1
                ? Self.extractInlineToolCalls(from: rawContent)
                : []
            let activeCalls = nativeCalls.isEmpty ? inlineCalls : nativeCalls

            if !activeCalls.isEmpty, round < maxRounds - 1 {
                didRunTools = true
                if !nativeCalls.isEmpty {
                    messages.append(message)

                    for call in activeCalls {
                        let toolResult = await executeTool(call.name, DJToolArguments(rawJSON: call.argumentsJSON))
                        AppLogStore.shared.log(
                            "DJ tool \(call.name)(\(call.argumentsJSON.prefix(120))) -> \(toolResult.prefix(160))",
                            level: .debug,
                            category: "DJ"
                        )

                        if let summary = Self.actionSummary(forTool: call.name, result: toolResult) {
                            collectedActions.append(summary)
                        }

                        messages.append([
                            "role": "tool",
                            "tool_call_id": call.id,
                            "content": toolResult
                        ])
                    }
                } else {
                    messages.append([
                        "role": "assistant",
                        "content": rawContent
                    ])

                    var resultLines: [String] = []
                    for call in activeCalls {
                        let toolResult = await executeTool(call.name, DJToolArguments(rawJSON: call.argumentsJSON))
                        AppLogStore.shared.log(
                            "DJ tool \(call.name)(\(call.argumentsJSON.prefix(120))) -> \(toolResult.prefix(160))",
                            level: .debug,
                            category: "DJ"
                        )

                        if let summary = Self.actionSummary(forTool: call.name, result: toolResult) {
                            collectedActions.append(summary)
                        }

                        resultLines.append("[Tool result for \(call.name)]: \(toolResult)")
                    }
                    resultLines.append("Now call a queue mutation tool (e.g. replace_upcoming, insert_next, append_tracks) using the returned track IDs, or reply to the user in plain text.")
                    messages.append([
                        "role": "user",
                        "content": resultLines.joined(separator: "\n")
                    ])
                }
                continue
            }

            let reply = Self.deClaudeText(rawContent)
            if reply.isEmpty {
                if !collectedActions.isEmpty {
                    return (reply: collectedActions.joined(separator: " · "), actions: collectedActions)
                }
                AppLogStore.shared.log(
                    "DJ chat returned empty/unparsed reply (raw: \(rawContent.prefix(200)))",
                    level: .warning,
                    category: "DJ"
                )
                return (
                    reply: "Could not complete that request. Try rephrasing or naming an artist or genre.",
                    actions: collectedActions
                )
            }
            return (reply: reply, actions: collectedActions)
        }

        return (reply: "Updated your DJ queue.", actions: collectedActions)
    }

    private static let taggedToolBlockPatterns: [(pattern: String, nameGroup: Int?, payloadGroup: Int)] = [
        (#"(?:<\|message_model\|>([^<]*))?<\|content_invoke_tool_json\|>([\s\S]*?)(?=<\|end_message\|>|<\|message_model\|>|$)"#, 1, 2),
        (#"<tool_call>([\s\S]*?)</tool_call>"#, nil, 1),
        (#"<\|tool_call\|>([\s\S]*?)<\|/tool_call\|>"#, nil, 1),
        (#"<function_call>([\s\S]*?)</function_call>"#, nil, 1)
    ]

    private static let leakedMarkupRemovalPatterns: [String] = [
        #"<think>[\s\S]*?(?:</think>|$)"#,
        #"<thought>[\s\S]*?(?:</thought>|$)"#,
        #"<reasoning>[\s\S]*?(?:</reasoning>|$)"#,
        #"<\|message_model\|>[^<]*<\|content_invoke_tool_json\|>[\s\S]*?(?:<\|end_message\|>|$)"#,
        #"<\|content_invoke_tool_json\|>[\s\S]*?(?:<\|end_message\|>|$)"#,
        #"<tool_call>[\s\S]*?</tool_call>"#,
        #"<\|tool_call\|>[\s\S]*?<\|/tool_call\|>"#,
        #"<function_call>[\s\S]*?</function_call>"#,
        #"<\|[^|>]+\|>"#
    ]

    private static func normalizeToolArgumentsJSON(_ raw: Any?) -> String {
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "{}" : trimmed
        }
        if let dict = raw as? [String: Any],
           JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    /// Extracts tool calls emitted inline inside `message.content` by models that do not populate OpenAI `tool_calls`.
    public static func extractInlineToolCalls(
        from content: String,
        knownTools: Set<String> = DJAgent.knownToolNames
    ) -> [DJExtractedToolCall] {
        var calls: [DJExtractedToolCall] = []
        let nsContent = content as NSString

        for spec in taggedToolBlockPatterns {
            guard let regex = try? NSRegularExpression(pattern: spec.pattern, options: []) else { continue }
            let matches = regex.matches(in: content, range: NSRange(location: 0, length: nsContent.length))
            for match in matches where match.numberOfRanges > spec.payloadGroup {
                let rawBlock = nsContent.substring(with: match.range(at: spec.payloadGroup))
                var fallbackName: String?
                if let nameGroup = spec.nameGroup, match.numberOfRanges > nameGroup {
                    let nameRange = match.range(at: nameGroup)
                    if nameRange.location != NSNotFound {
                        let candidate = nsContent.substring(with: nameRange).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !candidate.isEmpty {
                            fallbackName = candidate
                        }
                    }
                }
                calls.append(
                    contentsOf: parseToolCallPayloads(
                        from: rawBlock,
                        knownTools: knownTools,
                        startingIndex: calls.count,
                        fallbackName: fallbackName
                    )
                )
            }
        }

        if calls.isEmpty {
            calls.append(contentsOf: parseToolCallPayloads(from: content, knownTools: knownTools, startingIndex: 0))
        }

        return calls
    }

    private static func parseToolCallPayloads(
        from rawSegment: String,
        knownTools: Set<String>,
        startingIndex: Int,
        fallbackName: String? = nil
    ) -> [DJExtractedToolCall] {
        guard let parsed = parseJSONValue(from: rawSegment) else {
            return []
        }

        var nextIndex = startingIndex
        func parseObject(_ dict: [String: Any]) -> DJExtractedToolCall? {
            let fnDict = dict["function"] as? [String: Any]
            let explicitName = (dict["name"] as? String) ?? (fnDict?["name"] as? String)
            let rawName = explicitName ?? fallbackName
            guard let name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  knownTools.contains(name) else {
                return nil
            }
            let wrappedArgs = dict["arguments"]
                ?? dict["args"]
                ?? dict["parameters"]
                ?? fnDict?["arguments"]
                ?? fnDict?["args"]
                ?? fnDict?["parameters"]
            let rawArgs: Any? = wrappedArgs ?? (explicitName == nil ? dict : nil)
            let callID = (dict["id"] as? String)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? "inline_call_\(nextIndex)"
            nextIndex += 1
            return DJExtractedToolCall(
                id: callID,
                name: name,
                argumentsJSON: normalizeToolArgumentsJSON(rawArgs)
            )
        }

        if let dict = parsed as? [String: Any] {
            if let call = parseObject(dict) {
                return [call]
            }
            if let array = dict["tool_calls"] as? [[String: Any]] {
                return array.compactMap(parseObject)
            }
            return []
        }
        if let array = parsed as? [[String: Any]] {
            return array.compactMap(parseObject)
        }
        return []
    }

    private static func parseJSONValue(from raw: String) -> Any? {
        var cleaned = stripReasoningBlocks(from: raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if let closingRange = cleaned.range(of: "```", options: .backwards) {
                cleaned = String(cleaned[..<closingRange.lowerBound])
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let data = cleaned.data(using: .utf8),
           let direct = try? JSONSerialization.jsonObject(with: data) {
            return direct
        }

        if let objStart = cleaned.firstIndex(of: "{"),
           let objEnd = cleaned.lastIndex(of: "}"),
           objStart < objEnd {
            let sliced = String(cleaned[objStart...objEnd])
            if let data = sliced.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
        }

        if let arrStart = cleaned.firstIndex(of: "["),
           let arrEnd = cleaned.lastIndex(of: "]"),
           arrStart < arrEnd {
            let sliced = String(cleaned[arrStart...arrEnd])
            if let data = sliced.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) {
                return arr
            }
        }

        return nil
    }

    /// Removes leaked special model/tool markup from a final chat reply.
    public static func stripLeakedToolMarkup(from content: String) -> String {
        var result = content
        for pattern in leakedMarkupRemovalPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func actionSummaryForTool(_ name: String, result: String) -> String? {
        actionSummary(forTool: name, result: result)
    }

    private static func actionSummary(forTool name: String, result: String) -> String? {
        guard let data = result.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let summary = json["summary"] as? String,
              !summary.isEmpty else {
            return nil
        }
        return summary
    }

    private func sendChatCompletion(
        payload: [String: Any],
        endpoint: String,
        model: String,
        apiKey: String,
        operation: String = "chatCompletion"
    ) async throws -> [String: Any] {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            AppLogStore.shared.log("LLM \(operation) aborted: missing model", level: .warning, category: "DJ")
            throw DJAgentError.missingModel
        }
        guard let url = OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: endpoint) else {
            AppLogStore.shared.log("LLM \(operation) aborted: invalid endpoint '\(endpoint)'", level: .warning, category: "DJ")
            throw DJAgentError.invalidEndpoint
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = url.host?.lowercased() ?? ""
        let isLocalHost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
        if trimmedKey.isEmpty && !isLocalHost {
            AppLogStore.shared.log("LLM \(operation) aborted: missing API key for \(host)", level: .warning, category: "DJ")
            throw DJAgentError.missingAPIKey
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://github.com/espeon/Kanagawa", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Kanagawa", forHTTPHeaderField: "X-Title")
        request.setValue("Kanagawa", forHTTPHeaderField: "User-Agent")
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 120
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let startedAt = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(startedAt))
            AppLogStore.shared.log(
                "LLM \(operation) failed after \(elapsed)s (model=\(trimmedModel), host=\(host)): \(error.localizedDescription)",
                level: .warning,
                category: "DJ"
            )
            throw error
        }

        let elapsed = String(format: "%.1f", Date().timeIntervalSince(startedAt))
        guard let http = response as? HTTPURLResponse else {
            AppLogStore.shared.log(
                "LLM \(operation) failed after \(elapsed)s (model=\(trimmedModel), host=\(host)): non-HTTP response",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            AppLogStore.shared.log(
                "LLM \(operation) HTTP \(http.statusCode) unauthorized after \(elapsed)s (model=\(trimmedModel), host=\(host))",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? ""
            AppLogStore.shared.log(
                "LLM \(operation) HTTP \(http.statusCode) after \(elapsed)s (model=\(trimmedModel), host=\(host)): \(detail.prefix(300))",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.httpStatus(http.statusCode, detail)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let raw = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
            AppLogStore.shared.log(
                "LLM \(operation) returned non-JSON after \(elapsed)s (model=\(trimmedModel)): \(raw.prefix(240))",
                level: .warning,
                category: "DJ"
            )
            throw DJAgentError.invalidResponse
        }
        if let errorObj = root["error"] as? [String: Any],
           let errMessage = errorObj["message"] as? String {
            AppLogStore.shared.log(
                "LLM \(operation) API error after \(elapsed)s (model=\(trimmedModel)): \(errMessage)",
                level: .warning,
                category: "DJ"
            )
        } else {
            AppLogStore.shared.log(
                "LLM \(operation) succeeded in \(elapsed)s (model=\(trimmedModel), bytes=\(data.count))",
                level: .debug,
                category: "DJ"
            )
        }
        return root
    }

    public static var isAppleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        #if compiler(>=6.4) && !os(tvOS) && !os(watchOS)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            if PrivateCloudComputeLanguageModel().isAvailable ||
               SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations).isAvailable {
                return true
            }
        }
        #endif
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            return SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations).isAvailable
        }
        #endif
        return false
    }

    static func usesAppleIntelligence(endpoint: String, apiKey: String) -> Bool {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey.isEmpty, isAppleIntelligenceAvailable else { return false }
        if let url = OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: endpoint),
           let host = url.host?.lowercased(),
           host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local") {
            return false
        }
        return true
    }

    private static func makeToolSchemas() -> [[String: Any]] {
        [
        [
            "type": "function",
            "function": [
                "name": "search_songs",
                "description": "Search YouTube Music for tracks matching a query (artist, song, genre, mood).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Search query"]
                    ],
                    "required": ["query"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "search_playlists",
                "description": "Search YouTube Music for playlists matching a genre, scene, era, or vibe (e.g. 'new UK garage', 'ambient techno'). Follow up with get_collection_tracks on a returned playlist id.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Playlist search query"]
                    ],
                    "required": ["query"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "get_collection_tracks",
                "description": "Fetch the tracks inside a playlist or album browse_id returned by get_home_feed or search_playlists.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "browse_id": ["type": "string", "description": "Playlist or album browse ID"]
                    ],
                    "required": ["browse_id"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "get_radio_from_track",
                "description": "Fetch similar/up-next radio tracks seeded from a specific track ID.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "track_id": ["type": "string", "description": "Seed track ID"]
                    ],
                    "required": ["track_id"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "get_home_feed",
                "description": "Fetch personalized YouTube Music home shelves and available mood chip parameters.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "mood_param": ["type": "string", "description": "Optional mood chip params string from an earlier get_home_feed call"]
                    ]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "get_recent_history",
                "description": "Fetch the user's recently played and liked tracks.",
                "parameters": [
                    "type": "object",
                    "properties": [:]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "replace_upcoming",
                "description": "Keep the currently playing track and replace all upcoming tracks in the queue.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "track_ids": [
                            "type": "array",
                            "items": ["type": "string"],
                            "description": "Ordered list of verified track IDs to queue next"
                        ],
                        "theme": ["type": "string", "description": "Short label for the updated set theme"]
                    ],
                    "required": ["track_ids"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "insert_next",
                "description": "Insert one or more verified tracks after the currently playing track, or after a specific upcoming track using after_track_id (also moves an existing upcoming track without duplicating it).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "track_ids": [
                            "type": "array",
                            "items": ["type": "string"]
                        ],
                        "after_track_id": [
                            "type": "string",
                            "description": "Optional track ID from the current or upcoming queue to insert after (omit to insert immediately next)"
                        ]
                    ],
                    "required": ["track_ids"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "append_tracks",
                "description": "Append verified tracks to the end of the current queue.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "track_ids": [
                            "type": "array",
                            "items": ["type": "string"]
                        ]
                    ],
                    "required": ["track_ids"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "remove_tracks",
                "description": "Remove specific upcoming tracks from the queue by track ID.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "track_ids": [
                            "type": "array",
                            "items": ["type": "string"]
                        ]
                    ],
                    "required": ["track_ids"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "skip_to_next",
                "description": "Skip immediately to the next track in the queue.",
                "parameters": [
                    "type": "object",
                    "properties": [:]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "set_direction",
                "description": "Persist ongoing DJ steering preferences (vibe, energy, artists to avoid, notes) for future auto-planned sets.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "vibe": ["type": "string"],
                        "energy": ["type": "string"],
                        "avoid_artists": [
                            "type": "array",
                            "items": ["type": "string"]
                        ],
                        "notes": ["type": "string"]
                    ]
                ]
            ]
        ]
        ]
    }
}
