import AVFAudio
import Foundation
import KanagawaCore

public enum AudioPipelineEvent: Sendable {
    case buffering(trackID: String, position: TimeInterval)
    case started(trackID: String, duration: TimeInterval)
    case progress(trackID: String, position: TimeInterval, duration: TimeInterval)
    case paused(trackID: String, position: TimeInterval)
    case trackFinished(trackID: String)
    case streamInterrupted(trackID: String, position: TimeInterval, httpStatus: Int?, message: String)
    case failed(trackID: String, message: String)
}

public actor AudioPipeline {
    public nonisolated let events: AsyncStream<AudioPipelineEvent>
    private let eventContinuation: AsyncStream<AudioPipelineEvent>.Continuation

    private let cache: ProgressiveRangeCache
    private let engineController = AudioEngineController()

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

    public init(cache: ProgressiveRangeCache = ProgressiveRangeCache()) {
        self.cache = cache
        let (stream, continuation) = AsyncStream.makeStream(of: AudioPipelineEvent.self)
        self.events = stream
        self.eventContinuation = continuation
    }

    deinit {
        feederTask?.cancel()
        progressTask?.cancel()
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

        eventContinuation.yield(.buffering(trackID: trackID, position: seekAnchorSeconds))

        do {
            let demuxer = makeDemuxer(for: container, reader: reader)
            let header = try await demuxer.parseHeader()
            guard playbackGeneration == generation else { return }

            if let headerDuration = header.durationSeconds, headerDuration > 0 {
                currentDuration = headerDuration
            }
            let decoder = try makeDecoder(for: header)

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
            try engineController.resume()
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

    // MARK: - Private Pipeline Mechanics

    private func makeDemuxer(for container: AudioContainer, reader: any ByteRangeReader) -> any AudioPacketDemuxer {
        switch container {
        case .webmOpus:
            WebMOpusDemuxer(reader: reader)
        case .fmp4AAC:
            FMP4AACDemuxer(reader: reader)
        }
    }

    private func makeDecoder(for header: DemuxerHeader) throws -> any AudioPacketDecoder {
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
        feederTask?.cancel()
        feederTask = nil
        progressTask?.cancel()
        progressTask = nil
    }

    private func startLoops(trackID: String, generation: UUID) {
        feederTask = Task { [weak self] in
            await self?.runFeederLoop(trackID: trackID, generation: generation)
        }
        progressTask = Task { [weak self] in
            await self?.runProgressLoop(trackID: trackID, generation: generation)
        }
    }

    private func runFeederLoop(trackID: String, generation: UUID) async {
        let targetLookaheadSeconds: TimeInterval = 7.0
        var reachedEOF = false

        while !Task.isCancelled && playbackGeneration == generation {
            if isPaused || inFlightDuration >= targetLookaheadSeconds {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }

            if reachedEOF {
                if inFlightDuration <= 0.02 {
                    eventContinuation.yield(.trackFinished(trackID: trackID))
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }

            guard let demuxer = currentDemuxer, let decoder = currentDecoder else { return }

            do {
                guard let packet = try await demuxer.nextPacket() else {
                    reachedEOF = true
                    continue
                }
                guard !Task.isCancelled, playbackGeneration == generation else { return }

                let rawPCM = try decoder.decode(packet)

                // Trim keyframes/cue packets that precede the exact seek target while keeping decoder state warm.
                if !hasStartedPlayback, pendingSeekTarget > 0, packet.ptsSeconds + packet.durationSeconds < pendingSeekTarget {
                    continue
                }

                let leadingTrim = min(remainingCodecDelaySamples, Int(rawPCM.frameLength))
                remainingCodecDelaySamples -= leadingTrim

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
                inFlightDuration += bufferDuration

                let isFirstBuffer = !hasStartedPlayback
                if isFirstBuffer {
                    seekAnchorSeconds = packet.ptsSeconds
                    currentPosition = packet.ptsSeconds
                    pendingSeekTarget = 0
                }

                let deck = engineController.activeDeck
                engineController.scheduleBuffer(pcm, on: deck) { [weak self] in
                    Task {
                        await self?.handleBufferCompleted(
                            generation: generation,
                            duration: bufferDuration
                        )
                    }
                }

                if isFirstBuffer {
                    hasStartedPlayback = true
                    if !isPaused {
                        try engineController.startIfNeeded()
                    }
                    eventContinuation.yield(.started(trackID: trackID, duration: currentDuration))
                    eventContinuation.yield(.progress(trackID: trackID, position: currentPosition, duration: currentDuration))
                }
            } catch {
                guard !Task.isCancelled, playbackGeneration == generation else { return }
                updateMeasuredPosition()
                progressTask?.cancel()
                progressTask = nil
                feederTask = nil
                engineController.stop(deck: engineController.activeDeck)
                hasStartedPlayback = false
                inFlightDuration = 0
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
        guard playbackGeneration == generation else { return }
        inFlightDuration = max(0, inFlightDuration - duration)
    }

    private func runProgressLoop(trackID: String, generation: UUID) async {
        while !Task.isCancelled && playbackGeneration == generation {
            if !isPaused && hasStartedPlayback {
                updateMeasuredPosition()
                eventContinuation.yield(.progress(trackID: trackID, position: currentPosition, duration: currentDuration))
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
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
