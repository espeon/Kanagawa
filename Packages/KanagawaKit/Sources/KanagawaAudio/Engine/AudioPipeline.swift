import AVFAudio
import Foundation
import KanagawaCore

public enum AudioPipelineEvent: Sendable {
    case buffering(trackID: String, position: TimeInterval)
    case started(trackID: String, duration: TimeInterval)
    case progress(trackID: String, position: TimeInterval, duration: TimeInterval)
    case paused(trackID: String, position: TimeInterval)
    case crossfadeStarting(fromTrackID: String, toTrackID: String, fadeDuration: TimeInterval)
    case crossfadeTransitioned(fromTrackID: String, toTrackID: String, startPosition: TimeInterval, duration: TimeInterval)
    case trackFinished(trackID: String)
    case streamInterrupted(trackID: String, position: TimeInterval, httpStatus: Int?, message: String)
    case failed(trackID: String, message: String)
}

public actor AudioPipeline {
    public nonisolated let events: AsyncStream<AudioPipelineEvent>
    private let eventContinuation: AsyncStream<AudioPipelineEvent>.Continuation

    private let cache: ProgressiveRangeCache
    private let featuresCache: TrackAudioFeaturesCache
    private let engineController = AudioEngineController()

    private struct PCMAnalysisAccumulator {
        let trackID: String
        var sampleRate: Double
        var samples: [Float] = []
    }

    private var currentStream: ResolvedStream?
    private var currentDemuxer: (any AudioPacketDemuxer)?
    private var currentDecoder: (any AudioPacketDecoder)?
    private var currentDuration: TimeInterval = 0
    private var currentPosition: TimeInterval = 0
    private var seekAnchorSeconds: TimeInterval = 0
    private var pendingSeekTarget: TimeInterval = 0
    private var hasStartedPlayback = false
    private var inFlightDuration: TimeInterval = 0
    private var remainingCodecDelaySamples = 0
    private var isPaused = false
    private var loudnessNormalizationEnabled = true
    private var playbackGeneration = UUID()
    private var feederTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?

    private var crossfadeDuration: TimeInterval = 0
    private var crossfadeMode: CrossfadeMode = .auto
    private var allowIntroSkip = false
    private var mixAggression: Double = 0.90
    private var queuedNextStream: ResolvedStream?
    private var crossfadeTask: Task<Void, Never>?
    private var fadeOutTask: Task<Void, Never>?
    private var fadeOutFeederTask: Task<Void, Never>?
    private var fadeOutDemuxer: (any AudioPacketDemuxer)?
    private var fadeOutDecoder: (any AudioPacketDecoder)?
    private var fadeOutInFlightDuration: TimeInterval = 0
    private var fadeOutGeneration = UUID()
    private var standbyFeederTask: Task<Void, Never>?
    private var standbyDemuxer: (any AudioPacketDemuxer)?
    private var standbyDecoder: (any AudioPacketDecoder)?
    private var standbyStreamTrackID: String?
    private var standbyInFlightDuration: TimeInterval = 0
    private var standbyGeneration = UUID()
    private var standbyFirstScheduledPTS: TimeInterval = 0
    private var standbyFirstBufferReady = false
    private var standbyFailedOrEnded = false
    private var isCrossfading = false
    private var activeAnalysis: PCMAnalysisAccumulator?
    private var standbyAnalysis: PCMAnalysisAccumulator?
    private var activeOutroDetector = OutroSilenceDetector()
    private var activeBeatPhaseTracker = LiveBeatPhaseTracker()
    private var activeLoopRecorder = BeatLoopRecorder()
    private var fadeOutLoopBuffer: AVAudioPCMBuffer?
    private var outgoingTailVocalPresence: Double = 0
    private var preAnalysisTask: Task<Void, Never>?
    private var rateEaseTask: Task<Void, Never>?

    public init(
        cache: ProgressiveRangeCache = ProgressiveRangeCache(),
        featuresCache: TrackAudioFeaturesCache = .shared
    ) {
        self.cache = cache
        self.featuresCache = featuresCache
        let (stream, continuation) = AsyncStream.makeStream(of: AudioPipelineEvent.self)
        self.events = stream
        self.eventContinuation = continuation
    }

    deinit {
        feederTask?.cancel()
        progressTask?.cancel()
        crossfadeTask?.cancel()
        fadeOutTask?.cancel()
        fadeOutFeederTask?.cancel()
        standbyFeederTask?.cancel()
        preAnalysisTask?.cancel()
        rateEaseTask?.cancel()
        eventContinuation.finish()
    }

    public func play(stream: ResolvedStream, startTime: TimeInterval = 0) async {
        cancelTasks()
        let generation = UUID()
        playbackGeneration = generation
        currentStream = stream
        AppLogStore.shared.log(
            "Pipeline start track=\(stream.trackID) client=\(stream.clientName) itag=\(stream.itag) startTime=\(String(format: "%.1f", startTime))s",
            level: .info,
            category: "AudioPipeline"
        )

        let reader = await cache.reader(for: stream)
        await startPlayback(
            trackID: stream.trackID,
            container: stream.container,
            reader: reader,
            duration: stream.duration,
            loudnessDb: stream.loudnessDb,
            startTime: startTime,
            generation: generation
        )
    }

    public func playLocalFile(
        url: URL,
        trackID: String,
        container: AudioContainer,
        duration: TimeInterval?,
        loudnessDb: Double?,
        startTime: TimeInterval = 0
    ) async {
        cancelTasks()
        let generation = UUID()
        playbackGeneration = generation
        currentStream = ResolvedStream(
            trackID: trackID,
            url: url,
            itag: container == .webmOpus ? 774 : 141,
            container: container,
            mimeType: container == .webmOpus ? "audio/webm" : "audio/mp4",
            bitrate: 256_000,
            duration: duration,
            loudnessDb: loudnessDb,
            clientName: "Offline",
            expiresAt: .distantFuture
        )

        let reader = LocalFileByteRangeReader(fileURL: url)
        await startPlayback(
            trackID: trackID,
            container: container,
            reader: reader,
            duration: duration,
            loudnessDb: loudnessDb,
            startTime: startTime,
            generation: generation
        )
    }

    private func startPlayback(
        trackID: String,
        container: AudioContainer,
        reader: any ByteRangeReader,
        duration: TimeInterval?,
        loudnessDb: Double?,
        startTime: TimeInterval,
        generation: UUID
    ) async {
        isPaused = false
        hasStartedPlayback = false
        inFlightDuration = 0
        let targetStart = max(0, startTime)
        pendingSeekTarget = targetStart
        seekAnchorSeconds = targetStart
        currentPosition = targetStart
        currentDuration = duration ?? 0

        engineController.stop(deck: engineController.activeDeck)
        engineController.applyLoudnessNormalization(
            loudnessDb: loudnessDb,
            enabled: loudnessNormalizationEnabled,
            on: engineController.activeDeck
        )
        engineController.setDeckFadeGain(1.0, on: engineController.activeDeck)

        activeOutroDetector = OutroSilenceDetector()
        activeBeatPhaseTracker.reset()
        activeLoopRecorder.reset()
        outgoingTailVocalPresence = 0
        activeAnalysis = await featuresCache.features(for: trackID) == nil
            ? PCMAnalysisAccumulator(trackID: trackID, sampleRate: 24_000)
            : nil

        eventContinuation.yield(.buffering(trackID: trackID, position: seekAnchorSeconds))

        do {
            let demuxer = Self.makeDemuxer(for: container, reader: reader)
            let header = try await demuxer.parseHeader()
            guard playbackGeneration == generation else { return }

            if let headerDuration = header.durationSeconds, headerDuration > 0 {
                currentDuration = headerDuration
            }
            let decoder = try Self.makeDecoder(for: header)

            if seekAnchorSeconds > 0 {
                try await demuxer.seek(toTime: seekAnchorSeconds)
                remainingCodecDelaySamples = 0
            } else {
                remainingCodecDelaySamples = header.codecDelaySamples
            }

            currentDemuxer = demuxer
            currentDecoder = decoder

            startLoops(trackID: trackID, generation: generation)
        } catch {
            guard playbackGeneration == generation else { return }
            eventContinuation.yield(.failed(trackID: trackID, message: error.localizedDescription))
        }
    }

    public func preloadNext(stream: ResolvedStream) async {
        let reader = await cache.reader(for: stream)
        _ = try? await reader.read(offset: 0, length: 256 * 1024)
        await preAnalyzeIfNeeded(stream: stream)
    }

    public func setCrossfadeDuration(_ seconds: TimeInterval) {
        crossfadeDuration = min(max(seconds, 0), 12)
        if crossfadeDuration <= 0, isCrossfading {
            cancelCrossfade()
        }
    }

    public func setCrossfadeMode(_ mode: CrossfadeMode) {
        crossfadeMode = mode
        if mode == .off, isCrossfading {
            cancelCrossfade()
        }
    }

    public func setAllowIntroSkip(_ enabled: Bool) {
        allowIntroSkip = enabled
        if enabled {
            Task.detached(priority: .utility) {
                _ = await CoreMLBeatTracker.shared.ensureModelAvailableIfNeeded()
            }
        }
    }

    public func setMixAggression(_ aggression: Double) {
        mixAggression = min(max(aggression, 0.0), 1.0)
    }

    public func setNextStreamForCrossfade(_ stream: ResolvedStream?) async {
        queuedNextStream = stream
        if isCrossfading, stream?.trackID != standbyStreamTrackID {
            cancelCrossfade()
        }
        if let stream, stream.clientName == "Offline" {
            await preAnalyzeIfNeeded(stream: stream)
        }
    }

    public func pause() {
        guard !isPaused else { return }
        isPaused = true
        updateMeasuredPosition()
        engineController.pause()
        if let trackID = currentStream?.trackID {
            eventContinuation.yield(.paused(trackID: trackID, position: currentPosition))
        }
    }

    public func resume() {
        guard isPaused, let stream = currentStream else { return }
        if feederTask == nil {
            isPaused = false
            AppLogStore.shared.log(
                "Resume requested with dead feeder track=\(stream.trackID) pos=\(String(format: "%.1f", currentPosition))s",
                level: .warning,
                category: "AudioPipeline"
            )
            eventContinuation.yield(
                .streamInterrupted(
                    trackID: stream.trackID,
                    position: currentPosition,
                    httpStatus: nil,
                    message: "Audio stream stopped unexpectedly."
                )
            )
            return
        }
        isPaused = false
        do {
            try engineController.resume(includeStandby: isCrossfading || fadeOutTask != nil)
            eventContinuation.yield(.progress(trackID: stream.trackID, position: currentPosition, duration: currentDuration))
        } catch {
            eventContinuation.yield(.failed(trackID: stream.trackID, message: error.localizedDescription))
        }
    }

    public func seek(to seconds: TimeInterval) async {
        guard let stream = currentStream, let demuxer = currentDemuxer else { return }
        cancelTasks()
        let generation = UUID()
        playbackGeneration = generation

        let clamped = max(0, currentDuration > 0 ? min(seconds, currentDuration) : seconds)
        hasStartedPlayback = false
        pendingSeekTarget = clamped
        seekAnchorSeconds = clamped
        currentPosition = clamped
        inFlightDuration = 0
        remainingCodecDelaySamples = 0
        activeOutroDetector = OutroSilenceDetector()
        activeBeatPhaseTracker.reset()
        activeLoopRecorder.reset()
        outgoingTailVocalPresence = 0

        engineController.stop(deck: engineController.activeDeck)
        currentDecoder?.reset()
        eventContinuation.yield(.buffering(trackID: stream.trackID, position: clamped))

        do {
            try await demuxer.seek(toTime: clamped)
            guard playbackGeneration == generation else { return }
            startLoops(trackID: stream.trackID, generation: generation)
        } catch {
            guard playbackGeneration == generation else { return }
            eventContinuation.yield(.failed(trackID: stream.trackID, message: error.localizedDescription))
        }
    }

    public func stop() {
        cancelTasks()
        playbackGeneration = UUID()
        currentStream = nil
        currentDemuxer = nil
        currentDecoder = nil
        inFlightDuration = 0
        hasStartedPlayback = false
        pendingSeekTarget = 0
        seekAnchorSeconds = 0
        currentPosition = 0
        currentDuration = 0
        activeAnalysis = nil
        activeOutroDetector = OutroSilenceDetector()
        activeBeatPhaseTracker.reset()
        activeLoopRecorder.reset()
        outgoingTailVocalPresence = 0
        isPaused = false
        engineController.stop()
    }

    public func setLoudnessNormalization(enabled: Bool) {
        loudnessNormalizationEnabled = enabled
        engineController.applyLoudnessNormalization(
            loudnessDb: currentStream?.loudnessDb,
            enabled: enabled,
            on: engineController.activeDeck
        )
    }

    public func setVolume(_ volume: Float) {
        engineController.setOutputVolume(volume)
    }

    public func setEQBand(index: Int, gainDb: Float) {
        engineController.setEQBand(index: index, gainDb: gainDb)
    }

    public func applyEQ(_ configuration: EQConfiguration) {
        engineController.setEQEnabled(configuration.isEnabled)
        for (index, gain) in configuration.bands.enumerated() {
            engineController.setEQBand(index: index, gainDb: gain)
        }
    }

    public nonisolated func playDJVoice(data: Data, duckMusic: Bool = true) async throws {
        try await engineController.playVoiceAudio(data: data, duckMusic: duckMusic)
    }

    public nonisolated func stopDJVoice() {
        engineController.stopVoiceAudio()
    }

    // MARK: - Private Pipeline Mechanics

    private static func makeDemuxer(for container: AudioContainer, reader: any ByteRangeReader) -> any AudioPacketDemuxer {
        switch container {
        case .webmOpus:
            WebMOpusDemuxer(reader: reader)
        case .fmp4AAC:
            FMP4AACDemuxer(reader: reader)
        }
    }

    private static func makeDecoder(for header: DemuxerHeader) throws -> any AudioPacketDecoder {
        switch header.container {
        case .webmOpus:
            try OpusPacketDecoder(sampleRate: header.sampleRate, channelCount: header.channelCount)
        case .fmp4AAC:
            try AACPacketDecoder(
                sampleRate: header.sampleRate,
                channelCount: header.channelCount,
                magicCookie: header.magicCookie
            )
        }
    }

    private func cancelTasks() {
        rateEaseTask?.cancel()
        rateEaseTask = nil
        preAnalysisTask?.cancel()
        preAnalysisTask = nil
        cancelFadeOut()
        cancelCrossfade()
        feederTask?.cancel()
        feederTask = nil
        progressTask?.cancel()
        progressTask = nil
    }

    private func cancelFadeOut() {
        let wasFadingOut = (fadeOutTask != nil)
        fadeOutTask?.cancel()
        fadeOutTask = nil
        fadeOutFeederTask?.cancel()
        fadeOutFeederTask = nil
        fadeOutGeneration = UUID()
        fadeOutDemuxer = nil
        fadeOutDecoder = nil
        fadeOutInFlightDuration = 0
        fadeOutLoopBuffer = nil
        if wasFadingOut {
            engineController.stop(deck: engineController.standbyDeck)
            engineController.resetDeckMixControls(on: engineController.activeDeck)
        }
    }

    private func cancelCrossfade() {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        standbyFeederTask?.cancel()
        standbyFeederTask = nil
        standbyGeneration = UUID()
        standbyDemuxer = nil
        standbyDecoder = nil
        standbyStreamTrackID = nil
        standbyInFlightDuration = 0
        standbyFirstScheduledPTS = 0
        standbyFirstBufferReady = false
        standbyFailedOrEnded = false
        standbyAnalysis = nil
        if isCrossfading {
            engineController.stop(deck: engineController.standbyDeck)
            engineController.resetDeckMixControls(on: engineController.activeDeck)
        }
        isCrossfading = false
    }

    private func startLoops(trackID: String, generation: UUID) {
        let deck = engineController.activeDeck
        feederTask = Task { [weak self] in
            await self?.runFeederLoop(trackID: trackID, generation: generation, deck: deck, startsAsStandby: false)
        }
        progressTask = Task { [weak self] in
            await self?.runProgressLoop(trackID: trackID, generation: generation)
        }
    }

    private func runFeederLoop(
        trackID: String,
        generation: UUID,
        deck: DeckID,
        startsAsStandby: Bool,
        standbySeekTarget: TimeInterval = 0
    ) async {
        let targetLookaheadSeconds: TimeInterval = 5.0
        let maxSilenceSkipSeconds: TimeInterval = 4.0
        let analysisWindowSeconds: TimeInterval = 18.0
        var reachedEOF = false
        var skippedSilenceSeconds: TimeInterval = 0
        var hasDeliveredStandbyBuffer = false
        var localCodecDelay = startsAsStandby ? 0 : remainingCodecDelaySamples

        while !Task.isCancelled {
            let isActiveGen = (playbackGeneration == generation)
            let isFadeOutGen = (fadeOutGeneration == generation)
            let isStandbyGen = (standbyGeneration == generation)
            guard isActiveGen || isFadeOutGen || isStandbyGen else { return }

            let currentInFlight = if isActiveGen {
                inFlightDuration
            } else if isFadeOutGen {
                fadeOutInFlightDuration
            } else {
                standbyInFlightDuration
            }
            if isPaused || currentInFlight >= targetLookaheadSeconds {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }

            if reachedEOF {
                if isActiveGen {
                    if !isCrossfading && inFlightDuration <= 0.02 {
                        flushPendingAnalysis(isActiveGen: true, minDurationSeconds: 6.0)
                        eventContinuation.yield(.trackFinished(trackID: trackID))
                        return
                    }
                } else if isFadeOutGen {
                    if let loopBuffer = fadeOutLoopBuffer {
                        let loopDuration = Double(loopBuffer.frameLength) / loopBuffer.format.sampleRate
                        fadeOutInFlightDuration += loopDuration
                        engineController.scheduleBuffer(loopBuffer, on: deck) { [weak self] in
                            Task {
                                await self?.handleBufferCompleted(
                                    generation: generation,
                                    duration: loopDuration
                                )
                            }
                        }
                        continue
                    }
                    return
                } else if !hasDeliveredStandbyBuffer {
                    standbyFailedOrEnded = true
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }

            let demuxer: (any AudioPacketDemuxer)? = if isActiveGen {
                currentDemuxer
            } else if isFadeOutGen {
                fadeOutDemuxer
            } else {
                standbyDemuxer
            }
            let decoder: (any AudioPacketDecoder)? = if isActiveGen {
                currentDecoder
            } else if isFadeOutGen {
                fadeOutDecoder
            } else {
                standbyDecoder
            }
            guard let demuxer, let decoder else {
                return
            }

            do {
                guard let packet = try await demuxer.nextPacket() else {
                    reachedEOF = true
                    continue
                }
                guard !Task.isCancelled else { return }
                let stillActive = (playbackGeneration == generation)
                let stillFadeOut = (fadeOutGeneration == generation)
                let stillStandby = (standbyGeneration == generation)
                guard stillActive || stillFadeOut || stillStandby else { return }

                let rawPCM = try decoder.decode(packet)

                // Trim keyframes/cue packets that precede the exact seek target while keeping decoder state warm.
                if stillActive && !hasStartedPlayback && pendingSeekTarget > 0 && packet.ptsSeconds + packet.durationSeconds < pendingSeekTarget {
                    continue
                }

                let leadingTrim: Int
                if stillActive {
                    leadingTrim = min(remainingCodecDelaySamples, Int(rawPCM.frameLength))
                    remainingCodecDelaySamples -= leadingTrim
                } else {
                    leadingTrim = min(localCodecDelay, Int(rawPCM.frameLength))
                    localCodecDelay -= leadingTrim
                }

                let trailingTrim = min(
                    packet.discardPaddingSamplesAt48kHz,
                    max(0, Int(rawPCM.frameLength) - leadingTrim)
                )

                guard let pcm = PCMBufferTrimmer.trim(
                    rawPCM,
                    leadingFrames: AVAudioFrameCount(leadingTrim),
                    trailingFrames: AVAudioFrameCount(trailingTrim)
                ), pcm.frameLength > 0 else {
                    continue
                }

                let bufferDuration = Double(pcm.frameLength) / pcm.format.sampleRate

                if stillStandby && !stillActive && !hasDeliveredStandbyBuffer {
                    if standbySeekTarget > 0 && packet.ptsSeconds + packet.durationSeconds < standbySeekTarget {
                        continue
                    }
                    if standbySeekTarget == 0,
                       skippedSilenceSeconds < maxSilenceSkipSeconds,
                       AudioTrackAnalyzer.isSilentBuffer(pcm) {
                        skippedSilenceSeconds += bufferDuration
                        continue
                    }
                    hasDeliveredStandbyBuffer = true
                    standbyFirstScheduledPTS = packet.ptsSeconds
                    standbyFirstBufferReady = true
                }

                if stillActive {
                    inFlightDuration += bufferDuration
                } else if stillFadeOut {
                    fadeOutInFlightDuration += bufferDuration
                } else {
                    standbyInFlightDuration += bufferDuration
                }

                if stillActive || stillStandby {
                    accumulateAnalysisSamples(from: pcm, trackID: trackID, isActiveGen: stillActive, maxSeconds: analysisWindowSeconds)
                }
                if stillActive && currentDuration >= 25.0 {
                    let lowPulse = AudioTrackAnalyzer.lowBandPulse(of: pcm)
                    let remainingToEnd = currentDuration - packet.ptsSeconds
                    let liveVocal: Double? = remainingToEnd <= 38.0
                        ? AudioTrackAnalyzer.vocalPresence(of: pcm)
                        : nil
                    activeOutroDetector.observe(
                        ptsSeconds: packet.ptsSeconds,
                        bufferDuration: bufferDuration,
                        rmsDB: AudioTrackAnalyzer.rmsDB(of: pcm),
                        trackDuration: currentDuration,
                        lowBandPulse: lowPulse,
                        vocalPresence: liveVocal
                    )
                    activeBeatPhaseTracker.observe(ptsSeconds: packet.ptsSeconds, lowBandPulse: lowPulse)
                    if crossfadeDuration > 0 {
                        activeLoopRecorder.append(pcm, ptsSeconds: packet.ptsSeconds)
                    }
                    if remainingToEnd <= 28.0, let chunkVocal = liveVocal {
                        outgoingTailVocalPresence = outgoingTailVocalPresence * 0.80 + chunkVocal * 0.20
                    }
                }

                let isFirstActiveBuffer = stillActive && !hasStartedPlayback
                if isFirstActiveBuffer {
                    seekAnchorSeconds = packet.ptsSeconds
                    currentPosition = packet.ptsSeconds
                    pendingSeekTarget = 0
                }

                engineController.scheduleBuffer(pcm, on: deck) { [weak self] in
                    Task {
                        await self?.handleBufferCompleted(
                            generation: generation,
                            duration: bufferDuration
                        )
                    }
                }

                if isFirstActiveBuffer {
                    hasStartedPlayback = true
                    if !isPaused {
                        try engineController.startIfNeeded()
                    }
                    eventContinuation.yield(.started(trackID: trackID, duration: currentDuration))
                    eventContinuation.yield(.progress(trackID: trackID, position: currentPosition, duration: currentDuration))
                }
            } catch {
                guard !Task.isCancelled else { return }
                let stillActive = (playbackGeneration == generation)
                let stillFadeOut = (fadeOutGeneration == generation)
                let stillStandby = (standbyGeneration == generation)
                guard stillActive || stillFadeOut || stillStandby else { return }

                if stillFadeOut && !stillActive {
                    return
                }

                if stillStandby && !stillActive {
                    standbyFailedOrEnded = true
                    AppLogStore.shared.log(
                        "Standby crossfade feeder failed track=\(trackID) err=\(error.localizedDescription)",
                        level: .warning,
                        category: "AudioPipeline"
                    )
                    return
                }

                updateMeasuredPosition()
                progressTask?.cancel()
                progressTask = nil
                feederTask = nil
                engineController.stop(deck: engineController.activeDeck)
                hasStartedPlayback = false
                inFlightDuration = 0
                activeAnalysis = nil
                isPaused = false

                if case let RangeCacheError.httpStatus(code) = error {
                    AppLogStore.shared.log(
                        "Feeder interrupted track=\(trackID) status=\(code) pos=\(String(format: "%.1f", currentPosition))s",
                        level: .error,
                        category: "AudioPipeline"
                    )
                    eventContinuation.yield(
                        .streamInterrupted(
                            trackID: trackID,
                            position: currentPosition,
                            httpStatus: code,
                            message: error.localizedDescription
                        )
                    )
                } else if error is URLError || error is RangeCacheError {
                    AppLogStore.shared.log(
                        "Feeder interrupted track=\(trackID) pos=\(String(format: "%.1f", currentPosition))s err=\(error.localizedDescription)",
                        level: .error,
                        category: "AudioPipeline"
                    )
                    eventContinuation.yield(
                        .streamInterrupted(
                            trackID: trackID,
                            position: currentPosition,
                            httpStatus: nil,
                            message: error.localizedDescription
                        )
                    )
                } else {
                    AppLogStore.shared.log(
                        "Feeder failed track=\(trackID) pos=\(String(format: "%.1f", currentPosition))s err=\(error.localizedDescription)",
                        level: .error,
                        category: "AudioPipeline"
                    )
                    eventContinuation.yield(.failed(trackID: trackID, message: error.localizedDescription))
                }
                return
            }
        }
    }

    private func handleBufferCompleted(generation: UUID, duration: TimeInterval) {
        if playbackGeneration == generation {
            inFlightDuration = max(0, inFlightDuration - duration)
        } else if fadeOutGeneration == generation {
            fadeOutInFlightDuration = max(0, fadeOutInFlightDuration - duration)
        } else if standbyGeneration == generation {
            standbyInFlightDuration = max(0, standbyInFlightDuration - duration)
        }
    }

    private func accumulateAnalysisSamples(
        from pcm: AVAudioPCMBuffer,
        trackID: String,
        isActiveGen: Bool,
        maxSeconds: TimeInterval
    ) {
        let accumulator = isActiveGen ? activeAnalysis : standbyAnalysis
        guard var currentAcc = accumulator, currentAcc.trackID == trackID else { return }

        let targetRate = pcm.format.sampleRate / 2.0
        if targetRate > 0 {
            currentAcc.sampleRate = targetRate
        }
        let maxSamples = Int(maxSeconds * currentAcc.sampleRate)
        if currentAcc.samples.count < maxSamples {
            let chunk = AudioTrackAnalyzer.extractMonoSamples(from: pcm, decimationFactor: 2)
            currentAcc.samples.append(contentsOf: chunk)
        }

        if currentAcc.samples.count >= maxSamples {
            let samplesToAnalyze = currentAcc.samples
            let sampleRate = currentAcc.sampleRate
            if isActiveGen {
                activeAnalysis = nil
            } else {
                standbyAnalysis = nil
            }
            runAnalysisTask(trackID: trackID, samples: samplesToAnalyze, sampleRate: sampleRate)
        } else {
            if isActiveGen {
                activeAnalysis = currentAcc
            } else {
                standbyAnalysis = currentAcc
            }
        }
    }

    private func flushPendingAnalysis(isActiveGen: Bool, minDurationSeconds: TimeInterval) {
        let accumulator = isActiveGen ? activeAnalysis : standbyAnalysis
        if isActiveGen {
            activeAnalysis = nil
        } else {
            standbyAnalysis = nil
        }
        guard let accumulator,
              Double(accumulator.samples.count) >= minDurationSeconds * accumulator.sampleRate else {
            return
        }
        runAnalysisTask(
            trackID: accumulator.trackID,
            samples: accumulator.samples,
            sampleRate: accumulator.sampleRate
        )
    }

    private static func describeFeatures(_ f: TrackAudioFeatures?) -> String {
        guard let f else { return "unanalyzed" }
        let meterPart = f.beatsPerBar != 4 ? " \(f.beatsPerBar)/4" : ""
        let bpmText = f.bpm > 0 ? "\(Int(f.bpm.rounded())) BPM\(meterPart) (conf \(String(format: "%.2f", f.beatConfidence)))" : "no-bpm"
        let keyText = f.key?.camelotCode ?? "?"
        let fadeInPart = f.naturalFadeInSeconds >= 3.0 ? " fadeIn=\(String(format: "%.0f", f.naturalFadeInSeconds))s" : ""
        let mixOutPart = f.mixOutSeconds > 0 ? " mixOut=\(String(format: "%.1f", f.mixOutSeconds))s (\(f.outroKind.rawValue))" : ""
        let driftPart = f.tempoDriftBPM > 0.5 ? " drift=\(String(format: "%.1f", f.tempoDriftBPM))" : ""
        return "\(bpmText)\(driftPart) \(keyText) E=\(String(format: "%.2f", f.energy)) mixIn=\(String(format: "%.1f", f.mixInSeconds))s\(mixOutPart) voc=\(String(format: "%.2f", f.introVocalPresence))\(fadeInPart)"
    }

    private func runAnalysisTask(trackID: String, samples: [Float], sampleRate: Double) {
        let cache = featuresCache
        let useNeuralGrid = allowIntroSkip
        Task.detached(priority: .utility) {
            let features: TrackAudioFeatures
            let gridLabel: String
            if useNeuralGrid {
                let neural = await AudioTrackAnalyzer.analyzeWithNeuralGrid(
                    monoSamples: samples,
                    sampleRate: sampleRate,
                    trackID: trackID
                )
                features = neural.features
                gridLabel = neural.usedNeuralGrid ? "BeatThis" : "vDSP"
            } else {
                features = AudioTrackAnalyzer.analyze(
                    monoSamples: samples,
                    sampleRate: sampleRate,
                    trackID: trackID
                )
                gridLabel = "vDSP"
            }
            await cache.store(features)
            AppLogStore.shared.log(
                "Analyzed \(features.trackID): \(Self.describeFeatures(features)) (grid=\(gridLabel), window=\(String(format: "%.0f", features.analyzedDurationSeconds))s)",
                level: .info,
                category: "Mix"
            )
        }
    }

    /// Returns cached or freshly analyzed tempo/key features using the first `targetDuration` seconds of the stream.
    public func analyzeStreamFeatures(
        _ stream: ResolvedStream,
        targetDuration: TimeInterval = 18.0
    ) async -> TrackAudioFeatures? {
        if let cached = await featuresCache.features(for: stream.trackID),
           (!allowIntroSkip || cached.analyzedDurationSeconds >= 45.0 || targetDuration < 45.0) {
            return cached
        }
        return await Self.decodeAndAnalyzeFeatures(
            stream: stream,
            cache: cache,
            featuresCache: featuresCache,
            targetDuration: targetDuration,
            analyzeTail: allowIntroSkip && stream.clientName == "Offline",
            useNeuralGrid: allowIntroSkip
        )
    }

    private func preAnalyzeIfNeeded(stream: ResolvedStream) async {
        guard crossfadeDuration > 0 else { return }
        if let cached = await featuresCache.features(for: stream.trackID),
           (!allowIntroSkip || cached.analyzedDurationSeconds >= 45.0) {
            return
        }
        preAnalysisTask?.cancel()
        let cache = self.cache
        let featuresCache = self.featuresCache
        let targetDuration: TimeInterval = allowIntroSkip ? 60.0 : 12.0
        let shouldAnalyzeTail = allowIntroSkip && stream.clientName == "Offline"
        let useNeuralGrid = allowIntroSkip
        preAnalysisTask = Task.detached(priority: .utility) {
            _ = await Self.decodeAndAnalyzeFeatures(
                stream: stream,
                cache: cache,
                featuresCache: featuresCache,
                targetDuration: targetDuration,
                analyzeTail: shouldAnalyzeTail,
                useNeuralGrid: useNeuralGrid
            )
        }
    }

    private static func decodeAndAnalyzeFeatures(
        stream: ResolvedStream,
        cache: ProgressiveRangeCache,
        featuresCache: TrackAudioFeaturesCache,
        targetDuration: TimeInterval = 12.0,
        analyzeTail: Bool = false,
        useNeuralGrid: Bool = false
    ) async -> TrackAudioFeatures? {
        do {
            let reader: any ByteRangeReader = if stream.clientName == "Offline" {
                LocalFileByteRangeReader(fileURL: stream.url)
            } else {
                await cache.reader(for: stream)
            }
            guard !Task.isCancelled else { return nil }

            let demuxer = makeDemuxer(for: stream.container, reader: reader)
            let header = try await demuxer.parseHeader()
            guard !Task.isCancelled else { return nil }

            let decoder = try makeDecoder(for: header)
            var samples = [Float]()
            var analysisRate = 24_000.0
            var reachedEOF = false

            while !Task.isCancelled {
                guard let packet = try await demuxer.nextPacket() else {
                    reachedEOF = true
                    break
                }
                let pcm = try decoder.decode(packet)
                guard pcm.frameLength > 0 else { continue }
                let rate = pcm.format.sampleRate / 2.0
                if rate > 0 {
                    analysisRate = rate
                }
                samples.append(contentsOf: AudioTrackAnalyzer.extractMonoSamples(from: pcm, decimationFactor: 2))
                if Double(samples.count) >= targetDuration * analysisRate {
                    break
                }
            }

            guard !Task.isCancelled, Double(samples.count) >= 4.0 * analysisRate else { return nil }
            var features: TrackAudioFeatures
            let gridLabel: String
            if useNeuralGrid {
                let neural = await AudioTrackAnalyzer.analyzeWithNeuralGrid(
                    monoSamples: samples,
                    sampleRate: analysisRate,
                    trackID: stream.trackID
                )
                features = neural.features
                gridLabel = neural.usedNeuralGrid ? "BeatThis" : "vDSP"
            } else {
                features = AudioTrackAnalyzer.analyze(
                    monoSamples: samples,
                    sampleRate: analysisRate,
                    trackID: stream.trackID
                )
                gridLabel = "vDSP"
            }

            // Only seek to the tail on local Offline files (ProgressiveRangeCache stays untouched).
            let totalDuration = (header.durationSeconds ?? 0) > 0
                ? (header.durationSeconds ?? 0)
                : (stream.duration ?? 0)
            if analyzeTail, stream.clientName == "Offline", !reachedEOF, totalDuration >= 75.0 {
                do {
                    let tailStartTarget = max(60.0, totalDuration - 64.0)
                    try await demuxer.seek(toTime: tailStartTarget)
                    var tailSamples = [Float]()
                    var tailRate = analysisRate
                    var actualTailStartPTS: Double?
                    let maxTailSamples = Int(80.0 * tailRate)

                    while !Task.isCancelled, tailSamples.count < maxTailSamples {
                        guard let packet = try await demuxer.nextPacket() else { break }
                        let pcm = try decoder.decode(packet)
                        guard pcm.frameLength > 0 else { continue }
                        if actualTailStartPTS == nil {
                            actualTailStartPTS = packet.ptsSeconds
                        }
                        let rate = pcm.format.sampleRate / 2.0
                        if rate > 0 {
                            tailRate = rate
                        }
                        tailSamples.append(contentsOf: AudioTrackAnalyzer.extractMonoSamples(from: pcm, decimationFactor: 2))
                    }

                    if !Task.isCancelled, let tailStartPTS = actualTailStartPTS {
                        let tailFeatures = AudioTrackAnalyzer.analyzeTail(
                            tailMonoSamples: tailSamples,
                            sampleRate: tailRate,
                            tailStartTimeSeconds: tailStartPTS,
                            totalTrackDurationSeconds: totalDuration,
                            headFeatures: features
                        )
                        let neuralTail = gridLabel == "BeatThis"
                            ? await CoreMLBeatTracker.shared.analyzeHead(
                                monoSamples: tailSamples,
                                sampleRate: tailRate,
                                mixInSeconds: 0
                            )
                            : nil
                        let mergedTail = TrackTailFeatures(
                            mixOutSeconds: tailFeatures.mixOutSeconds,
                            naturalFadeOutSeconds: tailFeatures.naturalFadeOutSeconds,
                            outroKind: tailFeatures.outroKind,
                            tailBPM: (neuralTail?.bpm ?? 0) > 0 ? (neuralTail?.bpm ?? 0) : tailFeatures.tailBPM
                        )
                        features = features.withTail(mergedTail)
                    }
                } catch {
                    // Keep head features if seeking/decoding the tail fails.
                }
            }

            guard !Task.isCancelled else { return nil }
            await featuresCache.store(features)
            AppLogStore.shared.log(
                "Analyzed \(features.trackID): \(Self.describeFeatures(features)) (grid=\(gridLabel), window=\(String(format: "%.0f", features.analyzedDurationSeconds))s)",
                level: .info,
                category: "Mix"
            )
            return features
        } catch {
            // Best-effort background pre-analysis; live playback still succeeds without it.
            return nil
        }
    }

    private func easeDeckRateAndPitchToUnity(
        deck: DeckID,
        fromRate startRate: Float,
        fromPitchCents startPitchCents: Float,
        generation: UUID
    ) {
        rateEaseTask?.cancel()
        rateEaseTask = Task { [weak self] in
            await self?.runRateEaseLoop(
                deck: deck,
                fromRate: startRate,
                fromPitchCents: startPitchCents,
                generation: generation
            )
        }
    }

    private func runRateEaseLoop(
        deck: DeckID,
        fromRate startRate: Float,
        fromPitchCents startPitchCents: Float,
        generation: UUID
    ) async {
        // Glide rate (~0.4%/s) and key-bend pitch (~14 cents/s) back to neutral over 3s...14s.
        let rateSeconds = Double(abs(startRate - 1.0)) / 0.004
        let pitchSeconds = Double(abs(startPitchCents)) / 14.0
        let glideSeconds = min(max(max(rateSeconds, pitchSeconds), 3.0), 14.0)
        let steps = max(20, Int((glideSeconds / 0.05).rounded()))
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, playbackGeneration == generation else { return }
            let t = Float(step) / Float(steps)
            let rate = startRate + (1.0 - startRate) * t
            let pitch = startPitchCents + (0.0 - startPitchCents) * t
            engineController.setDeckPlaybackRate(rate, on: deck)
            engineController.setDeckPitchCents(pitch, on: deck)
        }
        engineController.setDeckPlaybackRate(1.0, on: deck)
        engineController.setDeckPitchCents(0.0, on: deck)
    }

    private func runProgressLoop(trackID: String, generation: UUID) async {
        while !Task.isCancelled && playbackGeneration == generation {
            if !isPaused && hasStartedPlayback {
                updateMeasuredPosition()
                eventContinuation.yield(.progress(trackID: trackID, position: currentPosition, duration: currentDuration))

                if crossfadeDuration > 0,
                   !isCrossfading,
                   crossfadeTask == nil,
                   fadeOutTask == nil,
                   let nextStream = queuedNextStream,
                   nextStream.trackID != trackID,
                   currentDuration >= max(20.0, crossfadeDuration * 2.5) {
                    let outFeatures = await featuresCache.features(for: trackID)
                    let inFeatures = await featuresCache.features(for: nextStream.trackID)
                    let effectiveOutroKind: DetectedOutroKind = activeOutroDetector.detectedOutroKind != .none
                        ? activeOutroDetector.detectedOutroKind
                        : (outFeatures?.outroKind ?? .none)
                    let hasNaturalFadeOut = effectiveOutroKind == .naturalFadeOut
                    let liveBeatOffset = activeBeatPhaseTracker.estimatedBeatOffsetSeconds(bpm: outFeatures?.bpm ?? 0)
                    let previewPlan = DJTransitionPlanner.plan(
                        outgoing: outFeatures,
                        incoming: inFeatures,
                        outgoingPosition: currentPosition,
                        baseCrossfadeDuration: crossfadeDuration,
                        allowIntroSkip: allowIntroSkip,
                        allowCreativeEffects: allowIntroSkip,
                        crossfadeMode: crossfadeMode,
                        outgoingVocalPresence: outgoingTailVocalPresence,
                        outgoingHasNaturalFadeOut: hasNaturalFadeOut,
                        outgoingOutroKind: effectiveOutroKind,
                        liveOutgoingBeatOffsetSeconds: liveBeatOffset,
                        aggression: mixAggression
                    )
                    let defaultFadeStart = currentDuration - previewPlan.durationSeconds
                    let targetFadeStart: TimeInterval
                    let outroTriggerLabel: String?
                    if crossfadeMode == .auto,
                       let outMix = outFeatures?.mixOutSeconds,
                       outMix > 0 {
                        let maxEarly = outFeatures?.outroKind == .boring ? 40.0 : 32.0
                        targetFadeStart = min(defaultFadeStart, max(currentDuration - maxEarly, outMix))
                        outroTriggerLabel = outFeatures?.outroKind.rawValue
                    } else if crossfadeMode == .auto,
                              let outroStart = activeOutroDetector.detectedOutroStart {
                        let maxEarly = activeOutroDetector.detectedOutroKind == .boring ? 38.0 : 24.0
                        targetFadeStart = min(defaultFadeStart, max(currentDuration - maxEarly, outroStart))
                        outroTriggerLabel = activeOutroDetector.detectedOutroKind.rawValue
                    } else {
                        targetFadeStart = defaultFadeStart
                        outroTriggerLabel = nil
                    }
                    let remaining = currentDuration - currentPosition
                    let preloadLead = max(1.5, previewPlan.beatAlignmentDelaySeconds + 0.5)
                    if previewPlan.durationSeconds > 0,
                       currentPosition >= targetFadeStart - preloadLead && remaining > 0.6 {
                        if targetFadeStart < defaultFadeStart - 0.5, let triggerKind = outroTriggerLabel {
                            AppLogStore.shared.log(
                                "Outro trigger (\(triggerKind)) \(trackID): fadeAt=\(String(format: "%.1f", targetFadeStart))s (default=\(String(format: "%.1f", defaultFadeStart))s, dur=\(String(format: "%.1f", currentDuration))s)",
                                level: .info,
                                category: "Mix"
                            )
                        }
                        crossfadeTask = Task { [weak self] in
                            await self?.performCrossfade(
                                fromTrackID: trackID,
                                to: nextStream,
                                generation: generation,
                                targetFadeStart: targetFadeStart
                            )
                        }
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func performCrossfade(
        fromTrackID: String,
        to nextStream: ResolvedStream,
        generation: UUID,
        targetFadeStart: TimeInterval? = nil
    ) async {
        guard !Task.isCancelled, playbackGeneration == generation, !isCrossfading else { return }
        isCrossfading = true

        let standbyGen = UUID()
        standbyGeneration = standbyGen
        standbyStreamTrackID = nextStream.trackID
        standbyInFlightDuration = 0
        standbyFirstScheduledPTS = 0
        standbyFirstBufferReady = false
        standbyFailedOrEnded = false

        let outgoingDeck = engineController.activeDeck
        let incomingDeck = engineController.standbyDeck

        do {
            let reader: any ByteRangeReader = if nextStream.clientName == "Offline" {
                LocalFileByteRangeReader(fileURL: nextStream.url)
            } else {
                await cache.reader(for: nextStream)
            }
            guard !Task.isCancelled, playbackGeneration == generation, standbyGeneration == standbyGen else {
                cancelCrossfade()
                return
            }

            let nextDemuxer = Self.makeDemuxer(for: nextStream.container, reader: reader)
            let header = try await nextDemuxer.parseHeader()
            guard !Task.isCancelled, playbackGeneration == generation, standbyGeneration == standbyGen else {
                cancelCrossfade()
                return
            }

            let incomingDuration: TimeInterval = if let hdrDur = header.durationSeconds, hdrDur > 0 {
                hdrDur
            } else {
                nextStream.duration ?? 0
            }
            let nextDecoder = try Self.makeDecoder(for: header)
            standbyDemuxer = nextDemuxer
            standbyDecoder = nextDecoder

            let outgoingFeatures = await featuresCache.features(for: fromTrackID)
            let incomingFeatures = await featuresCache.features(for: nextStream.trackID)
            standbyAnalysis = incomingFeatures == nil
                ? PCMAnalysisAccumulator(trackID: nextStream.trackID, sampleRate: 24_000)
                : nil

            updateMeasuredPosition()
            let effectiveOutroKind: DetectedOutroKind = activeOutroDetector.detectedOutroKind != .none
                ? activeOutroDetector.detectedOutroKind
                : (outgoingFeatures?.outroKind ?? .none)
            let hasNaturalFadeOut = effectiveOutroKind == .naturalFadeOut
            let liveBeatLock = activeBeatPhaseTracker.estimatedBeatLock(bpm: outgoingFeatures?.bpm ?? 0)
            let liveBeatOffset = liveBeatLock?.offset
            let plan = DJTransitionPlanner.plan(
                outgoing: outgoingFeatures,
                incoming: incomingFeatures,
                outgoingPosition: currentPosition,
                baseCrossfadeDuration: crossfadeDuration,
                allowIntroSkip: allowIntroSkip,
                allowCreativeEffects: allowIntroSkip,
                crossfadeMode: crossfadeMode,
                outgoingVocalPresence: outgoingTailVocalPresence,
                outgoingHasNaturalFadeOut: hasNaturalFadeOut,
                outgoingOutroKind: effectiveOutroKind,
                liveOutgoingBeatOffsetSeconds: liveBeatOffset,
                aggression: mixAggression
            )

            let standbyTargetStart: TimeInterval = (
                plan.incomingStartSeconds > 0.20
                    && (incomingDuration <= 0 || plan.incomingStartSeconds < incomingDuration - 20.0)
            ) ? plan.incomingStartSeconds : 0
            if standbyTargetStart > 0 {
                try await nextDemuxer.seek(toTime: standbyTargetStart)
                guard !Task.isCancelled, playbackGeneration == generation, standbyGeneration == standbyGen else {
                    cancelCrossfade()
                    return
                }
            }

            engineController.stop(deck: incomingDeck)
            engineController.applyLoudnessNormalization(
                loudnessDb: nextStream.loudnessDb,
                enabled: loudnessNormalizationEnabled,
                on: incomingDeck
            )
            engineController.setDeckFadeGain(0.0, on: incomingDeck)
            engineController.setDeckPlaybackRate(plan.incomingInitialRate, on: incomingDeck)
            engineController.setDeckPitchCents(plan.incomingInitialPitchCents, on: incomingDeck)
            engineController.setDeckFadeGain(1.0, on: outgoingDeck)
            applyMixFrame(
                DJTransitionPlanner.mixFrame(progress: 0, plan: plan),
                outgoingDeck: outgoingDeck,
                incomingDeck: incomingDeck,
                echoDelayTime: plan.echoDelayTimeSeconds
            )

            standbyFeederTask = Task { [weak self] in
                await self?.runFeederLoop(
                    trackID: nextStream.trackID,
                    generation: standbyGen,
                    deck: incomingDeck,
                    startsAsStandby: true,
                    standbySeekTarget: standbyTargetStart
                )
            }

            // Wait up to 3s for first non-silent buffer to be scheduled on incoming deck.
            let deadline = ContinuousClock.now + .seconds(3)
            while !standbyFirstBufferReady && !standbyFailedOrEnded && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(25))
                if Task.isCancelled || playbackGeneration != generation || standbyGeneration != standbyGen {
                    cancelCrossfade()
                    return
                }
            }

            guard standbyFirstBufferReady, !standbyFailedOrEnded else {
                queuedNextStream = nil
                cancelCrossfade()
                return
            }

            eventContinuation.yield(
                .crossfadeStarting(
                    fromTrackID: fromTrackID,
                    toTrackID: nextStream.trackID,
                    fadeDuration: plan.durationSeconds
                )
            )

            updateMeasuredPosition()
            let effectiveTargetStart = targetFadeStart ?? (currentDuration - plan.durationSeconds)
            let waitLead = min(1.5, effectiveTargetStart - currentPosition)
            if waitLead > 0.05 {
                try? await Task.sleep(for: .milliseconds(Int((waitLead * 1000).rounded())))
                guard !Task.isCancelled, playbackGeneration == generation, standbyGeneration == standbyGen else {
                    cancelCrossfade()
                    return
                }
            }

            updateMeasuredPosition()
            let remainingForBeat = max(0, currentDuration - currentPosition)
            if plan.beatAlignmentDelaySeconds > 0.015 && remainingForBeat > 1.5 + plan.beatAlignmentDelaySeconds {
                try? await Task.sleep(for: .milliseconds(Int((plan.beatAlignmentDelaySeconds * 1000).rounded())))
                guard !Task.isCancelled, playbackGeneration == generation, standbyGeneration == standbyGen else {
                    cancelCrossfade()
                    return
                }
            }

            updateMeasuredPosition()
            let remainingBeforeStart = max(0, currentDuration - currentPosition)
            let loopAnchorOffset = liveBeatOffset ?? outgoingFeatures?.beatOffsetSeconds ?? 0
            let stableLoopTempo = (outgoingFeatures?.tempoDriftBPM ?? 0) <= 1.0 && (liveBeatLock?.sharpness ?? 2.0) >= 1.55
            let armedLoopBuffer: AVAudioPCMBuffer? = if remainingBeforeStart < plan.durationSeconds - 0.35,
                                                         allowIntroSkip,
                                                         stableLoopTempo,
                                                         plan.mode != .vinylBrakeCut,
                                                         !plan.preserveOutgoingFadeOut,
                                                         let outBPM = outgoingFeatures?.bpm,
                                                         outBPM > 0,
                                                         (outgoingFeatures?.beatConfidence ?? 0) >= 0.35 {
                activeLoopRecorder.buildLoopBuffer(bpm: outBPM, beatOffsetSeconds: loopAnchorOffset)
            } else {
                nil
            }
            let rampDuration: TimeInterval = if armedLoopBuffer != nil {
                max(1.0, plan.durationSeconds)
            } else {
                max(1.0, min(plan.durationSeconds, max(1.0, remainingBeforeStart - 0.25)))
            }

            try engineController.startDeckIfNeeded(incomingDeck)

            // Promote the incoming deck right as the crossfade starts so the UI, lyrics, and scrubber
            // switch immediately while the outgoing deck fades out cleanly in the background.
            cancelFadeOut()
            let outgoingFeeder = feederTask
            let outgoingDemuxer = currentDemuxer
            let outgoingDecoder = currentDecoder
            let outgoingInFlight = inFlightDuration
            flushPendingAnalysis(isActiveGen: true, minDurationSeconds: 6.0)

            let promotedFeeder = standbyFeederTask
            let promotedDemuxer = standbyDemuxer
            let promotedDecoder = standbyDecoder
            let promotedInFlight = standbyInFlightDuration
            let promotedStartPTS = standbyFirstScheduledPTS
            let promotedAnalysis = standbyAnalysis

            progressTask?.cancel()
            progressTask = nil

            fadeOutGeneration = generation
            fadeOutFeederTask = outgoingFeeder
            fadeOutDemuxer = outgoingDemuxer
            fadeOutDecoder = outgoingDecoder
            fadeOutInFlightDuration = outgoingInFlight
            fadeOutLoopBuffer = armedLoopBuffer

            engineController.setActiveDeck(incomingDeck)
            playbackGeneration = standbyGen
            standbyGeneration = UUID()

            currentStream = nextStream
            currentDemuxer = promotedDemuxer
            currentDecoder = promotedDecoder
            feederTask = promotedFeeder
            inFlightDuration = promotedInFlight
            currentDuration = incomingDuration
            seekAnchorSeconds = promotedStartPTS
            currentPosition = promotedStartPTS
            hasStartedPlayback = true
            pendingSeekTarget = 0
            remainingCodecDelaySamples = 0
            activeOutroDetector = OutroSilenceDetector()
            activeBeatPhaseTracker.reset()
            activeLoopRecorder.reset()
            outgoingTailVocalPresence = 0
            activeAnalysis = promotedAnalysis

            standbyFeederTask = nil
            standbyDemuxer = nil
            standbyDecoder = nil
            standbyStreamTrackID = nil
            standbyInFlightDuration = 0
            standbyFirstScheduledPTS = 0
            standbyFirstBufferReady = false
            standbyFailedOrEnded = false
            standbyAnalysis = nil
            queuedNextStream = nil
            crossfadeTask = nil
            isCrossfading = false

            let loopTag = armedLoopBuffer != nil ? " loopExtender=1bar" : ""
            let pitchTag = abs(plan.incomingInitialPitchCents) >= 1.0 ? " inPitch=\(Int(plan.incomingInitialPitchCents.rounded()))c" : ""
            AppLogStore.shared.log(
                "Transition \(plan.mode.rawValue) [\(fromTrackID) -> \(nextStream.trackID)] dur=\(String(format: "%.1f", rampDuration))s outRate=\(String(format: "%.3f", plan.outgoingTargetRate)) inRate=\(String(format: "%.3f", plan.incomingInitialRate))\(pitchTag) align=\(String(format: "%.2f", plan.beatAlignmentDelaySeconds))s mixIn=\(String(format: "%.1f", promotedStartPTS))s clash=\(plan.vocalClashDetected) (outVoc=\(String(format: "%.2f", outgoingTailVocalPresence))) echo=\(String(format: "%.2f", plan.echoDelayTimeSeconds))s\(loopTag) | \(plan.reason) | out=(\(Self.describeFeatures(outgoingFeatures))) -> in=(\(Self.describeFeatures(incomingFeatures)))",
                level: .info,
                category: "Mix"
            )

            fadeOutTask = Task { [weak self] in
                await self?.runCrossfadeRampLoop(
                    outgoingDeck: outgoingDeck,
                    incomingDeck: incomingDeck,
                    fadeOutGeneration: generation,
                    activeGeneration: standbyGen,
                    duration: rampDuration,
                    plan: plan
                )
            }

            progressTask = Task { [weak self] in
                await self?.runProgressLoop(trackID: nextStream.trackID, generation: standbyGen)
            }

            eventContinuation.yield(
                .crossfadeTransitioned(
                    fromTrackID: fromTrackID,
                    toTrackID: nextStream.trackID,
                    startPosition: currentPosition,
                    duration: incomingDuration
                )
            )
            eventContinuation.yield(
                .progress(
                    trackID: nextStream.trackID,
                    position: currentPosition,
                    duration: incomingDuration
                )
            )
        } catch {
            AppLogStore.shared.log(
                "Crossfade setup failed next=\(nextStream.trackID) err=\(error.localizedDescription)",
                level: .warning,
                category: "AudioPipeline"
            )
            queuedNextStream = nil
            cancelCrossfade()
        }
    }

    private func runCrossfadeRampLoop(
        outgoingDeck: DeckID,
        incomingDeck: DeckID,
        fadeOutGeneration targetFadeOutGen: UUID,
        activeGeneration: UUID,
        duration rampDuration: TimeInterval,
        plan: DJTransitionPlan
    ) async {
        let clock = ContinuousClock()
        var elapsedDuration: Duration = .zero
        var lastTick = clock.now
        let targetDuration = Duration.seconds(rampDuration)

        while elapsedDuration < targetDuration {
            try? await Task.sleep(for: .milliseconds(25))
            guard !Task.isCancelled,
                  fadeOutGeneration == targetFadeOutGen,
                  playbackGeneration == activeGeneration else {
                return
            }
            let now = clock.now
            if !isPaused {
                elapsedDuration += (now - lastTick)
            }
            lastTick = now
            let elapsedSeconds = Double(elapsedDuration.components.seconds)
                + Double(elapsedDuration.components.attoseconds) / 1e18
            let progress = Float(min(max(elapsedSeconds / rampDuration, 0), 1))
            let frame = DJTransitionPlanner.mixFrame(progress: progress, plan: plan)
            engineController.setDeckFadeGain(frame.outgoingGain, on: outgoingDeck)
            engineController.setDeckFadeGain(frame.incomingGain, on: incomingDeck)
            applyMixFrame(
                frame,
                outgoingDeck: outgoingDeck,
                incomingDeck: incomingDeck,
                echoDelayTime: plan.echoDelayTimeSeconds
            )
            if plan.mode == .vinylBrakeCut || abs(plan.outgoingTargetRate - 1.0) > 0.001 || abs(plan.outgoingTargetPitchCents) > 0.5 {
                engineController.setDeckPlaybackRate(frame.outgoingRate, on: outgoingDeck)
                engineController.setDeckPitchCents(frame.outgoingPitchCents, on: outgoingDeck)
            }
        }

        guard !Task.isCancelled,
              fadeOutGeneration == targetFadeOutGen,
              playbackGeneration == activeGeneration else {
            return
        }

        fadeOutFeederTask?.cancel()
        fadeOutFeederTask = nil
        fadeOutGeneration = UUID()
        fadeOutDemuxer = nil
        fadeOutDecoder = nil
        fadeOutInFlightDuration = 0
        fadeOutLoopBuffer = nil
        fadeOutTask = nil

        engineController.stop(deck: outgoingDeck)
        engineController.setDeckFadeGain(1.0, on: incomingDeck)
        engineController.setDeckLowShelfGain(0.0, on: incomingDeck)
        engineController.setDeckMidGain(0.0, on: incomingDeck)
        engineController.setDeckHighPass(frequencyHz: nil, on: incomingDeck)
        engineController.setDeckLowPass(frequencyHz: nil, on: incomingDeck)
        engineController.setDeckEchoDelay(delayTime: 0, wetDryMix: 0, on: incomingDeck)

        if abs(plan.incomingInitialRate - 1.0) > 0.002 || abs(plan.incomingInitialPitchCents) > 0.5 {
            easeDeckRateAndPitchToUnity(
                deck: incomingDeck,
                fromRate: plan.incomingInitialRate,
                fromPitchCents: plan.incomingInitialPitchCents,
                generation: activeGeneration
            )
        } else {
            engineController.setDeckPlaybackRate(1.0, on: incomingDeck)
            engineController.setDeckPitchCents(0.0, on: incomingDeck)
        }
    }

    private func applyMixFrame(
        _ frame: DJTransitionMixFrame,
        outgoingDeck: DeckID,
        incomingDeck: DeckID,
        echoDelayTime: TimeInterval
    ) {
        engineController.setDeckLowShelfGain(frame.outgoingLowDb, on: outgoingDeck)
        engineController.setDeckLowShelfGain(frame.incomingLowDb, on: incomingDeck)
        engineController.setDeckMidGain(frame.outgoingMidDb, on: outgoingDeck)
        engineController.setDeckMidGain(frame.incomingMidDb, on: incomingDeck)
        engineController.setDeckHighPass(frequencyHz: frame.outgoingHighPassHz, on: outgoingDeck)
        engineController.setDeckLowPass(frequencyHz: frame.incomingLowPassHz, on: incomingDeck)
        engineController.setDeckEchoDelay(
            delayTime: echoDelayTime,
            wetDryMix: frame.outgoingDelayWetMix,
            on: outgoingDeck
        )
    }

    private func updateMeasuredPosition() {
        guard hasStartedPlayback,
              let played = engineController.currentDeckPlayedSeconds(on: engineController.activeDeck) else {
            return
        }
        let nextPos = seekAnchorSeconds + played
        currentPosition = currentDuration > 0 ? min(nextPos, currentDuration) : max(0, nextPos)
    }
}
