import AppIntents
import Foundation
import KanagawaCore

#if compiler(>=6.4) && canImport(MediaIntents)
import MediaIntents
#if canImport(_MediaIntents_AppIntents)
import _MediaIntents_AppIntents
#endif
#endif

@MainActor
final class KanagawaIntentRouter {
    static let shared = KanagawaIntentRouter()

    private weak var playbackStore: PlaybackStore?
    private weak var djStore: DJStore?

    private init() {}

    func configure(playbackStore: PlaybackStore, djStore: DJStore) {
        self.playbackStore = playbackStore
        self.djStore = djStore
    }

    func togglePlayback() -> String {
        guard let playbackStore else { return "Playback is unavailable right now." }
        guard let track = playbackStore.currentTrack else {
            return "Nothing is currently loaded."
        }
        playbackStore.togglePlayPause()
        return playbackStore.isPlaying
            ? "Paused \(track.title)."
            : "Resumed \(track.title)."
    }

    func nextTrack() -> String {
        guard let playbackStore else { return "Playback is unavailable right now." }
        playbackStore.nextTrack()
        if let track = playbackStore.currentTrack {
            return "Skipped to \(track.title)."
        }
        return "Skipped to next track."
    }

    func previousTrack() -> String {
        guard let playbackStore else { return "Playback is unavailable right now." }
        playbackStore.previousTrack()
        if let track = playbackStore.currentTrack {
            return "Playing \(track.title)."
        }
        return "Went back a track."
    }

    func startDJ(vibePrompt: String?) async -> String {
        guard let djStore else { return "Kanagawa DJ is unavailable right now." }
        if !djStore.isActive {
            await djStore.startSession()
        }
        let trimmed = vibePrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            await djStore.sendMessage(trimmed)
        }
        if let error = djStore.lastErrorMessage {
            return error
        }
        return djStore.currentTheme.isEmpty ? "Kanagawa DJ is live." : djStore.currentTheme
    }

    func searchAndPlay(query: String) async throws -> String {
        guard let playbackStore else { return "Playback is unavailable right now." }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return togglePlayback()
        }
        let results = try await playbackStore.backend.searchSongs(query: trimmed, audioTracksOnly: true)
        guard let first = results.first else {
            return "No playable songs matched \(trimmed)."
        }
        let queueTracks = Array(results.prefix(10))
        playbackStore.play(track: first, fromQueue: queueTracks, startingAt: 0, startRadio: true)
        return "Playing \(first.title) by \(first.artist)."
    }
}

struct ToggleKanagawaPlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause Kanagawa"
    static let description = IntentDescription("Toggles playback of the current song in Kanagawa.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = KanagawaIntentRouter.shared.togglePlayback()
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct NextKanagawaTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Song in Kanagawa"
    static let description = IntentDescription("Skips to the next song in Up Next.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = KanagawaIntentRouter.shared.nextTrack()
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct PreviousKanagawaTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous Song in Kanagawa"
    static let description = IntentDescription("Returns to the previous track in Kanagawa.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = KanagawaIntentRouter.shared.previousTrack()
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct StartKanagawaDJIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Kanagawa DJ"
    static let description = IntentDescription("Starts a Kanagawa DJ session and optionally steers the vibe.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vibe or Request")
    var vibePrompt: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await KanagawaIntentRouter.shared.startDJ(vibePrompt: vibePrompt)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct SearchAndPlayKanagawaIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Song in Kanagawa"
    static let description = IntentDescription("Searches for a song or artist and starts playing it in Kanagawa.")

    @Parameter(title: "Song or Artist")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await KanagawaIntentRouter.shared.searchAndPlay(query: query)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

#if compiler(>=6.4) && canImport(MediaIntents)
@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
struct KanagawaMediaSearchIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Search Audio in Kanagawa"
    static let description = IntentDescription("Resolves system media search requests directly into Kanagawa.")

    @Parameter(title: "Audio Search")
    var audioSearch: AudioSearch

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message: String = switch audioSearch.criteria {
        case .searchQuery(let query):
            try await KanagawaIntentRouter.shared.searchAndPlay(query: query)
        case .unspecified:
            await KanagawaIntentRouter.shared.startDJ(vibePrompt: nil)
        case .url(let urls):
            try await KanagawaIntentRouter.shared.searchAndPlay(query: urls.first?.lastPathComponent ?? "")
        @unknown default:
            await KanagawaIntentRouter.shared.startDJ(vibePrompt: nil)
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}
#endif

struct KanagawaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleKanagawaPlaybackIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Resume \(.applicationName)",
                "Play or pause in \(.applicationName)"
            ],
            shortTitle: "Play / Pause",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: NextKanagawaTrackIntent(),
            phrases: [
                "Next song in \(.applicationName)",
                "Skip track in \(.applicationName)"
            ],
            shortTitle: "Next Song",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: StartKanagawaDJIntent(),
            phrases: [
                "Start the DJ in \(.applicationName)",
                "Mix something in \(.applicationName)"
            ],
            shortTitle: "Start DJ",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: SearchAndPlayKanagawaIntent(),
            phrases: [
                "Play a song in \(.applicationName)",
                "Search and play in \(.applicationName)"
            ],
            shortTitle: "Play Song",
            systemImageName: "magnifyingglass"
        )
    }
}
