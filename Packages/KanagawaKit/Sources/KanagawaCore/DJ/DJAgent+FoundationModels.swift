import Foundation

#if canImport(FoundationModels)
import FoundationModels

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable(description: "Curated musical angle selection for the next set.")
struct FMSeedStrategyOutput {
    @Guide(
        description: "One strategy name choosing how to seed the set.",
        .anyOf([
            "home_playlist",
            "home_album",
            "personalized_home",
            "track_radio",
            "liked_rediscovery",
            "recent_mix",
            "mood_chip",
            "search"
        ])
    )
    var strategy: String

    @Guide(description: "Short 2 to 5 word vibe label describing the direction.")
    var label: String

    @Guide(description: "Exact browse_id when strategy is home_playlist or home_album, otherwise nil.")
    var browseID: String?

    @Guide(description: "Exact track_id when strategy is track_radio, otherwise nil.")
    var trackID: String?

    @Guide(description: "Exact params string when strategy is mood_chip, otherwise nil.")
    var params: String?

    @Guide(description: "2 to 5 word music search query when strategy is search, otherwise nil.")
    var query: String?
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable(description: "A curated multi-track DJ set with theme and spoken intro.")
struct FMSetPlanOutput {
    @Guide(description: "Concise 2 to 5 word vibe theme for this set.")
    var theme: String

    @Guide(
        description: "Ordered list of verified track IDs copied verbatim from the Candidates list.",
        .count(5...12)
    )
    var trackIDs: [String]

    @Guide(description: "Natural 1 to 2 sentence spoken radio host intro under 25 words.")
    var introScript: String
}

private actor FMToolActionRecorder {
    private var summaries: [String] = []

    func append(_ summary: String) {
        summaries.append(summary)
    }

    func snapshot() -> [String] {
        summaries
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMDJToolContext: Sendable {
    let executeTool: @Sendable (String, DJToolArguments) async -> String
    let recorder: FMToolActionRecorder

    func invoke(_ name: String, arguments: [String: Any]) async -> String {
        let argsJSON: String
        if JSONSerialization.isValidJSONObject(arguments),
           let data = try? JSONSerialization.data(withJSONObject: arguments),
           let raw = String(data: data, encoding: .utf8) {
            argsJSON = raw
        } else {
            argsJSON = "{}"
        }
        let result = await executeTool(name, DJToolArguments(rawJSON: argsJSON))
        if let summary = DJAgent.actionSummaryForTool(name, result: result) {
            await recorder.append(summary)
        }
        return result
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMSearchSongsTool: Tool {
    let name = "search_songs"
    let description = "Search YouTube Music for tracks matching a query (artist, song, genre, mood)."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Music search query")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["query": arguments.query])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMSearchPlaylistsTool: Tool {
    let name = "search_playlists"
    let description = "Search YouTube Music for playlists matching a genre, scene, era, or vibe."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Playlist search query")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["query": arguments.query])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMCollectionTracksTool: Tool {
    let name = "get_collection_tracks"
    let description = "Fetch tracks inside a playlist or album browse_id returned by search_playlists or get_home_feed."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Playlist or album browse ID")
        var browse_id: String
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["browse_id": arguments.browse_id])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMTrackRadioTool: Tool {
    let name = "get_radio_from_track"
    let description = "Fetch similar up-next radio tracks seeded from a specific track ID."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Seed track ID")
        var track_id: String
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["track_id": arguments.track_id])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMHomeFeedTool: Tool {
    let name = "get_home_feed"
    let description = "Fetch personalized YouTube Music home shelves and optional mood chips."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Optional mood chip params string")
        var mood_param: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var payload: [String: Any] = [:]
        if let mood = arguments.mood_param, !mood.isEmpty {
            payload["mood_param"] = mood
        }
        return await context.invoke(name, arguments: payload)
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMRecentHistoryTool: Tool {
    let name = "get_recent_history"
    let description = "Fetch the listener's recently played and liked tracks."
    let context: FMDJToolContext

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: [:])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMReplaceUpcomingTool: Tool {
    let name = "replace_upcoming"
    let description = "Keep the currently playing track and replace upcoming tracks in the queue with verified IDs."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Ordered list of verified track IDs to queue next")
        var track_ids: [String]
        @Guide(description: "Short label for the updated set theme")
        var theme: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var payload: [String: Any] = ["track_ids": arguments.track_ids]
        if let theme = arguments.theme, !theme.isEmpty {
            payload["theme"] = theme
        }
        return await context.invoke(name, arguments: payload)
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMInsertNextTool: Tool {
    let name = "insert_next"
    let description = "Insert one or more verified tracks immediately next or after after_track_id."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Verified track IDs to insert")
        var track_ids: [String]
        @Guide(description: "Optional queue track ID to insert after")
        var after_track_id: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var payload: [String: Any] = ["track_ids": arguments.track_ids]
        if let after = arguments.after_track_id, !after.isEmpty {
            payload["after_track_id"] = after
        }
        return await context.invoke(name, arguments: payload)
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMAppendTracksTool: Tool {
    let name = "append_tracks"
    let description = "Append verified tracks to the end of the queue."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Verified track IDs to append")
        var track_ids: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["track_ids": arguments.track_ids])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMRemoveTracksTool: Tool {
    let name = "remove_tracks"
    let description = "Remove specific upcoming tracks from the queue by ID."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        @Guide(description: "Track IDs to remove")
        var track_ids: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: ["track_ids": arguments.track_ids])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMSkipNextTool: Tool {
    let name = "skip_to_next"
    let description = "Skip immediately to the next track in the queue."
    let context: FMDJToolContext

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        await context.invoke(name, arguments: [:])
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
private struct FMSetDirectionTool: Tool {
    let name = "set_direction"
    let description = "Persist ongoing DJ steering preferences (vibe, energy, avoid_artists, notes)."
    let context: FMDJToolContext

    @Generable
    struct Arguments {
        var vibe: String?
        var energy: String?
        var avoid_artists: [String]?
        var notes: String?
    }

    func call(arguments: Arguments) async throws -> String {
        var payload: [String: Any] = [:]
        if let vibe = arguments.vibe { payload["vibe"] = vibe }
        if let energy = arguments.energy { payload["energy"] = energy }
        if let avoid = arguments.avoid_artists { payload["avoid_artists"] = avoid }
        if let notes = arguments.notes { payload["notes"] = notes }
        return await context.invoke(name, arguments: payload)
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
extension DJAgent {
    static var isAppleIntelligenceUsingOnDeviceOnly: Bool {
        #if compiler(>=6.4) && !os(tvOS) && !os(watchOS)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            return !PrivateCloudComputeLanguageModel().isAvailable
        }
        #endif
        return true
    }

    private static func makeOnDeviceSystemModel() -> SystemLanguageModel {
        SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    }

    private static func makeAppleIntelligenceSession(
        instructions: String,
        tools: [any Tool] = [],
        temperature: Double? = nil
    ) -> LanguageModelSession {
        let fullInstructions = [instructions, DJAgent.voiceWritingRules]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")

        #if compiler(>=6.4) && !os(tvOS) && !os(watchOS)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            let pcc = PrivateCloudComputeLanguageModel()
            let selectedModel: any LanguageModel = pcc.isAvailable ? pcc : makeOnDeviceSystemModel()
            let profile = LanguageModelSession.Profile {
                if !fullInstructions.isEmpty {
                    Instructions(fullInstructions)
                }
                if !tools.isEmpty {
                    tools
                }
            }
            .model(selectedModel)
            .temperature(temperature)
            return LanguageModelSession(profile: profile)
        }
        #endif

        return LanguageModelSession(
            model: makeOnDeviceSystemModel(),
            tools: tools,
            instructions: fullInstructions.isEmpty ? nil : fullInstructions
        )
    }

    static func recommendSeedStrategyWithAppleIntelligence(
        instructions: String,
        prompt: String,
        validChipParams: Set<String>,
        validTrackIDs: Set<String>,
        validPlaylistIDs: Set<String>,
        validAlbumIDs: Set<String>
    ) async throws -> DJSeedStrategy? {
        let session = makeAppleIntelligenceSession(instructions: instructions, temperature: 0.7)
        let response = try await session.respond(
            to: prompt,
            generating: FMSeedStrategyOutput.self,
            options: GenerationOptions(temperature: 0.7)
        )
        let out = response.content
        let cleanLabel = sanitizeIntroScript(out.label, maxLength: 64)
        let label = cleanLabel.isEmpty ? "Curated Set" : cleanLabel

        switch out.strategy.lowercased() {
        case "home_playlist":
            if let id = out.browseID, validPlaylistIDs.contains(id) {
                return .homePlaylist(browseID: id, label: label)
            }
        case "home_album":
            if let id = out.browseID, validAlbumIDs.contains(id) {
                return .homeAlbum(browseID: id, label: label)
            }
        case "track_radio":
            if let id = out.trackID, validTrackIDs.contains(id) {
                return .trackRadio(trackID: id, label: label)
            }
        case "mood_chip":
            if let params = out.params, validChipParams.contains(params) {
                return .moodChip(params: params, label: label)
            }
        case "search":
            let q = (out.query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return .search(query: q, label: label)
            }
        case "liked_rediscovery":
            return .likedRediscovery(label: label)
        case "recent_mix":
            return .recentMix(label: label)
        case "personalized_home":
            return .personalizedHome(label: label)
        default:
            break
        }
        return nil
    }

    static func planSetWithAppleIntelligence(
        instructions: String,
        prompt: String,
        validIDs: Set<String>
    ) async throws -> DJSetPlan {
        let session = makeAppleIntelligenceSession(instructions: instructions, temperature: 0.7)
        let response = try await session.respond(
            to: prompt,
            generating: FMSetPlanOutput.self,
            options: GenerationOptions(temperature: 0.7)
        )
        let out = response.content
        let theme = sanitizeIntroScript(out.theme, maxLength: 64)
        let intro = sanitizeIntroScript(out.introScript, maxLength: 320)
        let plan = filterValidSetPlan(
            DJSetPlan(
                theme: theme.isEmpty ? "Curated Set" : theme,
                trackIDs: out.trackIDs,
                introScript: intro
            ),
            validIDs: validIDs
        )
        guard !plan.trackIDs.isEmpty else {
            throw DJAgentError.noValidTracksSelected
        }
        return plan
    }

    static func planInterludeWithAppleIntelligence(
        instructions: String,
        prompt: String
    ) async throws -> String {
        let session = makeAppleIntelligenceSession(instructions: instructions, temperature: 0.8)
        let response = try await session.respond(
            to: prompt,
            options: GenerationOptions(temperature: 0.8)
        )
        return parseInterludeResponse(response.content) ?? ""
    }

    static func chatWithAppleIntelligence(
        instructions: String,
        history: [DJChatMessage],
        userMessage: String,
        executeTool: @escaping @Sendable (String, DJToolArguments) async -> String
    ) async throws -> (reply: String, actions: [String]) {
        let recorder = FMToolActionRecorder()
        let context = FMDJToolContext(executeTool: executeTool, recorder: recorder)
        let tools: [any Tool] = [
            FMSearchSongsTool(context: context),
            FMSearchPlaylistsTool(context: context),
            FMCollectionTracksTool(context: context),
            FMTrackRadioTool(context: context),
            FMHomeFeedTool(context: context),
            FMRecentHistoryTool(context: context),
            FMReplaceUpcomingTool(context: context),
            FMInsertNextTool(context: context),
            FMAppendTracksTool(context: context),
            FMRemoveTracksTool(context: context),
            FMSkipNextTool(context: context),
            FMSetDirectionTool(context: context)
        ]

        let session = makeAppleIntelligenceSession(
            instructions: instructions,
            tools: tools,
            temperature: 0.5
        )

        var historyTranscript = ""
        let recent = chatHistoryPayloads(from: history, limit: 6)
        if !recent.isEmpty {
            let lines = recent.map { item -> String in
                let role = (item["role"] ?? "user") == "assistant" ? "DJ" : "Listener"
                return "\(role): \(item["content"] ?? "")"
            }.joined(separator: "\n")
            historyTranscript = "Recent conversation:\n\(lines)\n\n"
        }

        let prompt = "\(historyTranscript)Listener: \(userMessage)"
        let response = try await session.respond(
            to: prompt,
            options: GenerationOptions(temperature: 0.5)
        )

        let actions = await recorder.snapshot()
        let cleaned = deClaudeText(response.content)
        if cleaned.isEmpty {
            return (
                reply: actions.isEmpty ? "Could not complete that request. Try naming a vibe or artist." : actions.joined(separator: " · "),
                actions: actions
            )
        }
        return (reply: cleaned, actions: actions)
    }
}
#endif
