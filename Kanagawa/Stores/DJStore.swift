@preconcurrency import AVFAudio
import Foundation
import KanagawaAudio
import KanagawaCore
import Observation

enum DJPeekHandleState: Equatable {
    case idle(status: String)
    case working(status: String)
    case speaking(line: String)
    case receipt(summary: String, receiptID: UUID)
    case needsInput(prompt: String)
}

struct DJPlayerTakeover: Identifiable, Equatable {
    enum TriggerKind: Equatable {
        case segmentStart
        case midSetInterlude
    }

    let id: UUID
    let line: String
    let isFirstRun: Bool
    let triggerKind: TriggerKind
    let createdAt: Date

    init(
        id: UUID = UUID(),
        line: String,
        isFirstRun: Bool,
        triggerKind: TriggerKind,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.line = line
        self.isFirstRun = isFirstRun
        self.triggerKind = triggerKind
        self.createdAt = createdAt
    }
}

@MainActor
@Observable
final class DJStore {
    private static let llmConfigDefaultsKey = "kanagawa.djLLMConfig"
    private static let voiceConfigDefaultsKey = "kanagawa.djVoiceConfig"
    private static let firstTakeoverShownKey = "kanagawa.djFirstTakeoverShown"

    var llmConfig: DJLLMConfig {
        didSet { persistLLMConfig() }
    }

    var voiceConfig: DJVoiceConfig {
        didSet { persistVoiceConfig() }
    }

    var llmAPIKey: String {
        didSet {
            let value = llmAPIKey
            Task { [tokenStore] in try? await tokenStore.saveLLMAPIKey(value) }
        }
    }

    var openRouterVoiceAPIKey: String {
        didSet {
            let value = openRouterVoiceAPIKey
            Task { [tokenStore] in try? await tokenStore.saveOpenRouterVoiceAPIKey(value) }
        }
    }

    var fishAudioAPIKey: String {
        didSet {
            let value = fishAudioAPIKey
            Task { [tokenStore] in try? await tokenStore.saveFishAudioAPIKey(value) }
        }
    }

    var gradiumAPIKey: String {
        didSet {
            let value = gradiumAPIKey
            Task { [tokenStore] in try? await tokenStore.saveGradiumAPIKey(value) }
        }
    }

    var inworldAPIKey: String {
        didSet {
            let value = inworldAPIKey
            Task { [tokenStore] in try? await tokenStore.saveInworldAPIKey(value) }
        }
    }

    var huggingFaceToken: String {
        didSet {
            let value = huggingFaceToken
            Task { [tokenStore] in try? await tokenStore.saveHuggingFaceToken(value) }
        }
    }

    private(set) var isActive = false
    private(set) var isWorking = false
    private(set) var isPrefetchingNextSet = false
    private(set) var isChatBusy = false
    private(set) var isTestingVoice = false
    private(set) var isSpeaking = false
    private(set) var speechAudioLevel: Double = 0
    private(set) var activeSpokenLine = ""
    private(set) var workingStatusText = "Lining up tracks…"
    private(set) var needsQueueContinueInput = false
    private(set) var activeBannerReceiptID: UUID?
    private(set) var activeTakeover: DJPlayerTakeover?
    var isUserReplyingOrTyping = false {
        didSet {
            if !isUserReplyingOrTyping && oldValue {
                flushDeferredTrackIntroIfNeeded()
                flushPendingTakeoverIfReady()
            }
        }
    }
    var isPlayerMenuOpen = false {
        didSet {
            if !isPlayerMenuOpen && oldValue {
                flushPendingTakeoverIfReady()
            }
        }
    }
    private(set) var isLoadingGradiumVoices = false
    private(set) var gradiumVoices: [GradiumVoice] = []
    private(set) var isLoadingInworldVoices = false
    private(set) var isCloningInworldVoice = false
    private(set) var inworldVoices: [InworldVoice] = []
    private(set) var pocketTTSModelInstalled = PocketTTSModelManager.isInstalled()
    private(set) var installedPocketTTSVariant: PocketTTSModelVariant? = PocketTTSModelManager.installedVariant()
    private(set) var pocketTTSModelBytes: Int64 = PocketTTSModelManager.installedByteCount()
    private(set) var isDownloadingPocketTTSModel = false
    private(set) var pocketTTSDownloadProgress: Double = 0
    private(set) var pocketTTSDownloadLabel = ""
    private(set) var currentTheme = ""
    private(set) var currentSetTrackIDs: [String] = []
    private(set) var direction = DJDirection()
    private(set) var messages: [DJChatMessage] = []
    private(set) var lastErrorMessage: String?

    private let playbackStore: PlaybackStore
    private let libraryStore: LibraryStore
    private let translationStore: LyricsTranslationStore
    private let agent: DJAgent
    private let tokenStore: DJTokenStore

    @ObservationIgnored private var knownTracksByID: [String: Track] = [:]
    @ObservationIgnored private var cachedMoodChips: [BrowseMoodChip] = []
    @ObservationIgnored private var cachedHomeShelves: [BrowseShelf] = []
    @ObservationIgnored private var recentThemes: [String] = []
    @ObservationIgnored private var sessionPlayedTrackIDs: [String] = []
    @ObservationIgnored private var sourceBucketIndex = 0
    @ObservationIgnored private var lastPrefetchedAnchorTrackID: String?
    @ObservationIgnored private var prefetchedIntroByFirstTrackID: [String: (plan: DJSetPlan, trackIDs: [String], audio: Data?)] = [:]
    @ObservationIgnored private var prefetchedInterludeByTrackID: [String: (script: String, audio: Data?)] = [:]
    @ObservationIgnored private var tracksSinceLastTalk = 0
    @ObservationIgnored private var nextInterludeAfterTracks = 4
    @ObservationIgnored private var lastInterludeAttemptTrackID: String?
    @ObservationIgnored private var sessionSkippedTracks: [Track] = []
    @ObservationIgnored private var sessionLikedTracks: [Track] = []
    @ObservationIgnored private var sessionDislikedTracks: [Track] = []
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var interludePrefetchTask: Task<Void, Never>?
    @ObservationIgnored private var setOrderOptimizationTask: Task<Void, Never>?
    @ObservationIgnored private var voiceTask: Task<Void, Never>?
    @ObservationIgnored private var bannerClearTask: Task<Void, Never>?
    @ObservationIgnored private var takeoverDismissTask: Task<Void, Never>?
    @ObservationIgnored private var lastManualSkipAt: Date?
    @ObservationIgnored private var lastUserSteeringAt: Date?
    @ObservationIgnored private var pendingTakeover: DJPlayerTakeover?
    @ObservationIgnored private var deferredTrackIntro: (text: String, themeTag: String, isSegment: Bool)?

    var ownsUpcomingQueue: Bool {
        playbackStore.queueState.ownsAllUpcoming
    }

    var shouldSpeakVoiceAudio: Bool {
        voiceConfig.voiceEnabled && voiceConfig.provider != .none
    }

    var activeBannerReceipt: DJQueueReceipt? {
        guard let id = activeBannerReceiptID else { return nil }
        return messages.compactMap(\.receipt).first { $0.id == id && !$0.isUndone }
    }

    var lastBriefDJLine: String? {
        messages.last(where: { $0.role == .assistant && !$0.text.isEmpty })?.text
    }

    var peekHandleState: DJPeekHandleState {
        if isSpeaking || isTestingVoice {
            let line = activeSpokenLine.isEmpty ? (lastBriefDJLine ?? "Kanagawa DJ · live") : activeSpokenLine
            return .speaking(line: line)
        }
        if isWorking || isChatBusy || isPrefetchingNextSet {
            return .working(status: workingStatusText)
        }
        if needsQueueContinueInput {
            return .needsInput(prompt: "Queue's done. Keep going?")
        }
        if let receipt = activeBannerReceipt {
            return .receipt(summary: receipt.summary, receiptID: receipt.id)
        }
        return .idle(status: lastBriefDJLine ?? "Kanagawa DJ · live")
    }

    private var sessionFeedback: DJSessionFeedback {
        DJSessionFeedback(
            skippedTracks: sessionSkippedTracks,
            likedTracks: sessionLikedTracks,
            dislikedTracks: sessionDislikedTracks
        )
    }

    init(
        playbackStore: PlaybackStore,
        libraryStore: LibraryStore,
        translationStore: LyricsTranslationStore,
        agent: DJAgent = DJAgent(),
        tokenStore: DJTokenStore = DJTokenStore()
    ) {
        self.playbackStore = playbackStore
        self.libraryStore = libraryStore
        self.translationStore = translationStore
        self.agent = agent
        self.tokenStore = tokenStore

        if let data = UserDefaults.standard.data(forKey: Self.llmConfigDefaultsKey),
           let decoded = try? JSONDecoder().decode(DJLLMConfig.self, from: data) {
            self.llmConfig = decoded
        } else {
            self.llmConfig = DJLLMConfig()
        }

        if let data = UserDefaults.standard.data(forKey: Self.voiceConfigDefaultsKey),
           let decoded = try? JSONDecoder().decode(DJVoiceConfig.self, from: data) {
            self.voiceConfig = decoded
        } else {
            self.voiceConfig = DJVoiceConfig()
        }

        self.llmAPIKey = ""
        self.openRouterVoiceAPIKey = ""
        self.fishAudioAPIKey = ""
        self.gradiumAPIKey = ""
        self.inworldAPIKey = ""
        self.huggingFaceToken = ""

        Task { [weak self] in
            guard let self else { return }
            self.llmAPIKey = await self.tokenStore.loadLLMAPIKey() ?? ""
            self.openRouterVoiceAPIKey = await self.tokenStore.loadOpenRouterVoiceAPIKey() ?? ""
            self.fishAudioAPIKey = await self.tokenStore.loadFishAudioAPIKey() ?? ""
            self.gradiumAPIKey = await self.tokenStore.loadGradiumAPIKey() ?? ""
            self.inworldAPIKey = await self.tokenStore.loadInworldAPIKey() ?? ""
            self.huggingFaceToken = await self.tokenStore.loadHuggingFaceToken() ?? ""
        }
    }

    var effectiveLLMEndpoint: String {
        llmConfig.useTranslationCredentials ? translationStore.config.apiEndpoint : llmConfig.apiEndpoint
    }

    var effectiveLLMAPIKey: String {
        llmConfig.useTranslationCredentials ? translationStore.apiKey : llmAPIKey
    }

    var effectiveOpenRouterVoiceAPIKey: String {
        voiceConfig.useLLMKeyForOpenRouterVoice ? effectiveLLMAPIKey : openRouterVoiceAPIKey
    }

    var configurationStatusMessage: String? {
        if llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a DJ model in Settings."
        }
        guard let url = OpenAICompatibleLyricsTranslator.normalizedChatCompletionsURL(from: effectiveLLMEndpoint) else {
            return "DJ API URL is invalid."
        }
        let trimmedKey = effectiveLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = url.host?.lowercased() ?? ""
        let isLocalHost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
        if trimmedKey.isEmpty && !isLocalHost {
            return "Add an API key in DJ Settings."
        }
        return nil
    }

    var isLLMConfigured: Bool {
        configurationStatusMessage == nil
    }

    func startSession() async {
        cachedHomeShelves.removeAll()
        await launchCuratedSet(actionLabelPrefix: "Started")
    }

    func stopSession() {
        prefetchTask?.cancel()
        prefetchTask = nil
        interludePrefetchTask?.cancel()
        interludePrefetchTask = nil
        setOrderOptimizationTask?.cancel()
        setOrderOptimizationTask = nil
        bannerClearTask?.cancel()
        bannerClearTask = nil
        takeoverDismissTask?.cancel()
        takeoverDismissTask = nil
        stopSpeaking()
        isPrefetchingNextSet = false
        needsQueueContinueInput = false
        activeBannerReceiptID = nil
        activeTakeover = nil
        pendingTakeover = nil
        deferredTrackIntro = nil
        prefetchedIntroByFirstTrackID.removeAll()
        prefetchedInterludeByTrackID.removeAll()
        cachedHomeShelves.removeAll()
        lastPrefetchedAnchorTrackID = nil
        lastInterludeAttemptTrackID = nil
        sessionPlayedTrackIDs.removeAll()
        sessionSkippedTracks.removeAll()
        sessionLikedTracks.removeAll()
        sessionDislikedTracks.removeAll()
        tracksSinceLastTalk = 0
        playbackStore.surfaceDJLockScreenLine(nil)
        playbackStore.isDJModeActive = false
        isActive = false
    }

    func stopSpeaking() {
        voiceTask?.cancel()
        voiceTask = nil
        playbackStore.stopDJVoice()
        isSpeaking = false
        speechAudioLevel = 0
        activeSpokenLine = ""
    }

    func notifyPlayerControlsIdleIfNeeded() {
        if !playbackStore.isAdjustingPlayerControls {
            flushPendingTakeoverIfReady()
        }
    }

    func dismissTakeover(byUser: Bool = true) {
        takeoverDismissTask?.cancel()
        takeoverDismissTask = nil
        if byUser, let current = activeTakeover {
            let elapsed = Date().timeIntervalSince(current.createdAt)
            AppLogStore.shared.log(
                "[DJMetric] Takeover dismissed by user after \(String(format: "%.1f", elapsed))s",
                level: .debug,
                category: "DJ"
            )
        }
        activeTakeover = nil
    }

    func acceptQueueContinuationPrompt() {
        guard needsQueueContinueInput, let track = playbackStore.currentTrack else { return }
        needsQueueContinueInput = false
        AppLogStore.shared.log("[DJMetric] Queue-end prompt accepted", level: .info, category: "DJ")
        lastPrefetchedAnchorTrackID = nil
        scheduleNextSetPrefetchIfNeeded(for: track, forcePromptOverride: true)
    }

    func declineQueueContinuationPrompt() {
        needsQueueContinueInput = false
        AppLogStore.shared.log("[DJMetric] Queue-end prompt declined", level: .info, category: "DJ")
    }

    func undoReceipt(_ receiptID: UUID) {
        guard let msgIndex = messages.firstIndex(where: { $0.receipt?.id == receiptID }),
              var receipt = messages[msgIndex].receipt,
              receipt.supportsUndo,
              !receipt.isUndone else {
            return
        }
        invalidatePrefetch()
        playbackStore.restoreUpcomingQueue(with: receipt.previousUpcoming)
        receipt.isUndone = true
        messages[msgIndex].receipt = receipt
        if activeBannerReceiptID == receiptID {
            activeBannerReceiptID = nil
        }
        let undoReceipt = DJQueueReceipt(
            summary: "Undone",
            supportsUndo: false
        )
        messages.append(
            DJChatMessage(
                role: .receipt,
                text: undoReceipt.summary,
                receipt: undoReceipt
            )
        )
        AppLogStore.shared.log(
            "[DJMetric] Undid receipt '\(receipt.summary)' auto=\(receipt.isAutomatic)",
            level: .info,
            category: "DJ"
        )
    }

    func clearDirection() {
        direction = DJDirection()
        invalidatePrefetch()
    }

    func switchVibe() async {
        await launchCuratedSet(actionLabelPrefix: "Switched to")
    }

    private func launchCuratedSet(actionLabelPrefix: String) async {
        guard !isWorking else { return }
        isWorking = true
        workingStatusText = "Lining up a new set…"
        needsQueueContinueInput = false
        lastErrorMessage = nil
        defer { isWorking = false }

        do {
            prefetchTask?.cancel()
            prefetchTask = nil
            interludePrefetchTask?.cancel()
            interludePrefetchTask = nil
            setOrderOptimizationTask?.cancel()
            setOrderOptimizationTask = nil
            prefetchedIntroByFirstTrackID.removeAll()
            prefetchedInterludeByTrackID.removeAll()
            lastPrefetchedAnchorTrackID = nil
            lastInterludeAttemptTrackID = nil
            tracksSinceLastTalk = 0
            nextInterludeAfterTracks = Int.random(in: 4...5)

            let (candidates, sources) = await gatherTwoStepCandidates(isContinuation: false)
            let candidateAudioFeatures = await cachedFeatures(for: candidates)
            let plan = try await agent.planSet(
                candidates: candidates,
                candidateSources: sources,
                candidateFeatures: candidateAudioFeatures,
                direction: direction,
                recentThemes: recentThemes,
                currentTheme: currentTheme,
                isContinuation: false,
                sessionFeedback: sessionFeedback,
                nowPlaying: playbackStore.currentTrack,
                endpoint: effectiveLLMEndpoint,
                model: llmConfig.model,
                apiKey: effectiveLLMAPIKey
            )

            let plannedTracks = plan.trackIDs.compactMap { knownTracksByID[$0] }
            let tracks = DJTransitionPlanner.orderHarmonically(
                tracks: plannedTracks,
                anchor: nil,
                featuresByID: candidateAudioFeatures
            )
            guard let first = tracks.first else {
                throw DJAgentError.noValidTracksSelected
            }

            isActive = true
            playbackStore.isDJModeActive = true
            currentTheme = plan.theme
            currentSetTrackIDs = tracks.map(\.id)
            recordTheme(plan.theme)
            AppLogStore.shared.log(
                "Planned set '\(plan.theme)' (\(tracks.count) tracks): \(tracks.map { "\($0.title) — \($0.artist)" }.joined(separator: " | "))",
                level: .info,
                category: "DJ"
            )

            let allowVoice = shouldSpeakVoiceAudio
            let audio: Data? = allowVoice && !plan.introScript.isEmpty ? await synthesizeVoiceQuietly(text: plan.introScript) : nil
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            playbackStore.play(track: first, fromQueue: tracks, startingAt: 0, startRadio: false, fromDJ: true)
            scheduleBoundedHarmonicOrdering(anchorTrack: first)

            let receiptSummary = "\(actionLabelPrefix) \(tracks.count)-track set"
            let receipt = DJQueueReceipt(
                summary: receiptSummary,
                tracksAdded: tracks,
                previousUpcoming: previousUpcoming,
                isAutomatic: false,
                supportsUndo: false
            )
            messages.append(DJChatMessage(role: .receipt, text: receiptSummary, receipt: receipt))
            if !plan.introScript.isEmpty {
                messages.append(
                    DJChatMessage(
                        role: .assistant,
                        text: plan.introScript
                    )
                )
                presentTakeoverIfEligible(line: plan.introScript, triggerKind: .segmentStart)
                playbackStore.surfaceDJLockScreenLine(plan.introScript)
            }
            if let audio {
                speakAudio(audio, spokenLine: plan.introScript)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            AppLogStore.shared.log("DJ set start failed: \(error.localizedDescription)", level: .warning, category: "DJ")
        }
    }

    func handleTrackStarted(_ track: Track) {
        guard isActive else { return }
        recordPlayedTrackID(track.id)
        if let entry = prefetchedIntroByFirstTrackID.removeValue(forKey: track.id) {
            currentTheme = entry.plan.theme
            currentSetTrackIDs = entry.trackIDs
            recordTheme(entry.plan.theme)
            tracksSinceLastTalk = 0
            nextInterludeAfterTracks = Int.random(in: 3...5)
            lastInterludeAttemptTrackID = nil
            prefetchedInterludeByTrackID.removeAll()

            if !entry.plan.introScript.isEmpty {
                if isUserReplyingOrTyping {
                    deferredTrackIntro = (entry.plan.introScript, entry.plan.theme, true)
                } else {
                    messages.append(
                        DJChatMessage(
                            role: .assistant,
                            text: entry.plan.introScript
                        )
                    )
                    presentTakeoverIfEligible(line: entry.plan.introScript, triggerKind: .segmentStart)
                    playbackStore.surfaceDJLockScreenLine(entry.plan.introScript)
                }
            }
            if shouldSpeakVoiceAudio, let audio = entry.audio {
                speakAudio(audio, spokenLine: entry.plan.introScript)
            }
            scheduleBoundedHarmonicOrdering(anchorTrack: track)
        } else if let interlude = prefetchedInterludeByTrackID.removeValue(forKey: track.id) {
            tracksSinceLastTalk = 0
            nextInterludeAfterTracks = Int.random(in: 3...5)

            if !interlude.script.isEmpty {
                if isUserReplyingOrTyping {
                    deferredTrackIntro = (interlude.script, "", false)
                } else {
                    messages.append(
                        DJChatMessage(
                            role: .assistant,
                            text: interlude.script
                        )
                    )
                    presentTakeoverIfEligible(line: interlude.script, triggerKind: .midSetInterlude)
                    playbackStore.surfaceDJLockScreenLine(interlude.script)
                }
            }
            if shouldSpeakVoiceAudio, let audio = interlude.audio {
                speakAudio(audio, spokenLine: interlude.script)
            }
        } else {
            tracksSinceLastTalk += 1
        }
        if playbackStore.queueState.upNext.isEmpty,
           playbackStore.playbackState.duration > 0,
           playbackStore.playbackState.duration - playbackStore.playbackState.position <= 45 {
            handleQueueEndApproaching(for: track)
        }
    }

    func handleCrossfadeStarting(upcomingTrack: Track, fadeDuration: TimeInterval) {
        guard isActive else { return }
        if shouldSpeakVoiceAudio,
           var entry = prefetchedIntroByFirstTrackID[upcomingTrack.id],
           let audio = entry.audio {
            entry.audio = nil
            prefetchedIntroByFirstTrackID[upcomingTrack.id] = entry
            speakAudio(audio, spokenLine: entry.plan.introScript)
        } else if shouldSpeakVoiceAudio,
                  var interlude = prefetchedInterludeByTrackID[upcomingTrack.id],
                  let audio = interlude.audio {
            interlude.audio = nil
            prefetchedInterludeByTrackID[upcomingTrack.id] = interlude
            speakAudio(audio, spokenLine: interlude.script)
        }
    }

    func handleTrackSkipped(_ track: Track, position: TimeInterval, duration: TimeInterval) {
        guard isActive else { return }
        lastManualSkipAt = Date()
        dismissTakeover(byUser: false)
        let isQuickSkip = position < 15.0 && (duration <= 0 || position < max(0, duration - 10.0))
        guard isQuickSkip else { return }
        sessionSkippedTracks.removeAll { $0.id == track.id }
        sessionSkippedTracks.append(track)
        if sessionSkippedTracks.count > 8 {
            sessionSkippedTracks.removeFirst(sessionSkippedTracks.count - 8)
        }
        AppLogStore.shared.log(
            "Feedback quick-skip at \(Int(position.rounded()))s: \(track.title) — \(track.artist)",
            level: .info,
            category: "DJ"
        )
    }

    func handleTrackRated(_ track: Track, rating: TrackRating) {
        guard isActive else { return }
        switch rating {
        case .liked:
            sessionDislikedTracks.removeAll { $0.id == track.id }
            sessionSkippedTracks.removeAll { $0.id == track.id }
            sessionLikedTracks.removeAll { $0.id == track.id }
            sessionLikedTracks.append(track)
            if sessionLikedTracks.count > 8 {
                sessionLikedTracks.removeFirst(sessionLikedTracks.count - 8)
            }
            AppLogStore.shared.log(
                "Feedback liked: \(track.title) — \(track.artist)",
                level: .info,
                category: "DJ"
            )
        case .disliked:
            sessionLikedTracks.removeAll { $0.id == track.id }
            sessionDislikedTracks.removeAll { $0.id == track.id }
            sessionDislikedTracks.append(track)
            if sessionDislikedTracks.count > 8 {
                sessionDislikedTracks.removeFirst(sessionDislikedTracks.count - 8)
            }
            AppLogStore.shared.log(
                "Feedback disliked: \(track.title) — \(track.artist)",
                level: .info,
                category: "DJ"
            )
        case .indifferent:
            break
        }
    }

    func handleProgress(track: Track, position: TimeInterval, duration: TimeInterval) {
        guard isActive, duration > 0 else { return }

        // Only act autonomously when the queue is actually running out on the final track.
        if playbackStore.queueState.upNext.isEmpty {
            if duration - position <= 42 || position >= 8 {
                handleQueueEndApproaching(for: track)
            }
            return
        }

        let needInterludeContent = shouldSpeakVoiceAudio || voiceConfig.takeoverFrequency == .everyFewTracks
        if needInterludeContent,
           track.id != currentSetTrackIDs.last,
           duration - position <= 40,
           tracksSinceLastTalk + 1 >= nextInterludeAfterTracks,
           interludePrefetchTask == nil,
           let nextTrack = playbackStore.queueState.nextItem?.track,
           lastInterludeAttemptTrackID != nextTrack.id,
           prefetchedIntroByFirstTrackID[nextTrack.id] == nil,
           prefetchedInterludeByTrackID[nextTrack.id] == nil {
            lastInterludeAttemptTrackID = nextTrack.id
            let afterNext = playbackStore.queueState.upNext.dropFirst().first?.track
            interludePrefetchTask = Task { [weak self] in
                guard let self else { return }
                defer { self.interludePrefetchTask = nil }
                await self.prefetchInterlude(
                    previousTrack: track,
                    upcomingTrack: nextTrack,
                    nextAfterThat: afterNext
                )
            }
        }
    }

    func sendMessage(_ rawText: String, viaVoice: Bool = false) async {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isChatBusy else { return }

        isChatBusy = true
        workingStatusText = viaVoice ? "On it, checking the mix…" : "Lining up changes…"
        needsQueueContinueInput = false
        lastUserSteeringAt = Date()
        lastErrorMessage = nil
        messages.append(DJChatMessage(role: .user, text: trimmed))
        defer { isChatBusy = false }

        registerTracks(playbackStore.queueState.items.map(\.track))

        let priorHistory = Array(messages.dropLast())
        let snapshot = buildLiveStateSummary()

        do {
            let result = try await agent.chat(
                userMessage: trimmed,
                history: priorHistory,
                liveStateSummary: snapshot,
                endpoint: effectiveLLMEndpoint,
                model: llmConfig.model,
                apiKey: effectiveLLMAPIKey
            ) { [weak self] toolName, args in
                guard let self else { return #"{"error":"unavailable"}"# }
                return await self.executeTool(name: toolName, args: args)
            }

            messages.append(
                DJChatMessage(
                    role: .assistant,
                    text: result.reply,
                    actionSummaries: result.actions
                )
            )
            playbackStore.surfaceDJLockScreenLine(result.reply)

            if shouldSpeakVoiceAudio,
               voiceConfig.speakChatReplies,
               let audio = await synthesizeVoiceQuietly(text: result.reply) {
                speakAudio(audio, spokenLine: result.reply)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            messages.append(
                DJChatMessage(
                    role: .assistant,
                    text: "Sorry, I hit an error: \(error.localizedDescription)"
                )
            )
        }
    }

    func testVoice() async -> Result<Void, Error> {
        isTestingVoice = true
        speechAudioLevel = 0
        lastErrorMessage = nil
        defer {
            isTestingVoice = false
            speechAudioLevel = 0
        }

        do {
            guard let provider = makeVoiceProvider() else {
                throw DJVoiceError.missingModel
            }
            let audio = try await provider.synthesize(
                text: "Hey there, this is Kanagawa DJ coming in loud and clear."
            )
            try await playbackStore.playDJVoice(data: audio, duckMusic: voiceConfig.duckMusic) { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.isTestingVoice else { return }
                    self.speechAudioLevel = level
                }
            }
            return .success(())
        } catch {
            lastErrorMessage = error.localizedDescription
            return .failure(error)
        }
    }

    func importReferenceAudio(from sourceURL: URL) throws -> String {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = appSupport.appendingPathComponent("Kanagawa/DJ", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.isEmpty ? "wav" : sourceURL.pathExtension
        let destination = folder.appendingPathComponent("reference-voice.\(ext)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        voiceConfig.referenceAudioPath = destination.path
        return destination.path
    }

    func clearReferenceAudio() {
        if let existing = voiceConfig.referenceAudioPath {
            try? FileManager.default.removeItem(atPath: existing)
        }
        voiceConfig.referenceAudioPath = nil
    }

    func resetSessionChat() {
        messages.removeAll()
        direction = DJDirection()
    }

    // MARK: - Prefetch & Voice

    private func prefetchInterlude(
        previousTrack: Track,
        upcomingTrack: Track,
        nextAfterThat: Track?
    ) async {
        do {
            let script = try await agent.planInterlude(
                previousTrack: previousTrack,
                upcomingTrack: upcomingTrack,
                nextAfterThat: nextAfterThat,
                theme: currentTheme,
                direction: direction,
                endpoint: effectiveLLMEndpoint,
                model: llmConfig.model,
                apiKey: effectiveLLMAPIKey
            )
            guard !Task.isCancelled else { return }
            if script.isEmpty {
                tracksSinceLastTalk = 0
                nextInterludeAfterTracks = Int.random(in: 4...5)
                AppLogStore.shared.log(
                    "Interlude skipped before '\(upcomingTrack.title)' (letting music breathe)",
                    level: .info,
                    category: "DJ"
                )
                return
            }
            AppLogStore.shared.log(
                "Interlude queued before '\(upcomingTrack.title)': \"\(script)\"",
                level: .info,
                category: "DJ"
            )
            let audio = shouldSpeakVoiceAudio ? await synthesizeVoiceQuietly(text: script) : nil
            guard !Task.isCancelled else { return }
            prefetchedInterludeByTrackID.removeAll()
            prefetchedInterludeByTrackID[upcomingTrack.id] = (script: script, audio: audio)
        } catch {
            AppLogStore.shared.log("DJ interlude prefetch failed: \(error.localizedDescription)", level: .warning, category: "DJ")
        }
    }

    private func handleQueueEndApproaching(for track: Track) {
        guard isActive,
              prefetchTask == nil,
              playbackStore.queueState.upNext.isEmpty,
              prefetchedIntroByFirstTrackID.isEmpty else {
            return
        }
        if voiceConfig.autoContinueWhenQueueEnds {
            scheduleNextSetPrefetchIfNeeded(for: track)
        } else if lastPrefetchedAnchorTrackID != track.id {
            lastPrefetchedAnchorTrackID = track.id
            needsQueueContinueInput = true
        }
    }

    private func scheduleNextSetPrefetchIfNeeded(for track: Track, forcePromptOverride: Bool = false) {
        guard isActive,
              prefetchTask == nil,
              playbackStore.queueState.upNext.isEmpty,
              prefetchedIntroByFirstTrackID.isEmpty,
              (forcePromptOverride || lastPrefetchedAnchorTrackID != track.id) else {
            return
        }
        lastPrefetchedAnchorTrackID = track.id
        workingStatusText = "Queue ending, lining up more…"
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            defer { self.prefetchTask = nil }
            await self.prefetchNextSet(currentTrack: track)
        }
    }

    private func prefetchNextSet(currentTrack: Track) async {
        isPrefetchingNextSet = true
        workingStatusText = "Queue ending, lining up more…"
        defer { isPrefetchingNextSet = false }

        let sessionExcluded = Set(sessionPlayedTrackIDs).union(currentSetTrackIDs).union([currentTrack.id])
        let currentSetExcluded = Set(currentSetTrackIDs).union([currentTrack.id])

        do {
            let (rawCandidates, sources) = await gatherTwoStepCandidates(
                isContinuation: true,
                anchorTrack: currentTrack
            )
            guard !Task.isCancelled else { return }

            let sessionFresh = rawCandidates.filter { !sessionExcluded.contains($0.id) }
            let setFresh = rawCandidates.filter { !currentSetExcluded.contains($0.id) }
            let candidates: [Track] = if sessionFresh.count >= 4 {
                sessionFresh
            } else if setFresh.count >= 4 {
                setFresh
            } else {
                rawCandidates
            }

            let candidateAudioFeatures = await cachedFeatures(for: candidates)
            let plan = try await agent.planSet(
                candidates: candidates,
                candidateSources: sources,
                candidateFeatures: candidateAudioFeatures,
                direction: direction,
                recentThemes: recentThemes,
                currentTheme: currentTheme,
                isContinuation: true,
                sessionFeedback: sessionFeedback,
                nowPlaying: currentTrack,
                endpoint: effectiveLLMEndpoint,
                model: llmConfig.model,
                apiKey: effectiveLLMAPIKey
            )
            guard !Task.isCancelled else { return }

            let plannedTracks = plan.trackIDs.compactMap { knownTracksByID[$0] }
            let tracks = DJTransitionPlanner.orderHarmonically(
                tracks: plannedTracks,
                anchor: nil,
                featuresByID: candidateAudioFeatures
            )
            guard let first = tracks.first else { return }

            // Never clobber user-queued tracks if the user added items while prefetching.
            guard playbackStore.queueState.upNext.isEmpty else { return }
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            prefetchedIntroByFirstTrackID.removeAll()
            prefetchedIntroByFirstTrackID[first.id] = (plan: plan, trackIDs: tracks.map(\.id), audio: nil)
            playbackStore.appendToQueue(tracks, djOwned: true)
            recordQueueReceipt(
                summary: "Added \(tracks.count) tracks in the same vibe",
                tracksAdded: tracks,
                previousUpcoming: previousUpcoming,
                isAutomatic: true
            )
            AppLogStore.shared.log(
                "Prefetched set '\(plan.theme)' (\(tracks.count) tracks): \(tracks.map { "\($0.title) — \($0.artist)" }.joined(separator: " | "))",
                level: .info,
                category: "DJ"
            )

            guard shouldSpeakVoiceAudio, !plan.introScript.isEmpty else { return }
            let audio = await synthesizeVoiceQuietly(text: plan.introScript)
            guard !Task.isCancelled else { return }

            if var pending = prefetchedIntroByFirstTrackID[first.id] {
                pending.audio = audio
                prefetchedIntroByFirstTrackID[first.id] = pending
            } else if playbackStore.currentTrack?.id == first.id,
                      playbackStore.playbackState.position < 8,
                      !isSpeaking,
                      let audio {
                speakAudio(audio, spokenLine: plan.introScript)
            }
        } catch {
            AppLogStore.shared.log("DJ prefetch failed, falling back to Up Next radio: \(error.localizedDescription)", level: .warning, category: "DJ")
            guard !Task.isCancelled,
                  playbackStore.queueState.upNext.isEmpty,
                  let fallback = try? await playbackStore.backend.fetchUpNext(
                      videoID: currentTrack.id,
                      playlistID: currentTrack.radioPlaylistID
                  ) else {
                return
            }
            let cleanFallback = filterCleanMusicTracks(fallback)
            let sessionFiltered = cleanFallback.filter { !sessionExcluded.contains($0.id) }
            let chosenPool = sessionFiltered.isEmpty
                ? cleanFallback.filter { !currentSetExcluded.contains($0.id) }
                : sessionFiltered
            let nextTracks = Array(chosenPool.prefix(5))
            guard !nextTracks.isEmpty, !Task.isCancelled, playbackStore.queueState.upNext.isEmpty else { return }
            registerTracks(nextTracks)
            currentSetTrackIDs = nextTracks.map(\.id)
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            playbackStore.appendToQueue(nextTracks, djOwned: true)
            recordQueueReceipt(
                summary: "Added \(nextTracks.count) tracks in the same vibe",
                tracksAdded: nextTracks,
                previousUpcoming: previousUpcoming,
                isAutomatic: true
            )
        }
    }

    private func makeVoiceProvider() -> (any DJVoiceProvider)? {
        switch voiceConfig.provider {
        case .none:
            return nil
        case .openRouter:
            return OpenRouterVoiceProvider(
                apiKey: effectiveOpenRouterVoiceAPIKey,
                model: voiceConfig.openRouterModel
            )
        case .fishAudioNative:
            return FishAudioNativeVoiceProvider(
                apiKey: fishAudioAPIKey,
                referenceID: voiceConfig.fishReferenceID,
                referenceAudioPath: voiceConfig.referenceAudioPath,
                referenceTranscript: voiceConfig.referenceTranscript
            )
        case .gradium:
            return GradiumVoiceProvider(
                apiKey: gradiumAPIKey,
                voiceID: voiceConfig.gradiumVoiceID,
                baseURL: voiceConfig.gradiumEndpoint
            )
        case .inworld:
            return InworldVoiceProvider(
                apiKey: inworldAPIKey,
                voiceID: voiceConfig.inworldVoiceID,
                modelID: voiceConfig.inworldModelID
            )
        case .pocketTTS:
            return PocketTTSVoiceProvider(
                voiceIndex: voiceConfig.pocketTTSVoiceIndex,
                useReferenceAudio: voiceConfig.pocketTTSUseReferenceAudio,
                referenceAudioPath: voiceConfig.pocketTTSReferenceAudioPath
            )
        }
    }

    func refreshInworldVoices() async -> Result<[InworldVoice], Error> {
        isLoadingInworldVoices = true
        defer { isLoadingInworldVoices = false }
        do {
            let provider = InworldVoiceProvider(
                apiKey: inworldAPIKey,
                voiceID: voiceConfig.inworldVoiceID,
                modelID: voiceConfig.inworldModelID
            )
            let voices = try await provider.fetchVoices()
            inworldVoices = voices
            return .success(voices)
        } catch {
            return .failure(error)
        }
    }

    func cloneInworldVoice(from fileURL: URL) async -> Result<String, Error> {
        isCloningInworldVoice = true
        defer { isCloningInworldVoice = false }
        do {
            let provider = InworldVoiceProvider(
                apiKey: inworldAPIKey,
                voiceID: voiceConfig.inworldVoiceID,
                modelID: voiceConfig.inworldModelID
            )
            let voiceID = try await provider.cloneVoice(
                displayName: voiceConfig.inworldCloneName,
                langCode: voiceConfig.inworldCloneLangCode,
                audioFileURL: fileURL
            )
            voiceConfig.inworldVoiceID = voiceID
            return .success(voiceID)
        } catch {
            return .failure(error)
        }
    }

    func refreshPocketTTSModelStatus() {
        pocketTTSModelInstalled = PocketTTSModelManager.isInstalled()
        installedPocketTTSVariant = PocketTTSModelManager.installedVariant()
        pocketTTSModelBytes = PocketTTSModelManager.installedByteCount()
    }

    func downloadPocketTTSModel() async -> Result<Void, Error> {
        guard !isDownloadingPocketTTSModel else { return .success(()) }
        isDownloadingPocketTTSModel = true
        pocketTTSDownloadProgress = 0
        pocketTTSDownloadLabel = "Starting…"
        defer {
            isDownloadingPocketTTSModel = false
            refreshPocketTTSModelStatus()
        }

        do {
            await PocketTTSRuntimeCache.shared.unload()
            try await PocketTTSModelManager.downloadModel(
                variant: voiceConfig.pocketTTSModelVariant,
                huggingFaceToken: huggingFaceToken
            ) { [weak self] progress, label in
                Task { @MainActor in
                    self?.pocketTTSDownloadProgress = progress
                    self?.pocketTTSDownloadLabel = label
                }
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func deletePocketTTSModel() async {
        await PocketTTSRuntimeCache.shared.unload()
        try? PocketTTSModelManager.deleteModel()
        refreshPocketTTSModelStatus()
    }

    func importPocketTTSReferenceAudio(from sourceURL: URL) throws -> String {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let audioFile = try AVAudioFile(forReading: sourceURL)
        let sourceFormat = audioFile.processingFormat
        let sourceFrameCount = AVAudioFrameCount(audioFile.length)
        guard sourceFrameCount > 0,
              let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceFrameCount) else {
            throw DJVoiceError.unreadableReferenceAudio
        }
        try audioFile.read(into: sourceBuffer)

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 24_000,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw DJVoiceError.unreadableReferenceAudio
        }

        let ratio = 24_000.0 / sourceFormat.sampleRate
        let outputCapacity = max(AVAudioFrameCount(ceil(Double(sourceBuffer.frameLength) * ratio)) + 512, 512)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            throw DJVoiceError.unreadableReferenceAudio
        }

        final class InputBox: @unchecked Sendable {
            var buffer: AVAudioPCMBuffer?
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let box = InputBox(sourceBuffer)
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if let next = box.buffer {
                box.buffer = nil
                outStatus.pointee = .haveData
                return next
            }
            outStatus.pointee = .endOfStream
            return nil
        }
        if status == .error, let conversionError {
            throw conversionError
        }
        guard let channelData = outputBuffer.floatChannelData?[0], outputBuffer.frameLength > 0 else {
            throw DJVoiceError.unreadableReferenceAudio
        }

        let samples = Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
        let wavData = PCMToWAVEncoder.encode(samples: samples, sampleRate: 24_000, channels: 1)

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = appSupport.appendingPathComponent("Kanagawa/DJ", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let destination = folder.appendingPathComponent("pocket-reference.wav")
        try wavData.write(to: destination, options: .atomic)
        voiceConfig.pocketTTSReferenceAudioPath = destination.path
        voiceConfig.pocketTTSUseReferenceAudio = true
        return destination.path
    }

    func clearPocketTTSReferenceAudio() {
        if let existing = voiceConfig.pocketTTSReferenceAudioPath {
            try? FileManager.default.removeItem(atPath: existing)
        }
        voiceConfig.pocketTTSReferenceAudioPath = nil
        voiceConfig.pocketTTSUseReferenceAudio = false
    }

    func refreshGradiumVoices() async -> Result<[GradiumVoice], Error> {
        isLoadingGradiumVoices = true
        defer { isLoadingGradiumVoices = false }
        do {
            let provider = GradiumVoiceProvider(
                apiKey: gradiumAPIKey,
                voiceID: voiceConfig.gradiumVoiceID,
                baseURL: voiceConfig.gradiumEndpoint
            )
            let voices = try await provider.fetchVoices()
            gradiumVoices = voices
            return .success(voices)
        } catch {
            return .failure(error)
        }
    }

    private func synthesizeVoiceQuietly(text: String) async -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let provider = makeVoiceProvider() else { return nil }
        do {
            return try await provider.synthesize(text: trimmed)
        } catch {
            AppLogStore.shared.log("DJ voice synthesis failed: \(error.localizedDescription)", level: .warning, category: "DJ")
            return nil
        }
    }

    private func speakAudio(_ data: Data, spokenLine: String = "") {
        voiceTask?.cancel()
        let duck = voiceConfig.duckMusic
        isSpeaking = true
        activeSpokenLine = spokenLine
        speechAudioLevel = 0
        voiceTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isSpeaking = false
                self.speechAudioLevel = 0
                self.activeSpokenLine = ""
            }
            do {
                try await self.playbackStore.playDJVoice(data: data, duckMusic: duck) { [weak self] level in
                    Task { @MainActor [weak self] in
                        guard let self, self.isSpeaking else { return }
                        self.speechAudioLevel = level
                    }
                }
            } catch {
                AppLogStore.shared.log("DJ voice playback failed: \(error.localizedDescription)", level: .warning, category: "DJ")
            }
        }
    }

    private func recordQueueReceipt(
        summary: String,
        tracksAdded: [Track] = [],
        tracksRemoved: [Track] = [],
        previousUpcoming: [QueueItem],
        isAutomatic: Bool
    ) {
        let receipt = DJQueueReceipt(
            summary: summary,
            tracksAdded: tracksAdded,
            tracksRemoved: tracksRemoved,
            previousUpcoming: previousUpcoming,
            isAutomatic: isAutomatic,
            supportsUndo: true
        )
        messages.append(
            DJChatMessage(
                role: .receipt,
                text: summary,
                receipt: receipt
            )
        )
        activeBannerReceiptID = receipt.id
        bannerClearTask?.cancel()
        let targetID = receipt.id
        bannerClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(16))
            guard let self, !Task.isCancelled else { return }
            if self.activeBannerReceiptID == targetID {
                self.activeBannerReceiptID = nil
            }
        }
    }

    private func presentTakeoverIfEligible(line: String, triggerKind: DJPlayerTakeover.TriggerKind) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isActive else { return }

        switch voiceConfig.takeoverFrequency {
        case .off:
            return
        case .endOfSegment:
            guard triggerKind == .segmentStart else { return }
        case .everyFewTracks:
            break
        }

        let now = Date()
        if let lastSkip = lastManualSkipAt, now.timeIntervalSince(lastSkip) < 20 {
            return
        }
        if triggerKind == .midSetInterlude,
           let lastSteer = lastUserSteeringAt,
           now.timeIntervalSince(lastSteer) < 20 {
            return
        }

        let isFirstRun = !UserDefaults.standard.bool(forKey: Self.firstTakeoverShownKey)
        let takeover = DJPlayerTakeover(
            line: trimmed,
            isFirstRun: isFirstRun,
            triggerKind: triggerKind
        )

        if playbackStore.isAdjustingPlayerControls || isUserReplyingOrTyping || isPlayerMenuOpen {
            pendingTakeover = takeover
            return
        }

        activateTakeover(takeover)
    }

    private func flushPendingTakeoverIfReady() {
        guard let pending = pendingTakeover,
              !playbackStore.isAdjustingPlayerControls,
              !isUserReplyingOrTyping,
              !isPlayerMenuOpen else {
            return
        }
        pendingTakeover = nil
        activateTakeover(pending)
    }

    private func flushDeferredTrackIntroIfNeeded() {
        guard !isUserReplyingOrTyping, let deferred = deferredTrackIntro else { return }
        deferredTrackIntro = nil
        messages.append(
            DJChatMessage(
                role: .receipt,
                text: deferred.text,
                receipt: DJQueueReceipt(summary: deferred.text, supportsUndo: false)
            )
        )
    }

    private func activateTakeover(_ takeover: DJPlayerTakeover) {
        if takeover.isFirstRun {
            UserDefaults.standard.set(true, forKey: Self.firstTakeoverShownKey)
        }
        activeTakeover = takeover
        takeoverDismissTask?.cancel()
        let displayDuration: TimeInterval = takeover.isFirstRun ? 8.5 : 5.5
        let targetID = takeover.id
        takeoverDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(displayDuration))
            guard let self, !Task.isCancelled else { return }
            if self.activeTakeover?.id == targetID, !self.isSpeaking {
                self.activeTakeover = nil
            } else if self.activeTakeover?.id == targetID {
                try? await Task.sleep(for: .seconds(2.5))
                if self.activeTakeover?.id == targetID {
                    self.activeTakeover = nil
                }
            }
        }
    }

    // MARK: - Candidates & Tools

    private func loadHomeFeedShelves(forceRefresh: Bool = false) async -> [BrowseShelf] {
        if !forceRefresh && !cachedHomeShelves.isEmpty {
            return cachedHomeShelves
        }

        guard let firstPage = try? await playbackStore.backend.fetchHomeFeedPage(continuation: nil) else {
            return cachedHomeShelves
        }
        if !firstPage.chips.isEmpty {
            cachedMoodChips = firstPage.chips
        }

        var shelves = firstPage.shelves
        if let continuation = firstPage.continuation, !continuation.isEmpty,
           let nextPage = try? await playbackStore.backend.fetchHomeFeedPage(continuation: continuation) {
            shelves.append(contentsOf: nextPage.shelves)
        }

        if !shelves.isEmpty {
            cachedHomeShelves = shelves
        }
        return shelves
    }

    private func gatherTwoStepCandidates(
        isContinuation: Bool = false,
        anchorTrack: Track? = nil
    ) async -> (tracks: [Track], sources: [String: String]) {
        let history = libraryStore.recentPlayHistory(limit: 15)
        let liked = libraryStore.savedLikedTracks(limit: 15)
        let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
        let anchor = anchorTrack ?? playbackStore.currentTrack

        let homeShelves = await loadHomeFeedShelves()
        let homeSeeds = DJCuratorFilter.extractPersonalizedSeeds(
            from: homeShelves,
            avoidArtists: direction.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )

        guard let strategy = try? await agent.chooseSeedStrategy(
            recentTracks: history,
            likedTracks: liked,
            moodChips: cachedMoodChips,
            homePlaylists: homeSeeds.playlists,
            homeAlbums: homeSeeds.albums,
            hasPersonalizedHomeTracks: !homeSeeds.tracks.isEmpty,
            direction: direction,
            recentThemes: recentThemes,
            currentTheme: currentTheme,
            isContinuation: isContinuation,
            sessionFeedback: sessionFeedback,
            nowPlaying: anchor,
            endpoint: effectiveLLMEndpoint,
            model: llmConfig.model,
            apiKey: effectiveLLMAPIKey
        ) else {
            return await gatherCandidates(bucket: nextBucketIndex())
        }

        AppLogStore.shared.log("Seed strategy: \(strategy.label)", level: .info, category: "DJ")

        var collected: [Track] = []
        var sources: [String: String] = [:]
        var seen = Set<String>()

        func add(_ tracks: [Track], label: String) {
            for track in filterCleanMusicTracks(tracks, allowCoversAndRemixes: allowCovers) where !seen.contains(track.id) {
                seen.insert(track.id)
                collected.append(track)
                sources[track.id] = label
            }
        }

        switch strategy {
        case let .homePlaylist(browseID, label):
            if let detail = try? await playbackStore.backend.fetchAlbum(browseID: browseID) {
                add(detail.tracks, label: "mix:\(label)")
            }
        case let .homeAlbum(browseID, label):
            if let detail = try? await playbackStore.backend.fetchAlbum(browseID: browseID) {
                add(detail.tracks, label: "album:\(label)")
            }
            for item in homeSeeds.tracks.shuffled().prefix(10) {
                add([item.track], label: "for-you:\(item.shelfTitle)")
            }
        case .personalizedHome:
            for item in homeSeeds.tracks {
                add([item.track], label: "for-you:\(item.shelfTitle)")
            }
            if collected.count < 10 {
                if let playlist = homeSeeds.playlists.randomElement(),
                   let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                    add(detail.tracks, label: "mix:\(playlist.title)")
                } else if let album = homeSeeds.albums.randomElement(),
                          let detail = try? await playbackStore.backend.fetchAlbum(browseID: album.id) {
                    add(detail.tracks, label: "album:\(album.title)")
                }
            }
        case let .moodChip(params, label):
            if let page = try? await playbackStore.backend.fetchHomeFeedPage(params: params, continuation: nil) {
                let moodTracks = DJCuratorFilter.extractNonExcludedTracks(
                    from: page.shelves,
                    avoidArtists: direction.avoidArtists,
                    allowCoversAndRemixes: allowCovers
                )
                add(moodTracks, label: "mood:\(label)")
            }
        case let .trackRadio(trackID, label):
            if let upNext = try? await playbackStore.backend.fetchUpNext(videoID: trackID, playlistID: nil) {
                add(upNext, label: "radio:\(label)")
            }
        case let .search(query, label):
            let queryAllowsCovers = allowCovers || DJCuratorFilter.isCoverOrRemixOrEdit(title: query, artist: "")
            if let results = try? await playbackStore.backend.searchSongs(query: query, audioTracksOnly: true) {
                for track in filterCleanMusicTracks(results, allowCoversAndRemixes: queryAllowsCovers) where !seen.contains(track.id) {
                    seen.insert(track.id)
                    collected.append(track)
                    sources[track.id] = "search:\(label)"
                }
            }
        case let .likedRediscovery(label):
            add(libraryStore.savedLikedTracks(limit: 30).shuffled(), label: "liked:\(label)")
        case let .recentMix(label):
            add(libraryStore.recentPlayHistory(limit: 25), label: "recent:\(label)")
        }

        if isContinuation, collected.count < 6, let anchor {
            if let upNext = try? await playbackStore.backend.fetchUpNext(
                videoID: anchor.id,
                playlistID: anchor.radioPlaylistID
            ) {
                add(upNext, label: "radio:\(anchor.artist)")
            }
        }

        if collected.count < 6 {
            let supplement = await gatherCandidates(bucket: nextBucketIndex())
            for track in supplement.tracks {
                add([track], label: supplement.sources[track.id] ?? "pool")
            }
        }

        registerTracks(collected)
        return (collected, sources)
    }

    private func nextBucketIndex() -> Int {
        let idx = sourceBucketIndex
        sourceBucketIndex = (sourceBucketIndex + 1) % 4
        return idx
    }

    private func cachedFeatures(for tracks: [Track]) async -> [String: TrackAudioFeatures] {
        var result: [String: TrackAudioFeatures] = [:]
        for track in tracks.prefix(40) {
            if let features = await TrackAudioFeaturesCache.shared.features(for: track.id) {
                result[track.id] = features
            }
        }
        return result
    }

    private func scheduleBoundedHarmonicOrdering(anchorTrack: Track) {
        setOrderOptimizationTask?.cancel()
        // Never reorder tracks queued manually by the user.
        let djPrefix = playbackStore.queueState.upNext.prefix { $0.isDJOwned }
        let window = Array(djPrefix.prefix(3).map(\.track))
        guard isActive, window.count >= 2 else { return }

        setOrderOptimizationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.setOrderOptimizationTask = nil }

            var featuresByID: [String: TrackAudioFeatures] = [:]
            for track in window {
                guard !Task.isCancelled else { return }
                if let cached = await TrackAudioFeaturesCache.shared.features(for: track.id) {
                    featuresByID[track.id] = cached
                    continue
                }
                let stream: ResolvedStream?
                if let local = self.playbackStore.localDownloadLookup?(track.id) {
                    stream = ResolvedStream(
                        trackID: track.id,
                        url: local.fileURL,
                        itag: local.itag,
                        container: local.container,
                        mimeType: local.container == .webmOpus ? "audio/webm" : "audio/mp4",
                        bitrate: local.bitrate,
                        duration: local.duration,
                        loudnessDb: local.loudnessDb,
                        clientName: "Offline",
                        expiresAt: .distantFuture
                    )
                } else {
                    stream = try? await self.playbackStore.backend.resolveStream(for: track.id, forceRefresh: false)
                }
                guard !Task.isCancelled, let stream else { continue }
                if let analyzed = await self.playbackStore.analyzeStreamFeatures(stream) {
                    featuresByID[track.id] = analyzed
                }
            }

            let anchorFeatures = await TrackAudioFeaturesCache.shared.features(for: anchorTrack.id)
            guard !Task.isCancelled,
                  self.isActive,
                  self.playbackStore.currentTrack?.id == anchorTrack.id,
                  self.prefetchedInterludeByTrackID[window[0].id] == nil else {
                return
            }
            let dur = self.playbackStore.playbackState.duration
            let pos = self.playbackStore.playbackState.position
            if dur > 0, (dur - pos) <= 18.0 {
                return
            }

            let reordered = DJTransitionPlanner.orderHarmonically(
                tracks: window,
                anchor: anchorFeatures,
                featuresByID: featuresByID
            )
            if reordered.map(\.id) != window.map(\.id),
               self.playbackStore.reorderUpcomingPrefix(with: reordered) {
                let prefixCount = max(0, self.currentSetTrackIDs.count - 1)
                self.currentSetTrackIDs = [anchorTrack.id] + self.playbackStore.queueState.upNext.prefix(prefixCount).map(\.track.id)
                AppLogStore.shared.log(
                    "Reordered next \(reordered.count) tracks for flow: \(window.map(\.title).joined(separator: " -> ")) => \(reordered.map(\.title).joined(separator: " -> "))",
                    level: .info,
                    category: "DJ"
                )
            }
        }
    }

    private func recordTheme(_ theme: String) {
        recentThemes.append(theme)
        if recentThemes.count > 6 {
            recentThemes.removeFirst(recentThemes.count - 6)
        }
    }

    private func recordPlayedTrackID(_ id: String) {
        guard !id.isEmpty, sessionPlayedTrackIDs.last != id else { return }
        sessionPlayedTrackIDs.removeAll { $0 == id }
        sessionPlayedTrackIDs.append(id)
        if sessionPlayedTrackIDs.count > 40 {
            sessionPlayedTrackIDs.removeFirst(sessionPlayedTrackIDs.count - 40)
        }
    }

    private func registerTracks(_ tracks: [Track]) {
        for track in tracks {
            knownTracksByID[track.id] = track
        }
    }

    private func gatherCandidates(bucket: Int) async -> (tracks: [Track], sources: [String: String]) {
        var collected: [Track] = []
        var sources: [String: String] = [:]
        var seen = Set<String>()
        let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)

        func add(_ tracks: [Track], label: String) {
            for track in filterCleanMusicTracks(tracks, allowCoversAndRemixes: allowCovers) where !seen.contains(track.id) {
                seen.insert(track.id)
                collected.append(track)
                sources[track.id] = label
            }
        }

        let history = libraryStore.recentPlayHistory(limit: 15)
        let liked = libraryStore.savedLikedTracks(limit: 15)
        let homeShelves = await loadHomeFeedShelves()
        let homeSeeds = DJCuratorFilter.extractPersonalizedSeeds(
            from: homeShelves,
            avoidArtists: direction.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )

        if bucket == 0, let playlist = homeSeeds.playlists.randomElement(),
           let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
            add(detail.tracks, label: "mix:\(playlist.title)")
        } else if bucket == 1, !homeSeeds.albums.isEmpty {
            for album in homeSeeds.albums.shuffled().prefix(2) {
                if let detail = try? await playbackStore.backend.fetchAlbum(browseID: album.id) {
                    add(detail.tracks, label: "album:\(album.title)")
                }
            }
        } else if bucket == 2, let seed = playbackStore.currentTrack ?? history.first ?? liked.first,
                  let upNext = try? await playbackStore.backend.fetchUpNext(videoID: seed.id, playlistID: seed.radioPlaylistID) {
            add(upNext, label: "radio:\(seed.artist)")
        } else if bucket == 3 {
            add(liked.shuffled(), label: "liked")
        }

        for item in homeSeeds.tracks {
            add([item.track], label: "for-you:\(item.shelfTitle)")
        }

        add(history, label: "recent")
        add(liked, label: "liked")
        registerTracks(collected)
        return (collected, sources)
    }

    private func filterCleanMusicTracks(_ tracks: [Track], allowCoversAndRemixes: Bool? = nil) -> [Track] {
        let allow = allowCoversAndRemixes ?? DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
        return tracks.filter { track in
            DJCuratorFilter.isAllowedTrack(
                track,
                avoidArtists: direction.avoidArtists,
                allowCoversAndRemixes: allow
            )
        }
    }

    private func buildLiveStateSummary() -> String {
        var lines: [String] = []
        lines.append("DJ active: \(isActive)")
        if !currentTheme.isEmpty {
            lines.append("Current set theme: \(currentTheme)")
        }
        if let current = playbackStore.currentTrack {
            let pos = Int(playbackStore.playbackState.position)
            let dur = Int(playbackStore.playbackState.duration)
            lines.append("Now playing: id=\(current.id) | \(current.title) — \(current.artist) (\(pos)s / \(dur)s)")
        } else {
            lines.append("Now playing: none")
        }

        let upNext = playbackStore.queueState.upNext.prefix(15).map(\.track)
        if upNext.isEmpty {
            lines.append("Upcoming queue: empty")
        } else {
            lines.append("Upcoming queue:")
            for (idx, track) in upNext.enumerated() {
                let durTag = DJAgent.formatTrackDuration(track.duration).map { " [\($0)]" } ?? ""
                lines.append("  \(idx + 1). id=\(track.id) | \(track.title) — \(track.artist)\(durTag)")
            }
        }

        if !direction.isEmpty {
            lines.append(
                "Active direction: vibe='\(direction.vibe)', energy='\(direction.energy)', avoid_artists=\(direction.avoidArtists), notes='\(direction.notes)'"
            )
        }
        if let feedbackSummary = sessionFeedback.promptSummary() {
            lines.append(feedbackSummary)
        }
        return lines.joined(separator: "\n")
    }

    private func executeTool(name: String, args: DJToolArguments) async -> String {
        switch name {
        case "search_songs":
            guard let query = args.firstString(["query", "q"]) else {
                return encodeJSON(["error": "missing query"])
            }
            let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
                || DJCuratorFilter.isCoverOrRemixOrEdit(title: query, artist: "")
            let raw = (try? await playbackStore.backend.searchSongs(query: query, audioTracksOnly: true)) ?? []
            var tracks = filterCleanMusicTracks(raw, allowCoversAndRemixes: allowCovers)
            if tracks.isEmpty && !raw.isEmpty {
                tracks = filterCleanMusicTracks(raw, allowCoversAndRemixes: true)
            }
            registerTracks(tracks)
            if tracks.isEmpty {
                return encodeJSON([
                    "tracks": [],
                    "hint": "No songs matched this query. Try an artist/genre name or call search_playlists."
                ])
            }
            return encodeTrackList(Array(tracks.prefix(12)), summary: nil)

        case "search_playlists":
            guard let query = args.firstString(["query", "q"]) else {
                return encodeJSON(["error": "missing query"])
            }
            let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
                || DJCuratorFilter.isCoverOrRemixOrEdit(title: query, artist: "")
            let items = (try? await playbackStore.backend.search(query: query, scope: .playlists, audioTracksOnly: true)) ?? []
            let rawPlaylists = items.compactMap { item -> PlaylistSummary? in
                if case let .playlist(playlist) = item { return playlist }
                return nil
            }
            let filtered = rawPlaylists.filter { allowCovers || !DJCuratorFilter.isExcludedCollectionTitle($0.title) }
            let playlists = filtered.isEmpty ? rawPlaylists : filtered
            let payload = playlists.prefix(8).map {
                ["id": $0.id, "title": $0.title, "author": $0.author ?? ""]
            }
            if payload.isEmpty {
                return encodeJSON([
                    "playlists": [],
                    "hint": "No playlists matched. Try a broader genre/mood query or search_songs."
                ])
            }
            return encodeJSON(["playlists": payload])

        case "get_collection_tracks":
            guard let browseID = args.firstString(["browse_id", "collection_id", "playlist_id", "album_id", "id"]) else {
                return encodeJSON(["error": "missing browse_id"])
            }
            let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
            var raw = (try? await playbackStore.backend.fetchAlbum(browseID: browseID))?.tracks ?? []
            if raw.isEmpty,
               !browseID.hasPrefix("VL"),
               browseID.hasPrefix("PL") || browseID.hasPrefix("RD") {
                raw = (try? await playbackStore.backend.fetchAlbum(browseID: "VL\(browseID)"))?.tracks ?? []
            }
            var tracks = filterCleanMusicTracks(raw, allowCoversAndRemixes: allowCovers)
            if tracks.isEmpty && !raw.isEmpty {
                tracks = filterCleanMusicTracks(raw, allowCoversAndRemixes: true)
            }
            registerTracks(tracks)
            return encodeTrackList(Array(tracks.prefix(15)), summary: nil)

        case "get_radio_from_track":
            guard let trackID = args.firstString(["track_id", "video_id", "id"]) else {
                return encodeJSON(["error": "missing track_id"])
            }
            let raw = (try? await playbackStore.backend.fetchUpNext(videoID: trackID, playlistID: nil)) ?? []
            let tracks = filterCleanMusicTracks(raw)
            registerTracks(tracks)
            return encodeTrackList(Array(tracks.prefix(12)), summary: nil)

        case "get_home_feed":
            let params = args.firstString(["mood_param", "params"])
            let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
            if let params {
                let page = try? await playbackStore.backend.fetchHomeFeedPage(params: params, continuation: nil)
                if let page, !page.chips.isEmpty {
                    cachedMoodChips = page.chips
                }
                let tracks = page.map {
                    DJCuratorFilter.extractNonExcludedTracks(
                        from: $0.shelves,
                        avoidArtists: direction.avoidArtists,
                        allowCoversAndRemixes: allowCovers
                    )
                } ?? []
                registerTracks(tracks)
                let chipDicts = (page?.chips ?? cachedMoodChips).prefix(10).compactMap { chip -> [String: String]? in
                    guard let params = chip.params, !params.isEmpty else { return nil }
                    return ["title": chip.title, "params": params]
                }
                return encodeJSON(["tracks": tracks.prefix(15).map(trackDictionary), "mood_chips": chipDicts])
            } else {
                let shelves = await loadHomeFeedShelves()
                let seeds = DJCuratorFilter.extractPersonalizedSeeds(
                    from: shelves,
                    avoidArtists: direction.avoidArtists,
                    allowCoversAndRemixes: allowCovers
                )
                var tracks = seeds.tracks.map(\.track)
                if tracks.isEmpty {
                    if let playlist = seeds.playlists.randomElement(),
                       let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                        tracks = filterCleanMusicTracks(detail.tracks, allowCoversAndRemixes: allowCovers)
                    } else if let album = seeds.albums.randomElement(),
                              let detail = try? await playbackStore.backend.fetchAlbum(browseID: album.id) {
                        tracks = filterCleanMusicTracks(detail.tracks, allowCoversAndRemixes: allowCovers)
                    }
                }
                registerTracks(tracks)
                let chipDicts = cachedMoodChips.prefix(10).compactMap { chip -> [String: String]? in
                    guard let params = chip.params, !params.isEmpty else { return nil }
                    return ["title": chip.title, "params": params]
                }
                let playlistDicts = seeds.playlists.prefix(8).map { ["id": $0.id, "title": $0.title, "shelf": $0.shelfTitle] }
                let albumDicts = seeds.albums.prefix(8).map { ["id": $0.id, "title": $0.title, "artist": $0.artist, "shelf": $0.shelfTitle] }
                return encodeJSON([
                    "tracks": tracks.prefix(15).map(trackDictionary),
                    "playlists": playlistDicts,
                    "albums": albumDicts,
                    "mood_chips": chipDicts
                ])
            }

        case "get_recent_history":
            let recent = filterCleanMusicTracks(libraryStore.recentPlayHistory(limit: 15))
            let liked = filterCleanMusicTracks(libraryStore.savedLikedTracks(limit: 15))
            registerTracks(recent + liked)
            return encodeJSON([
                "recent": recent.prefix(12).map(trackDictionary),
                "liked": liked.prefix(12).map(trackDictionary)
            ])

        case "replace_upcoming":
            let tracks = verifiedTracks(from: args.firstStringArray(["track_ids", "ids", "tracks"]))
            guard !tracks.isEmpty else {
                return encodeJSON(["error": "no valid verified track_ids"])
            }
            invalidatePrefetch()
            isActive = true
            playbackStore.isDJModeActive = true
            let theme = args.string("theme") ?? currentTheme
            if !theme.isEmpty {
                currentTheme = theme
                recordTheme(theme)
            }
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            currentSetTrackIDs = tracks.map(\.id)
            playbackStore.replaceUpcomingQueue(with: tracks, djOwned: true)
            let summary = "Swapped in \(tracks.count) fresher tracks"
            recordQueueReceipt(
                summary: summary,
                tracksAdded: tracks,
                tracksRemoved: previousUpcoming.map(\.track),
                previousUpcoming: previousUpcoming,
                isAutomatic: false
            )
            return encodeJSON(["ok": true, "count": tracks.count, "summary": summary])

        case "insert_next":
            let tracks = verifiedTracks(from: args.firstStringArray(["track_ids", "ids", "tracks"]))
            guard !tracks.isEmpty else {
                return encodeJSON(["error": "no valid verified track_ids"])
            }
            let afterTrackID = args.firstString(["after_track_id", "after_id", "after"])
            let anchorTitle = afterTrackID.flatMap { id in
                knownTracksByID[id]?.title
                    ?? playbackStore.queueState.items.first(where: { $0.track.id == id })?.track.title
            }
            invalidatePrefetch()
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            playbackStore.insertNextTracks(tracks, afterTrackID: afterTrackID, djOwned: true)
            let summary = if let anchorTitle {
                "Queued \(tracks.count) track(s) after \(anchorTitle)"
            } else {
                "Queued \(tracks.count) track(s) next"
            }
            recordQueueReceipt(
                summary: summary,
                tracksAdded: tracks,
                previousUpcoming: previousUpcoming,
                isAutomatic: false
            )
            return encodeJSON(["ok": true, "count": tracks.count, "summary": summary])

        case "append_tracks":
            let tracks = verifiedTracks(from: args.firstStringArray(["track_ids", "ids", "tracks"]))
            guard !tracks.isEmpty else {
                return encodeJSON(["error": "no valid verified track_ids"])
            }
            invalidatePrefetch()
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            playbackStore.appendToQueue(tracks, djOwned: true)
            let summary = "Added \(tracks.count) track(s)"
            recordQueueReceipt(
                summary: summary,
                tracksAdded: tracks,
                previousUpcoming: previousUpcoming,
                isAutomatic: false
            )
            return encodeJSON(["ok": true, "count": tracks.count, "summary": summary])

        case "remove_tracks":
            let ids = Set(args.firstStringArray(["track_ids", "ids", "tracks"]))
            guard !ids.isEmpty else {
                return encodeJSON(["error": "missing track_ids"])
            }
            invalidatePrefetch()
            let previousUpcoming = playbackStore.snapshotUpcomingQueue()
            let removed = previousUpcoming.map(\.track).filter { ids.contains($0.id) }
            playbackStore.removeQueueTracks(withIDs: ids)
            let summary = "Removed \(max(removed.count, ids.count)) track(s)"
            recordQueueReceipt(
                summary: summary,
                tracksRemoved: removed,
                previousUpcoming: previousUpcoming,
                isAutomatic: false
            )
            return encodeJSON(["ok": true, "summary": summary])

        case "skip_to_next":
            playbackStore.nextTrack()
            return encodeJSON(["ok": true, "summary": "Skipped to next track"])

        case "set_direction":
            if let vibe = args.string("vibe") { direction.vibe = vibe }
            if let energy = args.string("energy") { direction.energy = energy }
            let avoid = args.stringArray("avoid_artists")
            if !avoid.isEmpty { direction.avoidArtists = avoid }
            if let notes = args.string("notes") { direction.notes = notes }
            invalidatePrefetch()
            return encodeJSON(["ok": true, "summary": "Updated DJ direction"])

        default:
            return encodeJSON(["error": "unknown tool \(name)"])
        }
    }

    private func invalidatePrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
        isPrefetchingNextSet = false
        interludePrefetchTask?.cancel()
        interludePrefetchTask = nil
        setOrderOptimizationTask?.cancel()
        setOrderOptimizationTask = nil
        prefetchedIntroByFirstTrackID.removeAll()
        prefetchedInterludeByTrackID.removeAll()
        lastPrefetchedAnchorTrackID = nil
        lastInterludeAttemptTrackID = nil
    }

    private func verifiedTracks(from ids: [String]) -> [Track] {
        var seen = Set<String>()
        return ids.compactMap { id in
            guard !seen.contains(id),
                  let track = knownTracksByID[id],
                  !track.isVideoOrUGC else {
                return nil
            }
            seen.insert(id)
            return track
        }
    }

    private func trackDictionary(_ track: Track) -> [String: String] {
        var dict: [String: String] = [
            "id": track.id,
            "title": track.title,
            "artist": track.artist
        ]
        if let album = track.album, !album.isEmpty {
            dict["album"] = album
        }
        if let duration = DJAgent.formatTrackDuration(track.duration) {
            dict["duration"] = duration
        }
        return dict
    }

    private func encodeTrackList(_ tracks: [Track], summary: String?) -> String {
        var payload: [String: Any] = [
            "tracks": tracks.map(trackDictionary)
        ]
        if let summary { payload["summary"] = summary }
        return encodeJSON(payload)
    }

    private func encodeJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private func persistLLMConfig() {
        if let data = try? JSONEncoder().encode(llmConfig) {
            UserDefaults.standard.set(data, forKey: Self.llmConfigDefaultsKey)
        }
    }

    private func persistVoiceConfig() {
        if let data = try? JSONEncoder().encode(voiceConfig) {
            UserDefaults.standard.set(data, forKey: Self.voiceConfigDefaultsKey)
        }
    }
}
