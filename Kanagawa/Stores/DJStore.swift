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

struct DJPickingPreview: Equatable {
    struct PickedTrack: Identifiable, Equatable {
        let track: Track
        let source: String
        var id: String { track.id }
    }

    struct SourceCount: Identifiable, Equatable {
        let prefix: String
        let count: Int
        var id: String { prefix }
    }

    let tasteProfile: DJTasteProfile
    let strategyLabel: String
    let strategyKey: String
    let isContinuation: Bool
    let usedConfig: DJCurationConfig
    let candidates: [Track]
    let candidatesSentCount: Int
    let sources: [String: String]
    let sourceBreakdown: [SourceCount]
    let plan: DJSetPlan
    let pickedTracks: [PickedTrack]
    let strategyElapsedSeconds: TimeInterval
    let planElapsedSeconds: TimeInterval
    let elapsedSeconds: TimeInterval
    let trace: [String]
    let generatedAt: Date
}

@MainActor
@Observable
final class DJStore {
    private static let llmConfigDefaultsKey = "kanagawa.djLLMConfig"
    private static let voiceConfigDefaultsKey = "kanagawa.djVoiceConfig"
    private static let curationConfigDefaultsKey = "kanagawa.djCurationConfig"
    private static let firstTakeoverShownKey = "kanagawa.djFirstTakeoverShown"

    var llmConfig: DJLLMConfig {
        didSet { persistLLMConfig() }
    }

    var voiceConfig: DJVoiceConfig {
        didSet { persistVoiceConfig() }
    }

    var curationConfig: DJCurationConfig {
        didSet { persistCurationConfig() }
    }

    var llmAPIKey: String {
        didSet {
            guard !isHydratingTokens else { return }
            let value = llmAPIKey
            Task { [tokenStore] in try? await tokenStore.saveLLMAPIKey(value) }
        }
    }

    var openRouterVoiceAPIKey: String {
        didSet {
            guard !isHydratingTokens else { return }
            let value = openRouterVoiceAPIKey
            Task { [tokenStore] in try? await tokenStore.saveOpenRouterVoiceAPIKey(value) }
        }
    }

    var fishAudioAPIKey: String {
        didSet {
            guard !isHydratingTokens else { return }
            let value = fishAudioAPIKey
            Task { [tokenStore] in try? await tokenStore.saveFishAudioAPIKey(value) }
        }
    }

    var gradiumAPIKey: String {
        didSet {
            guard !isHydratingTokens else { return }
            let value = gradiumAPIKey
            Task { [tokenStore] in try? await tokenStore.saveGradiumAPIKey(value) }
        }
    }

    var inworldAPIKey: String {
        didSet {
            guard !isHydratingTokens else { return }
            let value = inworldAPIKey
            Task { [tokenStore] in try? await tokenStore.saveInworldAPIKey(value) }
        }
    }

    var huggingFaceToken: String {
        didSet {
            guard !isHydratingTokens else { return }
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
    private(set) var reverbTTSModelInstalled = ReverbTTSModelManager.isInstalled()
    private(set) var installedReverbTTSVariant: ReverbModelVariant? = ReverbTTSModelManager.installedVariant()
    private(set) var reverbTTSModelBytes: Int64 = ReverbTTSModelManager.installedByteCount()
    private(set) var isDownloadingReverbTTSModel = false
    private(set) var reverbTTSDownloadProgress: Double = 0
    private(set) var reverbTTSDownloadLabel = ""
    private(set) var reverbTTSEncoderInstalled = ReverbTTSModelManager.isEncoderInstalled()
    private(set) var installedReverbTTSEncoderVariant: ReverbEncoderVariant? = ReverbTTSModelManager.installedEncoderVariant()
    private(set) var reverbTTSCustomVoiceReady = ReverbTTSModelManager.hasCustomVoice()
    private(set) var isDownloadingReverbTTSEncoder = false
    private(set) var isEncodingReverbTTSVoice = false
    private(set) var reverbTTSEncoderDownloadProgress: Double = 0
    private(set) var reverbTTSEncoderDownloadLabel = ""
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
    @ObservationIgnored private var cachedCommuteShelves: [BrowseShelf] = []
    @ObservationIgnored private var recentThemes: [String] = []
    @ObservationIgnored private var recentlyServedTrackIDs: [String] = []
    @ObservationIgnored private var recentArtistWindow: [String] = []
    @ObservationIgnored private var recentSeedKeys: [String] = []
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
    @ObservationIgnored private var isHydratingTokens = false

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

        if let data = UserDefaults.standard.data(forKey: Self.llmConfigDefaultsKey) {
            do {
                self.llmConfig = try JSONDecoder().decode(DJLLMConfig.self, from: data)
            } catch {
                AppLogStore.shared.log("Failed to decode DJLLMConfig, resetting: \(error.localizedDescription)", level: .warning, category: "DJ")
                self.llmConfig = DJLLMConfig()
            }
        } else {
            self.llmConfig = DJLLMConfig()
        }

        if let data = UserDefaults.standard.data(forKey: Self.voiceConfigDefaultsKey) {
            do {
                var decoded = try JSONDecoder().decode(DJVoiceConfig.self, from: data)
                decoded.referenceAudioPath = Self.normalizedStoredReferenceAudioPath(decoded.referenceAudioPath)
                decoded.pocketTTSReferenceAudioPath = Self.normalizedStoredReferenceAudioPath(decoded.pocketTTSReferenceAudioPath)
                self.voiceConfig = decoded
            } catch {
                AppLogStore.shared.log("Failed to decode DJVoiceConfig, resetting: \(error.localizedDescription)", level: .warning, category: "DJ")
                self.voiceConfig = DJVoiceConfig()
            }
        } else {
            self.voiceConfig = DJVoiceConfig()
        }

        if let data = UserDefaults.standard.data(forKey: Self.curationConfigDefaultsKey) {
            do {
                self.curationConfig = try JSONDecoder().decode(DJCurationConfig.self, from: data)
            } catch {
                AppLogStore.shared.log("Failed to decode DJCurationConfig, resetting: \(error.localizedDescription)", level: .warning, category: "DJ")
                self.curationConfig = DJCurationConfig()
            }
        } else {
            self.curationConfig = DJCurationConfig()
        }

        self.llmAPIKey = ""
        self.openRouterVoiceAPIKey = ""
        self.fishAudioAPIKey = ""
        self.gradiumAPIKey = ""
        self.inworldAPIKey = ""
        self.huggingFaceToken = ""

        Task { [weak self] in
            guard let self else { return }
            let loadedLLM = await self.tokenStore.loadLLMAPIKey() ?? ""
            let loadedORVoice = await self.tokenStore.loadOpenRouterVoiceAPIKey() ?? ""
            let loadedFish = await self.tokenStore.loadFishAudioAPIKey() ?? ""
            let loadedGradium = await self.tokenStore.loadGradiumAPIKey() ?? ""
            let loadedInworld = await self.tokenStore.loadInworldAPIKey() ?? ""
            let loadedHF = await self.tokenStore.loadHuggingFaceToken() ?? ""
            self.isHydratingTokens = true
            defer { self.isHydratingTokens = false }
            if self.llmAPIKey.isEmpty { self.llmAPIKey = loadedLLM }
            if self.openRouterVoiceAPIKey.isEmpty { self.openRouterVoiceAPIKey = loadedORVoice }
            if self.fishAudioAPIKey.isEmpty { self.fishAudioAPIKey = loadedFish }
            if self.gradiumAPIKey.isEmpty { self.gradiumAPIKey = loadedGradium }
            if self.inworldAPIKey.isEmpty { self.inworldAPIKey = loadedInworld }
            if self.huggingFaceToken.isEmpty { self.huggingFaceToken = loadedHF }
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
            if DJAgent.isAppleIntelligenceAvailable {
                return nil
            }
            return "Add an API key in DJ Settings."
        }
        return nil
    }

    var isLLMConfigured: Bool {
        configurationStatusMessage == nil
    }

    func startSession() async {
        cachedHomeShelves.removeAll()
        cachedCommuteShelves.removeAll()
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
        cachedCommuteShelves.removeAll()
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

    func previewNextPick(
        forceRefreshFeeds: Bool = false,
        isContinuation: Bool = false,
        ignoreCooldowns: Bool = false,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil
    ) async throws -> DJPickingPreview {
        let startedAt = Date()
        if forceRefreshFeeds {
            cachedHomeShelves.removeAll()
            cachedCommuteShelves.removeAll()
        }
        let effectiveConfig = configOverride ?? curationConfig
        let effectiveDirection = directionOverride ?? direction
        var trace: [String] = []
        trace.append(
            "[config] feed=\(effectiveConfig.feedSourceMode.rawValue) personalized=\(effectiveConfig.personalizedTracksTarget) tryNew=\(effectiveConfig.tryNewMaxTracks) radio=\(effectiveConfig.radioSeedCount)x\(effectiveConfig.radioTracksPerSeed) maxArtist=\(effectiveConfig.maxPerArtist) maxAlbum=\(effectiveConfig.maxPerAlbum) limit=\(effectiveConfig.candidateLimit) looseCommute=\(effectiveConfig.includeLooseCommuteTracks) ignoreCooldowns=\(ignoreCooldowns) continuation=\(isContinuation)"
        )
        if !effectiveDirection.isEmpty {
            trace.append(
                "[direction] vibe='\(effectiveDirection.vibe)' energy='\(effectiveDirection.energy)' avoid=\(effectiveDirection.avoidArtists)"
            )
        }

        let tasteProfile = buildTasteProfile()
        trace.append(
            "[taste] topArtists=\(tasteProfile.topPlayedArtists.count) savedArtists=\(tasteProfile.savedArtists.count) liked=\(tasteProfile.likedTracks.count) topPlayed=\(tasteProfile.topPlayedTracks.count) dislikedFiltered=\(libraryStore.dislikedTrackIDs.count)"
        )

        let result = await gatherTwoStepCandidateResult(
            isContinuation: isContinuation,
            anchorTrack: playbackStore.currentTrack,
            directionOverride: effectiveDirection,
            configOverride: effectiveConfig,
            ignoreCooldowns: ignoreCooldowns,
            recordHistory: false,
            trace: &trace
        )
        let candidateAudioFeatures = await cachedFeatures(for: result.tracks)
        let candidatesSentCount = min(result.tracks.count, effectiveConfig.candidateLimit)
        let planStart = Date()
        let plan = try await agent.planSet(
            candidates: result.tracks,
            candidateSources: result.sources,
            candidateFeatures: candidateAudioFeatures,
            direction: effectiveDirection,
            recentThemes: ignoreCooldowns ? [] : recentThemes,
            currentTheme: isContinuation ? currentTheme : "",
            recentArtists: ignoreCooldowns ? [] : overplayedRecentArtists(),
            isContinuation: isContinuation,
            sessionFeedback: sessionFeedback,
            tasteProfile: tasteProfile,
            candidateLimit: effectiveConfig.candidateLimit,
            nowPlaying: playbackStore.currentTrack,
            customDirections: llmConfig.customDirections,
            endpoint: effectiveLLMEndpoint,
            model: llmConfig.model,
            apiKey: effectiveLLMAPIKey
        )
        let planElapsed = Date().timeIntervalSince(planStart)

        let tracksByID = Dictionary(uniqueKeysWithValues: result.tracks.map { ($0.id, $0) })
        let plannedTracks = plan.trackIDs.compactMap { tracksByID[$0] }
        let orderedTracks = DJTransitionPlanner.orderHarmonically(
            tracks: plannedTracks,
            anchor: nil,
            featuresByID: candidateAudioFeatures
        )
        let picked = orderedTracks.map {
            DJPickingPreview.PickedTrack(track: $0, source: result.sources[$0.id] ?? "pool")
        }
        trace.append(
            String(
                format: "[plan] model=%@ sent=%d rawPicked=%d ordered=%d elapsed=%.2fs theme='%@'",
                llmConfig.model,
                candidatesSentCount,
                plan.trackIDs.count,
                orderedTracks.count,
                planElapsed,
                plan.theme
            )
        )

        var counts: [String: Int] = [:]
        for track in result.tracks {
            let source = result.sources[track.id] ?? "pool"
            let prefix = source.split(separator: ":", maxSplits: 1).first.map(String.init) ?? source
            counts[prefix, default: 0] += 1
        }
        let breakdown = counts
            .map { DJPickingPreview.SourceCount(prefix: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.prefix < $1.prefix
            }

        let totalElapsed = Date().timeIntervalSince(startedAt)
        AppLogStore.shared.log(
            "[DJLab] Dry-run '\(plan.theme)' via \(result.strategyKey) (\(picked.count) picked from \(result.tracks.count), \(String(format: "%.1f", totalElapsed))s)",
            level: .info,
            category: "DJ"
        )

        return DJPickingPreview(
            tasteProfile: tasteProfile,
            strategyLabel: result.strategyLabel,
            strategyKey: result.strategyKey,
            isContinuation: isContinuation,
            usedConfig: effectiveConfig,
            candidates: result.tracks,
            candidatesSentCount: candidatesSentCount,
            sources: result.sources,
            sourceBreakdown: breakdown,
            plan: plan,
            pickedTracks: picked,
            strategyElapsedSeconds: result.strategyElapsedSeconds,
            planElapsedSeconds: planElapsed,
            elapsedSeconds: totalElapsed,
            trace: trace,
            generatedAt: Date()
        )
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
            let tasteProfile = buildTasteProfile()
            let plan = try await agent.planSet(
                candidates: candidates,
                candidateSources: sources,
                candidateFeatures: candidateAudioFeatures,
                direction: direction,
                recentThemes: recentThemes,
                currentTheme: currentTheme,
                recentArtists: overplayedRecentArtists(),
                isContinuation: false,
                sessionFeedback: sessionFeedback,
                tasteProfile: tasteProfile,
                candidateLimit: curationConfig.candidateLimit,
                nowPlaying: playbackStore.currentTrack,
                customDirections: llmConfig.customDirections,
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
            recordServedSet(tracks)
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
            AppLogStore.shared.log(
                "DJ set start failed (model=\(llmConfig.model), endpoint=\(effectiveLLMEndpoint)): \(error.localizedDescription)",
                level: .warning,
                category: "DJ"
            )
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
                customDirections: llmConfig.customDirections,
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
            AppLogStore.shared.log(
                "DJ chat failed (model=\(llmConfig.model), endpoint=\(effectiveLLMEndpoint)): \(error.localizedDescription)",
                level: .warning,
                category: "DJ"
            )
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

    static func djSupportDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Kanagawa/DJ", isDirectory: true)
    }

    static func resolveReferenceAudioPath(_ stored: String?) -> String? {
        guard let stored = stored?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stored.isEmpty else {
            return nil
        }
        if stored.hasPrefix("/"), FileManager.default.fileExists(atPath: stored) {
            return stored
        }
        let fileName = URL(fileURLWithPath: stored).lastPathComponent
        guard !fileName.isEmpty else { return nil }
        let candidate = djSupportDirectoryURL().appendingPathComponent(fileName).path
        return FileManager.default.fileExists(atPath: candidate) ? candidate : nil
    }

    private static func normalizedStoredReferenceAudioPath(_ stored: String?) -> String? {
        guard let stored = stored?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stored.isEmpty else {
            return nil
        }
        guard stored.hasPrefix("/") else { return stored }
        // Migrate legacy sandbox absolute paths stored under Kanagawa/DJ to bare filenames
        // so iOS container UUID rotation on updates does not orphan the clip.
        if stored.contains("/Kanagawa/DJ/") {
            return URL(fileURLWithPath: stored).lastPathComponent
        }
        return stored
    }

    func importReferenceAudio(from sourceURL: URL) throws -> String {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let folder = Self.djSupportDirectoryURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.isEmpty ? "wav" : sourceURL.pathExtension
        let destination = folder.appendingPathComponent("reference-voice.\(ext)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        voiceConfig.referenceAudioPath = destination.lastPathComponent
        return destination.path
    }

    func clearReferenceAudio() {
        if let existing = Self.resolveReferenceAudioPath(voiceConfig.referenceAudioPath) {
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
                customDirections: llmConfig.customDirections,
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
            let tasteProfile = buildTasteProfile()
            let plan = try await agent.planSet(
                candidates: candidates,
                candidateSources: sources,
                candidateFeatures: candidateAudioFeatures,
                direction: direction,
                recentThemes: recentThemes,
                currentTheme: currentTheme,
                recentArtists: overplayedRecentArtists(),
                isContinuation: true,
                sessionFeedback: sessionFeedback,
                tasteProfile: tasteProfile,
                candidateLimit: curationConfig.candidateLimit,
                nowPlaying: currentTrack,
                customDirections: llmConfig.customDirections,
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
            recordServedSet(tracks)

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
                referenceAudioPath: Self.resolveReferenceAudioPath(voiceConfig.referenceAudioPath),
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
                referenceAudioPath: Self.resolveReferenceAudioPath(voiceConfig.pocketTTSReferenceAudioPath)
            )
        case .reverbTTS:
            return ReverbTTSVoiceProvider(
                voiceID: voiceConfig.reverbTTSVoiceID,
                useCustomVoice: voiceConfig.reverbTTSUseCustomVoice,
                speed: voiceConfig.reverbTTSSpeed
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

    func refreshReverbTTSModelStatus() {
        reverbTTSModelInstalled = ReverbTTSModelManager.isInstalled()
        installedReverbTTSVariant = ReverbTTSModelManager.installedVariant()
        reverbTTSModelBytes = ReverbTTSModelManager.installedByteCount()
        reverbTTSEncoderInstalled = ReverbTTSModelManager.isEncoderInstalled()
        installedReverbTTSEncoderVariant = ReverbTTSModelManager.installedEncoderVariant()
        reverbTTSCustomVoiceReady = ReverbTTSModelManager.hasCustomVoice()
    }

    func downloadReverbTTSModel() async -> Result<Void, Error> {
        guard !isDownloadingReverbTTSModel else { return .success(()) }
        isDownloadingReverbTTSModel = true
        reverbTTSDownloadProgress = 0
        reverbTTSDownloadLabel = "Starting…"
        defer {
            isDownloadingReverbTTSModel = false
            refreshReverbTTSModelStatus()
        }

        do {
            await ReverbTTSRuntimeCache.shared.unload()
            try await ReverbTTSModelManager.downloadModel(
                variant: voiceConfig.reverbTTSModelVariant
            ) { [weak self] progress, label in
                Task { @MainActor in
                    self?.reverbTTSDownloadProgress = progress
                    self?.reverbTTSDownloadLabel = label
                }
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func deleteReverbTTSModel() async {
        await ReverbTTSRuntimeCache.shared.unload()
        try? ReverbTTSModelManager.deleteModel()
        voiceConfig.reverbTTSUseCustomVoice = false
        refreshReverbTTSModelStatus()
    }

    func downloadReverbTTSEncoder() async -> Result<Void, Error> {
        guard !isDownloadingReverbTTSEncoder else { return .success(()) }
        isDownloadingReverbTTSEncoder = true
        reverbTTSEncoderDownloadProgress = 0
        reverbTTSEncoderDownloadLabel = "Starting…"
        defer {
            isDownloadingReverbTTSEncoder = false
            refreshReverbTTSModelStatus()
        }

        do {
            await ReverbTTSRuntimeCache.shared.unloadEncoder()
            try await ReverbTTSModelManager.downloadEncoder(
                variant: voiceConfig.reverbTTSEncoderVariant
            ) { [weak self] progress, label in
                Task { @MainActor in
                    self?.reverbTTSEncoderDownloadProgress = progress
                    self?.reverbTTSEncoderDownloadLabel = label
                }
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func deleteReverbTTSEncoder() async {
        await ReverbTTSRuntimeCache.shared.unloadEncoder()
        try? ReverbTTSModelManager.deleteEncoder()
        refreshReverbTTSModelStatus()
    }

    func importAndEncodeReverbTTSVoice(from sourceURL: URL) async -> Result<ReverbVoice, Error> {
        let transcript = voiceConfig.reverbTTSCustomTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            return .failure(ReverbTTSError.missingTranscript)
        }
        let language = voiceConfig.reverbTTSCustomLanguage
        isEncodingReverbTTSVoice = true
        defer {
            isEncodingReverbTTSVoice = false
            refreshReverbTTSModelStatus()
        }

        do {
            let samples = try Self.resampleToMono24kHz(from: sourceURL)
            let voice = try await ReverbTTSRuntimeCache.shared.encodeAndSaveCustomVoice(
                samples: samples,
                transcript: transcript,
                language: language
            )
            voiceConfig.reverbTTSUseCustomVoice = true
            return .success(voice)
        } catch {
            return .failure(error)
        }
    }

    func importReverbTTSVoiceJSON(from sourceURL: URL) async -> Result<ReverbVoice, Error> {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
            refreshReverbTTSModelStatus()
        }
        do {
            let voice = try ReverbTTSModelManager.importCustomVoice(from: sourceURL)
            await ReverbTTSRuntimeCache.shared.cacheCustomVoice(voice)
            voiceConfig.reverbTTSUseCustomVoice = true
            if !voice.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                voiceConfig.reverbTTSCustomTranscript = voice.transcript
            }
            if ReverbTTSVoiceOption.supportedLanguages.contains(where: { $0.code == voice.language }) {
                voiceConfig.reverbTTSCustomLanguage = voice.language
            }
            return .success(voice)
        } catch {
            return .failure(error)
        }
    }

    var reverbTTSCustomVoiceExportURL: URL? {
        let url = ReverbTTSModelManager.customVoiceURL()
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func clearReverbTTSCustomVoice() async {
        await ReverbTTSRuntimeCache.shared.invalidateCustomVoice()
        try? ReverbTTSModelManager.deleteCustomVoice()
        voiceConfig.reverbTTSUseCustomVoice = false
        refreshReverbTTSModelStatus()
    }

    private static func resampleToMono24kHz(from sourceURL: URL) throws -> [Float] {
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

        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }

    func importPocketTTSReferenceAudio(from sourceURL: URL) throws -> String {
        let samples = try Self.resampleToMono24kHz(from: sourceURL)
        let wavData = PCMToWAVEncoder.encode(samples: samples, sampleRate: 24_000, channels: 1)

        let folder = Self.djSupportDirectoryURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let destination = folder.appendingPathComponent("pocket-reference.wav")
        try wavData.write(to: destination, options: .atomic)
        voiceConfig.pocketTTSReferenceAudioPath = destination.lastPathComponent
        voiceConfig.pocketTTSUseReferenceAudio = true
        return destination.path
    }

    func clearPocketTTSReferenceAudio() {
        if let existing = Self.resolveReferenceAudioPath(voiceConfig.pocketTTSReferenceAudioPath) {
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
            AppLogStore.shared.log("Home feed fetch failed (FEmusic_home)", level: .warning, category: "DJ")
            return cachedHomeShelves
        }
        if !firstPage.chips.isEmpty {
            cachedMoodChips = firstPage.chips
        }

        var shelves = firstPage.shelves
        if shelves.count < 5,
           let continuation = firstPage.continuation,
           !continuation.isEmpty,
           let nextPage = try? await playbackStore.backend.fetchHomeFeedPage(continuation: continuation) {
            shelves.append(contentsOf: nextPage.shelves)
        }

        if !shelves.isEmpty {
            cachedHomeShelves = shelves
        }
        return shelves
    }

    private func loadCommuteFeedShelves(forceRefresh: Bool = false) async -> [BrowseShelf] {
        if !forceRefresh && !cachedCommuteShelves.isEmpty {
            return cachedCommuteShelves
        }
        if cachedMoodChips.isEmpty {
            _ = await loadHomeFeedShelves(forceRefresh: forceRefresh)
        }
        let commuteChip = cachedMoodChips.first {
            $0.title.localizedCaseInsensitiveCompare("Commute") == .orderedSame
        } ?? cachedMoodChips.first {
            $0.title.localizedCaseInsensitiveContains("commute")
        }
        guard let params = commuteChip?.params, !params.isEmpty else {
            AppLogStore.shared.log(
                "Commute chip not found in Home chips (\(cachedMoodChips.map(\.title).joined(separator: ", "))); falling back to Home shelves",
                level: .debug,
                category: "DJ"
            )
            return await loadHomeFeedShelves(forceRefresh: forceRefresh)
        }
        guard let firstPage = try? await playbackStore.backend.fetchHomeFeedPage(params: params, continuation: nil) else {
            AppLogStore.shared.log("Commute Home feed fetch failed (params present)", level: .warning, category: "DJ")
            return await loadHomeFeedShelves(forceRefresh: forceRefresh)
        }

        var shelves = firstPage.shelves
        if shelves.count < 5,
           let continuation = firstPage.continuation,
           !continuation.isEmpty,
           let nextPage = try? await playbackStore.backend.fetchHomeFeedPage(params: params, continuation: continuation) {
            shelves.append(contentsOf: nextPage.shelves)
        }
        if !shelves.isEmpty {
            cachedCommuteShelves = shelves
            AppLogStore.shared.log("Loaded Commute Home feed (\(shelves.count) shelves)", level: .debug, category: "DJ")
            return shelves
        }
        return await loadHomeFeedShelves(forceRefresh: forceRefresh)
    }

    private func prioritizeSeeds<T>(_ items: [T], prefix: String, id: (T) -> String, ignoreCooldowns: Bool = false) -> [T] {
        guard !ignoreCooldowns else { return items.shuffled() }
        let cooledSet = Set(recentSeedKeys)
        let fresh = items.filter { !cooledSet.contains("\(prefix):\(id($0))") }.shuffled()
        let cooled = items.filter { cooledSet.contains("\(prefix):\(id($0))") }.shuffled()
        return fresh + cooled
    }

    private struct CandidateGatherResult {
        let tracks: [Track]
        let sources: [String: String]
        let strategyLabel: String
        let strategyKey: String
        let strategyElapsedSeconds: TimeInterval
    }

    private func gatherTwoStepCandidates(
        isContinuation: Bool = false,
        anchorTrack: Track? = nil
    ) async -> (tracks: [Track], sources: [String: String]) {
        var trace: [String] = []
        let result = await gatherTwoStepCandidateResult(
            isContinuation: isContinuation,
            anchorTrack: anchorTrack,
            directionOverride: nil,
            configOverride: nil,
            ignoreCooldowns: false,
            recordHistory: true,
            trace: &trace
        )
        return (result.tracks, result.sources)
    }

    private func gatherTwoStepCandidateResult(
        isContinuation: Bool = false,
        anchorTrack: Track? = nil,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil,
        ignoreCooldowns: Bool = false,
        recordHistory: Bool = true,
        trace: inout [String]
    ) async -> CandidateGatherResult {
        let activeDirection = directionOverride ?? direction
        let activeConfig = configOverride ?? curationConfig
        let history = libraryStore.recentPlayHistory(limit: 40)
        let topPlayed = libraryStore.topPlayHistory(limit: 40).map(\.track)
        let liked = libraryStore.savedLikedTracks(limit: 80)
        let tasteProfile = buildTasteProfile()
        let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(activeDirection)
        let anchor = anchorTrack ?? playbackStore.currentTrack

        let homeShelves: [BrowseShelf]
        let commuteShelves: [BrowseShelf]
        switch activeConfig.feedSourceMode {
        case .homeOnly:
            homeShelves = await loadHomeFeedShelves()
            commuteShelves = []
        case .commuteOnly:
            homeShelves = []
            commuteShelves = await loadCommuteFeedShelves()
        case .auto:
            homeShelves = await loadHomeFeedShelves()
            commuteShelves = activeDirection.isEmpty ? await loadCommuteFeedShelves() : homeShelves
        }

        let commuteSeeds = DJCuratorFilter.extractCommuteSeeds(
            from: commuteShelves,
            avoidArtists: activeDirection.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )
        let personalizedShelves: [BrowseShelf] = switch activeConfig.feedSourceMode {
        case .homeOnly: homeShelves
        case .commuteOnly: commuteShelves
        case .auto: activeDirection.isEmpty ? (homeShelves + commuteShelves) : homeShelves
        }
        let homeSeeds = DJCuratorFilter.extractPersonalizedSeeds(
            from: personalizedShelves,
            avoidArtists: activeDirection.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )
        trace.append(
            "[feeds] homeShelves=\(homeShelves.count) commuteShelves=\(commuteShelves.count) supermixes=\(commuteSeeds.supermixes.count) persPlaylists=\(homeSeeds.playlists.count) persTracks=\(homeSeeds.tracks.count) commutePlaylists=\(commuteSeeds.commutePlaylists.count) tryNewPlaylists=\(commuteSeeds.trySomethingNewPlaylists.count) tryNewTracks=\(commuteSeeds.trySomethingNewTracks.count) albums=\(homeSeeds.albums.count + commuteSeeds.albums.count)"
        )

        var seenPlaylistIDs = Set<String>()
        let uniqueSupermixes = commuteSeeds.supermixes.filter { seenPlaylistIDs.insert($0.id).inserted }
        let uniqueHomePlaylists = homeSeeds.playlists.filter { seenPlaylistIDs.insert($0.id).inserted }
        let uniqueCommutePlaylists = commuteSeeds.commutePlaylists.filter { seenPlaylistIDs.insert($0.id).inserted }
        let uniqueTryNewPlaylists = commuteSeeds.trySomethingNewPlaylists.filter { seenPlaylistIDs.insert($0.id).inserted }

        let prioritizedPlaylists =
            prioritizeSeeds(uniqueSupermixes, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
            + prioritizeSeeds(uniqueHomePlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
            + prioritizeSeeds(uniqueCommutePlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
            + prioritizeSeeds(uniqueTryNewPlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)

        var seenAlbumIDs = Set<String>()
        let combinedAlbums = (homeSeeds.albums + commuteSeeds.albums).filter { seenAlbumIDs.insert($0.id).inserted }
        let prioritizedAlbums = prioritizeSeeds(combinedAlbums, prefix: "album", id: \.id, ignoreCooldowns: ignoreCooldowns)

        let overplayed = ignoreCooldowns ? [] : overplayedRecentArtists()
        var chosenStrategy: DJSeedStrategy?
        let strategyStart = Date()
        do {
            chosenStrategy = try await agent.chooseSeedStrategy(
                recentTracks: topPlayed.isEmpty ? history : topPlayed,
                likedTracks: liked.shuffled(),
                moodChips: cachedMoodChips,
                homePlaylists: prioritizedPlaylists,
                homeAlbums: prioritizedAlbums,
                hasPersonalizedHomeTracks: !homeSeeds.tracks.isEmpty || !commuteSeeds.isEmpty,
                direction: activeDirection,
                recentThemes: ignoreCooldowns ? [] : recentThemes,
                currentTheme: isContinuation ? currentTheme : "",
                recentArtists: overplayed,
                recentSeeds: ignoreCooldowns ? [] : Array(recentSeedKeys.reversed()),
                isContinuation: isContinuation,
                sessionFeedback: sessionFeedback,
                tasteProfile: tasteProfile,
                nowPlaying: anchor,
                customDirections: llmConfig.customDirections,
                endpoint: effectiveLLMEndpoint,
                model: llmConfig.model,
                apiKey: effectiveLLMAPIKey
            )
        } catch {
            trace.append("[strategy] LLM error: \(error.localizedDescription)")
            AppLogStore.shared.log(
                "Seed strategy LLM error (model=\(llmConfig.model)): \(error.localizedDescription)",
                level: .warning,
                category: "DJ"
            )
        }
        let strategyElapsed = Date().timeIntervalSince(strategyStart)
        guard let strategy = chosenStrategy else {
            let bucket = recordHistory ? nextBucketIndex() : sourceBucketIndex
            trace.append(String(format: "[strategy] fallback bucket=%d (elapsed=%.2fs)", bucket, strategyElapsed))
            let fallback = await gatherCandidates(
                bucket: bucket,
                directionOverride: activeDirection,
                configOverride: activeConfig,
                ignoreCooldowns: ignoreCooldowns,
                recordHistory: recordHistory,
                trace: &trace
            )
            return CandidateGatherResult(
                tracks: fallback.tracks,
                sources: fallback.sources,
                strategyLabel: "Fallback bucket \(bucket)",
                strategyKey: "fallback_bucket_\(bucket)",
                strategyElapsedSeconds: strategyElapsed
            )
        }

        let resolvedSeedKey = seedKey(for: strategy)
        trace.append(String(format: "[strategy] picked='%@' key=%@ elapsed=%.2fs", strategy.label, resolvedSeedKey, strategyElapsed))
        if recordHistory {
            recordSeedKey(resolvedSeedKey)
        }
        AppLogStore.shared.log("Seed strategy: \(strategy.label)", level: .info, category: "DJ")

        var collected: [Track] = []
        var sources: [String: String] = [:]
        var seen = Set<String>()
        var droppedCounts: [String: Int] = [:]

        func add(_ tracks: [Track], label: String) {
            appendFilteredTracks(
                tracks,
                label: label,
                allowCoversAndRemixes: allowCovers,
                avoidArtists: activeDirection.avoidArtists,
                into: &collected,
                sources: &sources,
                seen: &seen,
                droppedCounts: &droppedCounts
            )
        }

        func appendSupermixBlend(
            excludingPlaylistID: String? = nil,
            maxMixes: Int,
            tracksPerMix: Int
        ) async {
            let supermixPool = !uniqueSupermixes.isEmpty ? uniqueSupermixes : (!uniqueHomePlaylists.isEmpty ? uniqueHomePlaylists : uniqueCommutePlaylists)
            let prioritized = prioritizeSeeds(
                supermixPool.filter { $0.id != excludingPlaylistID },
                prefix: "playlist",
                id: \.id,
                ignoreCooldowns: ignoreCooldowns
            )
            for playlist in prioritized.prefix(maxMixes) {
                if let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                    let before = collected.count
                    add(Array(detail.tracks.shuffled().prefix(tracksPerMix)), label: "mix:\(playlist.title)")
                    trace.append("[gather] mix '\(playlist.title)': raw=\(detail.tracks.count) added=\(collected.count - before)")
                } else {
                    trace.append("[gather] mix '\(playlist.title)': fetch failed")
                }
            }
        }

        func appendPersonalizedTracks(maxTracks: Int) {
            guard maxTracks > 0 else { return }
            let before = collected.count
            for item in homeSeeds.tracks.shuffled().prefix(maxTracks) {
                add([item.track], label: "personalized:\(item.shelfTitle)")
            }
            trace.append("[gather] personalized tracks: avail=\(homeSeeds.tracks.count) target=\(maxTracks) added=\(collected.count - before)")
        }

        func appendTrySomethingNewSpice(maxTracks: Int) async {
            guard maxTracks > 0 else {
                trace.append("[gather] try-new: disabled (0)")
                return
            }
            var remaining = maxTracks
            let beforeAll = collected.count
            if remaining > 0, !commuteSeeds.trySomethingNewTracks.isEmpty {
                let sample = Array(commuteSeeds.trySomethingNewTracks.shuffled().prefix(remaining))
                for item in sample {
                    let before = collected.count
                    add([item.track], label: "try-new:\(item.shelfTitle)")
                    if collected.count > before {
                        remaining -= 1
                    }
                }
            }
            if remaining > 0,
               let playlist = prioritizeSeeds(uniqueTryNewPlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns).first,
               let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                let before = collected.count
                add(Array(detail.tracks.shuffled().prefix(remaining)), label: "try-new:\(playlist.title)")
                remaining -= max(0, collected.count - before)
            }
            trace.append("[gather] try-new spice: target=\(maxTracks) added=\(collected.count - beforeAll)")
        }

        switch strategy {
        case let .homePlaylist(browseID, label):
            if let detail = try? await playbackStore.backend.fetchAlbum(browseID: browseID) {
                let before = collected.count
                add(Array(detail.tracks.shuffled().prefix(32)), label: "mix:\(label)")
                trace.append("[gather] seed playlist '\(label)': raw=\(detail.tracks.count) added=\(collected.count - before)")
            }
            if activeDirection.isEmpty {
                await appendSupermixBlend(excludingPlaylistID: browseID, maxMixes: 1, tracksPerMix: 18)
                appendPersonalizedTracks(maxTracks: activeConfig.personalizedTracksTarget)
                await appendTrySomethingNewSpice(maxTracks: activeConfig.tryNewMaxTracks)
            }
        case let .homeAlbum(browseID, label):
            // Sample only a few highlights from an album seed so a single LP never dominates the set.
            if let detail = try? await playbackStore.backend.fetchAlbum(browseID: browseID) {
                let before = collected.count
                add(Array(detail.tracks.shuffled().prefix(3)), label: "album:\(label)")
                trace.append("[gather] seed album '\(label)': raw=\(detail.tracks.count) added=\(collected.count - before)")
            }
            if activeDirection.isEmpty {
                await appendSupermixBlend(maxMixes: 2, tracksPerMix: 18)
                appendPersonalizedTracks(maxTracks: activeConfig.personalizedTracksTarget)
                await appendTrySomethingNewSpice(maxTracks: activeConfig.tryNewMaxTracks)
            }
        case .personalizedHome:
            if activeDirection.isEmpty {
                await appendSupermixBlend(maxMixes: 2, tracksPerMix: 22)
                appendPersonalizedTracks(maxTracks: max(activeConfig.personalizedTracksTarget, min(30, activeConfig.personalizedTracksTarget + 4)))
                await appendTrySomethingNewSpice(maxTracks: activeConfig.tryNewMaxTracks)
            }
            if activeConfig.includeLooseCommuteTracks && collected.count < 24 {
                let before = collected.count
                for item in commuteSeeds.looseTracks.shuffled().prefix(12) {
                    add([item.track], label: "commute:\(item.shelfTitle)")
                }
                trace.append("[gather] loose commute fallback: added=\(collected.count - before)")
            }
            if collected.count < 24,
               let fallbackPlaylist = prioritizedPlaylists.first,
               let detail = try? await playbackStore.backend.fetchAlbum(browseID: fallbackPlaylist.id) {
                let before = collected.count
                add(Array(detail.tracks.shuffled().prefix(24)), label: "mix:\(fallbackPlaylist.title)")
                trace.append("[gather] fallback playlist '\(fallbackPlaylist.title)': added=\(collected.count - before)")
            }
        case let .moodChip(params, label):
            if let page = try? await playbackStore.backend.fetchHomeFeedPage(params: params, continuation: nil) {
                let moodSeeds = DJCuratorFilter.extractCommuteSeeds(
                    from: page.shelves,
                    avoidArtists: activeDirection.avoidArtists,
                    allowCoversAndRemixes: allowCovers
                )
                for item in (moodSeeds.trySomethingNewTracks + moodSeeds.looseTracks).shuffled() {
                    add([item.track], label: "mood:\(label)")
                }
                for playlist in (moodSeeds.supermixes + moodSeeds.trySomethingNewPlaylists + moodSeeds.commutePlaylists).shuffled().prefix(2) {
                    if let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                        add(Array(detail.tracks.shuffled().prefix(16)), label: "mood:\(playlist.title)")
                    }
                }
            }
        case let .trackRadio(trackID, label):
            let knownPlaylistID = (anchor?.id == trackID ? anchor?.radioPlaylistID : nil)
                ?? knownTracksByID[trackID]?.radioPlaylistID
                ?? (history + liked).first(where: { $0.id == trackID })?.radioPlaylistID
            if let upNext = try? await playbackStore.backend.fetchUpNext(videoID: trackID, playlistID: knownPlaylistID) {
                add(upNext.shuffled(), label: "radio:\(label)")
            }
            if collected.count < 24 {
                await appendRadioExpansion(
                    from: collected.shuffled(),
                    allowCoversAndRemixes: allowCovers,
                    maxSeeds: 1,
                    maxPerSeed: 14,
                    avoidArtists: activeDirection.avoidArtists,
                    recordHistory: recordHistory,
                    into: &collected,
                    sources: &sources,
                    seen: &seen
                )
            }
        case let .search(query, label):
            let queryAllowsCovers = allowCovers || DJCuratorFilter.isCoverOrRemixOrEdit(title: query, artist: "")
            if let results = try? await playbackStore.backend.searchSongs(query: query, audioTracksOnly: true) {
                appendFilteredTracks(
                    results,
                    label: "search:\(label)",
                    allowCoversAndRemixes: queryAllowsCovers,
                    into: &collected,
                    sources: &sources,
                    seen: &seen
                )
            }
        case let .likedRediscovery(label):
            add(Array(liked.prefix(35)), label: "liked:\(label)")
        case let .recentMix(label):
            add(Array(history.prefix(30)), label: "recent:\(label)")
        }

        if case .trackRadio = strategy {
            trace.append("[radio] primary strategy was track_radio")
        } else if activeConfig.radioSeedCount > 0 {
            let radioSeedPool: [Track] = if !activeDirection.isEmpty {
                collected + ((isContinuation ? anchor : nil).map { [$0] } ?? [])
            } else {
                (isContinuation ? [anchor].compactMap { $0 } : [])
                    + liked.shuffled()
                    + topPlayed
                    + homeSeeds.tracks.map(\.track).shuffled()
                    + collected.shuffled()
                    + history.shuffled()
            }
            let maxRadioSeeds = (activeDirection.isEmpty && collected.count < 24)
                ? max(activeConfig.radioSeedCount, 2)
                : activeConfig.radioSeedCount
            await appendRadioExpansion(
                from: radioSeedPool,
                allowCoversAndRemixes: allowCovers,
                maxSeeds: maxRadioSeeds,
                maxPerSeed: activeConfig.radioTracksPerSeed,
                avoidArtists: activeDirection.avoidArtists,
                ignoreCooldowns: ignoreCooldowns,
                recordHistory: recordHistory,
                into: &collected,
                sources: &sources,
                seen: &seen,
                droppedCounts: &droppedCounts,
                trace: &trace
            )
        } else {
            trace.append("[radio] disabled (0 seeds)")
        }

        if collected.count < 28 {
            let bucket = recordHistory ? nextBucketIndex() : sourceBucketIndex
            trace.append("[gather] pool below 28 (\(collected.count)), supplementing with bucket \(bucket)")
            let supplement = await gatherCandidates(
                bucket: bucket,
                directionOverride: activeDirection,
                configOverride: activeConfig,
                ignoreCooldowns: ignoreCooldowns,
                recordHistory: recordHistory,
                trace: &trace
            )
            for track in supplement.tracks {
                add([track], label: supplement.sources[track.id] ?? "pool")
            }
        }

        if !droppedCounts.isEmpty {
            let summary = droppedCounts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            trace.append("[filter] dropped \(summary)")
        }

        let diversified = diversifyPool(
            collected,
            sources: sources,
            anchor: anchor,
            directionOverride: activeDirection,
            configOverride: activeConfig,
            ignoreCooldowns: ignoreCooldowns,
            trace: &trace
        )
        if recordHistory {
            registerTracks(diversified.tracks)
        }
        return CandidateGatherResult(
            tracks: diversified.tracks,
            sources: diversified.sources,
            strategyLabel: strategy.label,
            strategyKey: resolvedSeedKey,
            strategyElapsedSeconds: strategyElapsed
        )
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

    private func recordBounded(_ value: String, maxCount: Int, into array: inout [String]) {
        guard !value.isEmpty, array.last != value else { return }
        array.removeAll { $0 == value }
        array.append(value)
        if array.count > maxCount {
            array.removeFirst(array.count - maxCount)
        }
    }

    private func recordTheme(_ theme: String) {
        recordBounded(theme, maxCount: 6, into: &recentThemes)
    }

    private func recordSeedKey(_ key: String) {
        recordBounded(key, maxCount: 12, into: &recentSeedKeys)
    }

    private func recordPlayedTrackID(_ id: String) {
        recordBounded(id, maxCount: 40, into: &sessionPlayedTrackIDs)
        recordBounded(id, maxCount: 80, into: &recentlyServedTrackIDs)
        if let artist = knownTracksByID[id]?.artist {
            recordArtistOccurrence(artist)
        }
    }

    private func recordServedSet(_ tracks: [Track]) {
        for track in tracks {
            recordBounded(track.id, maxCount: 80, into: &recentlyServedTrackIDs)
            recordArtistOccurrence(track.artist)
        }
    }

    private func recordArtistOccurrence(_ artist: String) {
        let clean = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        recentArtistWindow.append(clean)
        if recentArtistWindow.count > 28 {
            recentArtistWindow.removeFirst(recentArtistWindow.count - 28)
        }
    }

    private func overplayedRecentArtists() -> [String] {
        var counts: [String: (display: String, count: Int)] = [:]
        for artist in recentArtistWindow {
            let key = DJCuratorFilter.normalizedArtistKey(artist)
            guard !key.isEmpty else { continue }
            var entry = counts[key] ?? (display: artist, count: 0)
            entry.count += 1
            counts[key] = entry
        }
        return counts.values
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }
            .prefix(12)
            .map(\.display)
    }

    private func seedKey(for strategy: DJSeedStrategy) -> String {
        switch strategy {
        case let .homePlaylist(browseID, _):
            return "playlist:\(browseID)"
        case let .homeAlbum(browseID, _):
            return "album:\(browseID)"
        case .personalizedHome:
            return "personalized_home"
        case let .trackRadio(trackID, _):
            return "radio:\(trackID)"
        case .likedRediscovery:
            return "liked_rediscovery"
        case .recentMix:
            return "recent_mix"
        case let .moodChip(params, _):
            return "mood:\(params)"
        case let .search(query, _):
            return "search:\(query.lowercased())"
        }
    }

    private func directionRequestsSpecificArtist(in tracks: [Track], directionOverride: DJDirection? = nil) -> Bool {
        let activeDirection = directionOverride ?? direction
        guard !activeDirection.isEmpty else { return false }
        let combined = "\(activeDirection.vibe) \(activeDirection.notes)".lowercased()
        let artistKeys = Set(tracks.map { DJCuratorFilter.normalizedArtistKey($0.artist) }.filter { $0.count >= 3 })
        return artistKeys.contains { combined.contains($0) }
    }

    private func diversifyPool(
        _ collected: [Track],
        sources: [String: String],
        anchor: Track? = nil,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil,
        ignoreCooldowns: Bool = false
    ) -> (tracks: [Track], sources: [String: String]) {
        var trace: [String] = []
        return diversifyPool(
            collected,
            sources: sources,
            anchor: anchor,
            directionOverride: directionOverride,
            configOverride: configOverride,
            ignoreCooldowns: ignoreCooldowns,
            trace: &trace
        )
    }

    private func diversifyPool(
        _ collected: [Track],
        sources: [String: String],
        anchor: Track? = nil,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil,
        ignoreCooldowns: Bool = false,
        trace: inout [String]
    ) -> (tracks: [Track], sources: [String: String]) {
        let activeDirection = directionOverride ?? direction
        let activeConfig = configOverride ?? curationConfig
        var excludingIDs = Set<String>()
        if let anchor { excludingIDs.insert(anchor.id) }
        if let currentID = playbackStore.currentTrack?.id { excludingIDs.insert(currentID) }

        let served = ignoreCooldowns ? Set<String>() : Set(recentlyServedTrackIDs).union(sessionPlayedTrackIDs)
        let recentlyPlayed = ignoreCooldowns ? Set<String>() : Set(libraryStore.recentPlayHistory(limit: 20).map(\.id))
        let cooledArtists = ignoreCooldowns ? [] : overplayedRecentArtists()
        let requestsSpecificArtist = directionRequestsSpecificArtist(in: collected, directionOverride: activeDirection)
        let maxPerArtist = requestsSpecificArtist ? max(activeConfig.maxPerArtist, 8) : activeConfig.maxPerArtist
        let maxPerAlbum = requestsSpecificArtist ? max(activeConfig.maxPerAlbum, 2) : activeConfig.maxPerAlbum
        let poolLimit = max(72, activeConfig.candidateLimit)

        let diversified = DJCuratorFilter.diversifyCandidates(
            collected,
            recentlyServedIDs: served,
            recentlyPlayedIDs: recentlyPlayed,
            recentArtists: cooledArtists,
            excludingIDs: excludingIDs,
            maxPerArtist: maxPerArtist,
            maxPerAlbum: maxPerAlbum,
            limit: poolLimit
        )
        trace.append(
            "[diversify] in=\(collected.count) out=\(diversified.count) maxArtist=\(maxPerArtist) maxAlbum=\(maxPerAlbum) servedExcl=\(served.count) recentPlayedExcl=\(recentlyPlayed.count) cooledArtists=\(cooledArtists.count)"
        )
        let filteredSources = diversified.reduce(into: [String: String]()) { map, track in
            map[track.id] = sources[track.id] ?? "pool"
        }
        return (diversified, filteredSources)
    }

    private func registerTracks(_ tracks: [Track]) {
        for track in tracks {
            knownTracksByID[track.id] = track
        }
    }

    private func appendFilteredTracks(
        _ tracks: [Track],
        label: String,
        allowCoversAndRemixes: Bool,
        into collected: inout [Track],
        sources: inout [String: String],
        seen: inout Set<String>
    ) {
        var droppedCounts: [String: Int] = [:]
        appendFilteredTracks(
            tracks,
            label: label,
            allowCoversAndRemixes: allowCoversAndRemixes,
            into: &collected,
            sources: &sources,
            seen: &seen,
            droppedCounts: &droppedCounts
        )
    }

    private func appendFilteredTracks(
        _ tracks: [Track],
        label: String,
        allowCoversAndRemixes: Bool,
        avoidArtists: [String]? = nil,
        into collected: inout [Track],
        sources: inout [String: String],
        seen: inout Set<String>,
        droppedCounts: inout [String: Int]
    ) {
        let effectiveAvoid = avoidArtists ?? direction.avoidArtists
        for track in tracks {
            if seen.contains(track.id) {
                droppedCounts["dup", default: 0] += 1
                continue
            }
            if libraryStore.isTrackDisliked(track.id) {
                droppedCounts["disliked", default: 0] += 1
                continue
            }
            if track.isVideoOrUGC {
                droppedCounts["video", default: 0] += 1
                continue
            }
            if !DJCuratorFilter.isAllowedTrack(
                track,
                avoidArtists: effectiveAvoid,
                allowCoversAndRemixes: allowCoversAndRemixes
            ) {
                droppedCounts["coverOrAvoid", default: 0] += 1
                continue
            }
            seen.insert(track.id)
            collected.append(track)
            sources[track.id] = label
        }
    }

    private func appendRadioExpansion(
        from seedPool: [Track],
        allowCoversAndRemixes: Bool,
        maxSeeds: Int,
        maxPerSeed: Int,
        avoidArtists: [String]? = nil,
        ignoreCooldowns: Bool = false,
        recordHistory: Bool = true,
        into collected: inout [Track],
        sources: inout [String: String],
        seen: inout Set<String>
    ) async {
        var droppedCounts: [String: Int] = [:]
        var trace: [String] = []
        await appendRadioExpansion(
            from: seedPool,
            allowCoversAndRemixes: allowCoversAndRemixes,
            maxSeeds: maxSeeds,
            maxPerSeed: maxPerSeed,
            avoidArtists: avoidArtists,
            ignoreCooldowns: ignoreCooldowns,
            recordHistory: recordHistory,
            into: &collected,
            sources: &sources,
            seen: &seen,
            droppedCounts: &droppedCounts,
            trace: &trace
        )
    }

    private func appendRadioExpansion(
        from seedPool: [Track],
        allowCoversAndRemixes: Bool,
        maxSeeds: Int,
        maxPerSeed: Int,
        avoidArtists: [String]? = nil,
        ignoreCooldowns: Bool = false,
        recordHistory: Bool = true,
        into collected: inout [Track],
        sources: inout [String: String],
        seen: inout Set<String>,
        droppedCounts: inout [String: Int],
        trace: inout [String]
    ) async {
        let effectiveAvoidArtists = avoidArtists ?? direction.avoidArtists
        let excludedIDs = ignoreCooldowns ? Set<String>() : Set(recentlyServedTrackIDs).union(sessionPlayedTrackIDs)
        let seeds = DJCuratorFilter.selectRadioSeeds(
            from: seedPool,
            excludingIDs: excludedIDs,
            recentArtists: ignoreCooldowns ? [] : overplayedRecentArtists(),
            avoidArtists: effectiveAvoidArtists,
            allowCoversAndRemixes: allowCoversAndRemixes,
            limit: maxSeeds
        )
        guard !seeds.isEmpty else {
            trace.append("[radio] no eligible seeds found")
            return
        }

        let backend = playbackStore.backend
        let fetchedSlices: [(seed: Track, tracks: [Track])] = await withTaskGroup(
            of: (Int, Track, [Track]).self
        ) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let tracks = (try? await backend.fetchUpNext(
                        videoID: seed.id,
                        playlistID: seed.radioPlaylistID
                    )) ?? []
                    return (index, seed, tracks)
                }
            }
            var ordered: [(Int, Track, [Track])] = []
            for await entry in group {
                ordered.append(entry)
            }
            return ordered
                .sorted { $0.0 < $1.0 }
                .map { ($0.1, $0.2) }
        }

        for (seed, rawTracks) in fetchedSlices {
            if !rawTracks.isEmpty && recordHistory {
                recordSeedKey("radio:\(seed.id)")
            }
            let before = collected.count
            appendFilteredTracks(
                Array(rawTracks.shuffled().prefix(maxPerSeed)),
                label: "radio:\(seed.artist)",
                allowCoversAndRemixes: allowCoversAndRemixes,
                avoidArtists: effectiveAvoidArtists,
                into: &collected,
                sources: &sources,
                seen: &seen,
                droppedCounts: &droppedCounts
            )
            trace.append(
                "[radio] seed='\(seed.title) — \(seed.artist)' hasPlaylistID=\(seed.radioPlaylistID != nil) raw=\(rawTracks.count) added=\(collected.count - before)"
            )
        }
    }

    private func gatherCandidates(
        bucket: Int,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil,
        ignoreCooldowns: Bool = false,
        recordHistory: Bool = true
    ) async -> (tracks: [Track], sources: [String: String]) {
        var trace: [String] = []
        return await gatherCandidates(
            bucket: bucket,
            directionOverride: directionOverride,
            configOverride: configOverride,
            ignoreCooldowns: ignoreCooldowns,
            recordHistory: recordHistory,
            trace: &trace
        )
    }

    private func gatherCandidates(
        bucket: Int,
        directionOverride: DJDirection? = nil,
        configOverride: DJCurationConfig? = nil,
        ignoreCooldowns: Bool = false,
        recordHistory: Bool = true,
        trace: inout [String]
    ) async -> (tracks: [Track], sources: [String: String]) {
        let activeDirection = directionOverride ?? direction
        let activeConfig = configOverride ?? curationConfig
        var collected: [Track] = []
        var sources: [String: String] = [:]
        var seen = Set<String>()
        var droppedCounts: [String: Int] = [:]
        let allowCovers = DJCuratorFilter.directionAllowsCoversOrRemixes(activeDirection)

        func add(_ tracks: [Track], label: String) {
            appendFilteredTracks(
                tracks,
                label: label,
                allowCoversAndRemixes: allowCovers,
                avoidArtists: activeDirection.avoidArtists,
                into: &collected,
                sources: &sources,
                seen: &seen,
                droppedCounts: &droppedCounts
            )
        }

        let history = libraryStore.recentPlayHistory(limit: 35)
        let topPlayed = libraryStore.topPlayHistory(limit: 35).map(\.track)
        let liked = libraryStore.savedLikedTracks(limit: 60).shuffled()
        let homeShelves: [BrowseShelf]
        let commuteShelves: [BrowseShelf]
        switch activeConfig.feedSourceMode {
        case .homeOnly:
            homeShelves = await loadHomeFeedShelves()
            commuteShelves = []
        case .commuteOnly:
            homeShelves = []
            commuteShelves = await loadCommuteFeedShelves()
        case .auto:
            homeShelves = await loadHomeFeedShelves()
            commuteShelves = activeDirection.isEmpty ? await loadCommuteFeedShelves() : homeShelves
        }
        let commuteSeeds = DJCuratorFilter.extractCommuteSeeds(
            from: commuteShelves,
            avoidArtists: activeDirection.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )
        let personalizedShelves: [BrowseShelf] = switch activeConfig.feedSourceMode {
        case .homeOnly: homeShelves
        case .commuteOnly: commuteShelves
        case .auto: activeDirection.isEmpty ? (homeShelves + commuteShelves) : homeShelves
        }
        let personalizedSeeds = DJCuratorFilter.extractPersonalizedSeeds(
            from: personalizedShelves,
            avoidArtists: activeDirection.avoidArtists,
            allowCoversAndRemixes: allowCovers
        )
        let supermixPlaylists = prioritizeSeeds(commuteSeeds.supermixes, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
        let personalizedPlaylists = prioritizeSeeds(personalizedSeeds.playlists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
        let commuteOther = prioritizeSeeds(commuteSeeds.commutePlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
        let tryNewPlaylists = prioritizeSeeds(commuteSeeds.trySomethingNewPlaylists, prefix: "playlist", id: \.id, ignoreCooldowns: ignoreCooldowns)
        let albums = prioritizeSeeds(personalizedSeeds.albums + commuteSeeds.albums, prefix: "album", id: \.id, ignoreCooldowns: ignoreCooldowns)

        func addLightTryNew(limit: Int) async {
            guard limit > 0 else { return }
            var remaining = limit
            for item in commuteSeeds.trySomethingNewTracks.shuffled().prefix(remaining) {
                let before = collected.count
                add([item.track], label: "try-new:\(item.shelfTitle)")
                if collected.count > before {
                    remaining -= 1
                }
            }
            if remaining > 0,
               let tryPlaylist = tryNewPlaylists.first,
               let tryDetail = try? await playbackStore.backend.fetchAlbum(browseID: tryPlaylist.id) {
                add(Array(tryDetail.tracks.shuffled().prefix(remaining)), label: "try-new:\(tryPlaylist.title)")
            }
        }

        if bucket == 0 {
            for playlist in (supermixPlaylists + personalizedPlaylists + commuteOther).prefix(2) {
                if let detail = try? await playbackStore.backend.fetchAlbum(browseID: playlist.id) {
                    add(Array(detail.tracks.shuffled().prefix(22)), label: "mix:\(playlist.title)")
                }
            }
            for item in personalizedSeeds.tracks.shuffled().prefix(activeConfig.personalizedTracksTarget) {
                add([item.track], label: "personalized:\(item.shelfTitle)")
            }
            await addLightTryNew(limit: activeConfig.tryNewMaxTracks)
        } else if bucket == 1, !albums.isEmpty {
            for album in albums.prefix(2) {
                if let detail = try? await playbackStore.backend.fetchAlbum(browseID: album.id) {
                    add(Array(detail.tracks.shuffled().prefix(3)), label: "album:\(album.title)")
                }
            }
            if let supermix = (supermixPlaylists + personalizedPlaylists + commuteOther).first,
               let detail = try? await playbackStore.backend.fetchAlbum(browseID: supermix.id) {
                add(Array(detail.tracks.shuffled().prefix(20)), label: "mix:\(supermix.title)")
            }
            for item in personalizedSeeds.tracks.shuffled().prefix(activeConfig.personalizedTracksTarget) {
                add([item.track], label: "personalized:\(item.shelfTitle)")
            }
            await addLightTryNew(limit: min(activeConfig.tryNewMaxTracks, 3))
        } else if bucket == 3 {
            for item in personalizedSeeds.tracks.shuffled().prefix(activeConfig.personalizedTracksTarget) {
                add([item.track], label: "personalized:\(item.shelfTitle)")
            }
            if let supermix = (supermixPlaylists + personalizedPlaylists + commuteOther).first,
               let detail = try? await playbackStore.backend.fetchAlbum(browseID: supermix.id) {
                add(Array(detail.tracks.shuffled().prefix(18)), label: "mix:\(supermix.title)")
            }
            add(Array(liked.prefix(16)), label: "liked")
            await addLightTryNew(limit: min(activeConfig.tryNewMaxTracks, 3))
        }

        if activeConfig.radioSeedCount > 0 {
            let fallbackRadioPool =
                liked
                + topPlayed
                + personalizedSeeds.tracks.map(\.track).shuffled()
                + ([playbackStore.currentTrack].compactMap { $0 })
                + history.shuffled()
                + collected.shuffled()
            await appendRadioExpansion(
                from: fallbackRadioPool,
                allowCoversAndRemixes: allowCovers,
                maxSeeds: bucket == 2 ? max(activeConfig.radioSeedCount, 2) : activeConfig.radioSeedCount,
                maxPerSeed: activeConfig.radioTracksPerSeed,
                avoidArtists: activeDirection.avoidArtists,
                ignoreCooldowns: ignoreCooldowns,
                recordHistory: recordHistory,
                into: &collected,
                sources: &sources,
                seen: &seen,
                droppedCounts: &droppedCounts,
                trace: &trace
            )
        }

        if collected.count < 24 {
            for item in personalizedSeeds.tracks.shuffled().prefix(activeConfig.personalizedTracksTarget) {
                add([item.track], label: "personalized:\(item.shelfTitle)")
            }
            add(Array(history.prefix(15)), label: "recent")
            add(Array(liked.prefix(15)), label: "liked")
        }
        let diversified = diversifyPool(
            collected,
            sources: sources,
            directionOverride: activeDirection,
            configOverride: activeConfig,
            ignoreCooldowns: ignoreCooldowns,
            trace: &trace
        )
        if recordHistory {
            registerTracks(diversified.tracks)
        }
        return diversified
    }

    private func buildTasteProfile() -> DJTasteProfile {
        let topEntries = libraryStore.topPlayHistory(limit: 40)
            .filter { !libraryStore.isTrackDisliked($0.track.id) }
        var artistCounts: [String: (display: String, totalPlays: Int)] = [:]
        for entry in topEntries {
            let key = DJCuratorFilter.normalizedArtistKey(entry.track.artist)
            guard !key.isEmpty else { continue }
            var bucket = artistCounts[key] ?? (display: entry.track.artist, totalPlays: 0)
            bucket.totalPlays += max(1, entry.playCount)
            artistCounts[key] = bucket
        }
        let topArtists = artistCounts.values
            .sorted { $0.totalPlays > $1.totalPlays }
            .prefix(12)
            .map(\.display)
        let savedArtists = libraryStore.savedArtistNames(limit: 16)
        let liked = libraryStore.savedLikedTracks(limit: 20)
            .filter { !libraryStore.isTrackDisliked($0.id) }
        return DJTasteProfile(
            topPlayedArtists: topArtists,
            savedArtists: savedArtists,
            likedTracks: Array(liked.prefix(8)),
            topPlayedTracks: Array(topEntries.map(\.track).prefix(8))
        )
    }

    private func filterCleanMusicTracks(_ tracks: [Track], allowCoversAndRemixes: Bool? = nil) -> [Track] {
        let allow = allowCoversAndRemixes ?? DJCuratorFilter.directionAllowsCoversOrRemixes(direction)
        return tracks.filter { track in
            guard !libraryStore.isTrackDisliked(track.id) else { return false }
            return DJCuratorFilter.isAllowedTrack(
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
                let seeds = page.map {
                    DJCuratorFilter.extractCommuteSeeds(
                        from: $0.shelves,
                        avoidArtists: direction.avoidArtists,
                        allowCoversAndRemixes: allowCovers
                    )
                } ?? DJCommuteSeedPool()
                let tracks = (seeds.trySomethingNewTracks + seeds.looseTracks).map(\.track)
                let allPlaylists = seeds.supermixes + seeds.trySomethingNewPlaylists + seeds.commutePlaylists
                registerTracks(tracks)
                let chipDicts = (page?.chips ?? cachedMoodChips).prefix(10).compactMap { chip -> [String: String]? in
                    guard let params = chip.params, !params.isEmpty else { return nil }
                    return ["title": chip.title, "params": params]
                }
                let playlistDicts = allPlaylists.prefix(10).map { ["id": $0.id, "title": $0.title, "shelf": $0.shelfTitle] }
                let albumDicts = seeds.albums.prefix(8).map { ["id": $0.id, "title": $0.title, "artist": $0.artist, "shelf": $0.shelfTitle] }
                return encodeJSON([
                    "tracks": tracks.prefix(15).map(trackDictionary),
                    "playlists": playlistDicts,
                    "albums": albumDicts,
                    "mood_chips": chipDicts
                ])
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
                  !libraryStore.isTrackDisliked(id),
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

    private func persistCurationConfig() {
        if let data = try? JSONEncoder().encode(curationConfig) {
            UserDefaults.standard.set(data, forKey: Self.curationConfigDefaultsKey)
        }
    }
}
