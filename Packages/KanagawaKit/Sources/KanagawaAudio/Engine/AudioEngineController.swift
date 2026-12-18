import AudioToolbox
@preconcurrency import AVFAudio
import Foundation

public enum DeckID: Hashable, Sendable {
    case a
    case b

    var toggled: DeckID {
        self == .a ? .b : .a
    }
}

final class AudioEngineController: @unchecked Sendable {
    static let minimumMaxFramesPerSlice: AUAudioFrameCount = 4096

    private let audioQueue = DispatchQueue(label: "com.kanagawa.audioEngineQueue", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private let deckA = AVAudioPlayerNode()
    private let deckB = AVAudioPlayerNode()
    private let timePitchA = AVAudioUnitTimePitch()
    private let timePitchB = AVAudioUnitTimePitch()
    private let deckEQA = AVAudioUnitEQ(numberOfBands: 4)
    private let deckEQB = AVAudioUnitEQ(numberOfBands: 4)
    private let deckDelayA = AVAudioUnitDelay()
    private let deckDelayB = AVAudioUnitDelay()
    private let deckReverbA = AVAudioUnitReverb()
    private let deckReverbB = AVAudioUnitReverb()
    private let deckMixer = AVAudioMixerNode()
    private let eqNode = AVAudioUnitEQ(numberOfBands: 10)
    private let voiceNode = AVAudioPlayerNode()
    private let voiceCompressorNode: AVAudioUnitEffect
    private let voiceMixer = AVAudioMixerNode()
    private let limiterNode: AVAudioUnitEffect

    let format: AVAudioFormat
    private(set) var activeDeck: DeckID = .a
    private var shouldBePlaying = false
    private var deckBaseGain: [DeckID: Float] = [.a: 1.0, .b: 1.0]
    private var deckFadeGain: [DeckID: Float] = [.a: 1.0, .b: 1.0]
    private var configChangeObserver: (any NSObjectProtocol)?
    private var voiceContinuation: CheckedContinuation<Void, Never>?
    private var voiceGeneration = UUID()
    private var voiceMeterTimer: DispatchSourceTimer?
    private var voiceLevelHandler: (@Sendable (Double) -> Void)?

    private static let eqFrequencies: [Float] = [
        32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000
    ]

    init() {
        self.format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        )!

        let dynamicsDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        self.voiceCompressorNode = AVAudioUnitEffect(audioComponentDescription: dynamicsDesc)
        self.limiterNode = AVAudioUnitEffect(audioComponentDescription: dynamicsDesc)

        configureNodes()
        connectGraph()
        observeConfigurationChanges()
    }

    deinit {
        if let configChangeObserver {
            NotificationCenter.default.removeObserver(configChangeObserver)
        }
    }

    var standbyDeck: DeckID {
        activeDeck.toggled
    }

    func switchActiveDeck() {
        activeDeck = activeDeck.toggled
    }

    func playerNode(for deck: DeckID) -> AVAudioPlayerNode {
        deck == .a ? deckA : deckB
    }

    private func timePitchNode(for deck: DeckID) -> AVAudioUnitTimePitch {
        deck == .a ? timePitchA : timePitchB
    }

    private func deckEQNode(for deck: DeckID) -> AVAudioUnitEQ {
        deck == .a ? deckEQA : deckEQB
    }

    private func deckDelayNode(for deck: DeckID) -> AVAudioUnitDelay {
        deck == .a ? deckDelayA : deckDelayB
    }

    private func deckReverbNode(for deck: DeckID) -> AVAudioUnitReverb {
        deck == .a ? deckReverbA : deckReverbB
    }

    static func equalPowerGains(progress: Float) -> (outgoing: Float, incoming: Float) {
        let t = min(max(progress, 0), 1)
        let angle = t * (.pi / 2.0)
        return (cos(angle), sin(angle))
    }

    func setActiveDeck(_ deck: DeckID) {
        audioQueue.sync {
            self.activeDeck = deck
        }
    }

    func startDeckIfNeeded(_ deck: DeckID) throws {
        var thrownError: Error?
        audioQueue.sync {
            shouldBePlaying = true
            if !engine.isRunning {
                configureMaximumFramesPerSlice()
                engine.prepare()
                do {
                    try engine.start()
                } catch {
                    thrownError = error
                    return
                }
            }
            let node = playerNode(for: deck)
            if !node.isPlaying {
                node.play()
            }
        }
        if let thrownError { throw thrownError }
    }

    func setDeckFadeGain(_ gain: Float, on deck: DeckID) {
        audioQueue.async {
            self.deckFadeGain[deck] = min(max(gain, 0), 1)
            self.updateDeckVolumeLocked(deck)
        }
    }

    private func updateTimePitchBypassLocked(_ timePitch: AVAudioUnitTimePitch) {
        let atUnity = abs(timePitch.rate - 1.0) < 0.0005 && abs(timePitch.pitch) < 0.5
        timePitch.bypass = atUnity
    }

    func setDeckPlaybackRate(_ rate: Float, on deck: DeckID) {
        audioQueue.async {
            let tp = self.timePitchNode(for: deck)
            tp.rate = min(max(rate, 0.50), 1.18)
            self.updateTimePitchBypassLocked(tp)
        }
    }

    func setDeckPitchCents(_ cents: Float, on deck: DeckID) {
        audioQueue.async {
            let tp = self.timePitchNode(for: deck)
            tp.pitch = min(max(cents, -2400.0), 1200.0)
            self.updateTimePitchBypassLocked(tp)
        }
    }

    func setDeckLowShelfGain(_ gainDb: Float, on deck: DeckID) {
        audioQueue.async {
            self.deckEQNode(for: deck).bands[0].gain = min(max(gainDb, -24.0), 0.0)
        }
    }

    func setDeckMidGain(_ gainDb: Float, on deck: DeckID) {
        audioQueue.async {
            self.deckEQNode(for: deck).bands[1].gain = min(max(gainDb, -12.0), 0.0)
        }
    }

    func setDeckHighPass(frequencyHz: Float?, on deck: DeckID) {
        audioQueue.async {
            let band = self.deckEQNode(for: deck).bands[2]
            if let frequencyHz {
                band.frequency = min(max(frequencyHz, 20.0), 4_000.0)
                band.bypass = false
            } else {
                band.bypass = true
            }
        }
    }

    func setDeckLowPass(frequencyHz: Float?, on deck: DeckID) {
        audioQueue.async {
            let band = self.deckEQNode(for: deck).bands[3]
            if let frequencyHz {
                band.frequency = min(max(frequencyHz, 260.0), 20_000.0)
                band.bypass = false
            } else {
                band.bypass = true
            }
        }
    }

    func setDeckEchoDelay(delayTime: TimeInterval, wetDryMix: Float, on deck: DeckID) {
        audioQueue.async {
            let delay = self.deckDelayNode(for: deck)
            if wetDryMix <= 0.1 {
                delay.wetDryMix = 0
                delay.bypass = true
            } else {
                let clampedWet = min(max(wetDryMix, 0.0), 60.0)
                let intensity = min(max((clampedWet - 10.0) / 45.0, 0.0), 1.0)
                delay.delayTime = min(max(delayTime, 0.1), 1.0)
                delay.feedback = 38.0 + 14.0 * intensity
                delay.lowPassCutoff = 3_000.0 + 1_200.0 * intensity
                delay.wetDryMix = clampedWet
                delay.bypass = false
            }
        }
    }

    func setDeckReverb(wetDryMix: Float, on deck: DeckID) {
        audioQueue.async {
            let reverb = self.deckReverbNode(for: deck)
            if wetDryMix <= 0.1 {
                reverb.wetDryMix = 0
                reverb.bypass = true
            } else {
                reverb.wetDryMix = min(max(wetDryMix, 0.0), 45.0)
                reverb.bypass = false
            }
        }
    }

    func resetDeckMixControls(on deck: DeckID) {
        audioQueue.async {
            self.resetDeckMixControlsLocked(deck)
        }
    }

    private func resetDeckMixControlsLocked(_ deck: DeckID) {
        let timePitch = timePitchNode(for: deck)
        timePitch.rate = 1.0
        timePitch.pitch = 0.0
        timePitch.bypass = true
        timePitch.reset()
        let eq = deckEQNode(for: deck)
        eq.bands[0].gain = 0.0
        eq.bands[1].gain = 0.0
        eq.bands[2].frequency = 25.0
        eq.bands[2].bypass = true
        eq.bands[3].frequency = 18_000.0
        eq.bands[3].bypass = true
        eq.reset()
        let delay = deckDelayNode(for: deck)
        delay.wetDryMix = 0
        delay.bypass = true
        delay.reset()
        let reverb = deckReverbNode(for: deck)
        reverb.wetDryMix = 0
        reverb.bypass = true
        reverb.reset()
        deckFadeGain[deck] = 1.0
        updateDeckVolumeLocked(deck)
    }

    func startIfNeeded() throws {
        try startDeckIfNeeded(activeDeck)
    }

    func pause() {
        audioQueue.async {
            self.shouldBePlaying = false
            self.deckA.pause()
            self.deckB.pause()
            if self.engine.isRunning {
                self.engine.pause()
            }
        }
    }

    func resume(includeStandby: Bool = false) throws {
        try startIfNeeded()
        if includeStandby {
            try startDeckIfNeeded(standbyDeck)
        }
    }

    func stop(deck: DeckID? = nil) {
        audioQueue.async {
            if let deck {
                self.playerNode(for: deck).stop()
                self.resetDeckMixControlsLocked(deck)
            } else {
                self.shouldBePlaying = false
                self.deckA.stop()
                self.deckB.stop()
                self.resetDeckMixControlsLocked(.a)
                self.resetDeckMixControlsLocked(.b)
                self.finishVoicePlaybackLocked()
                self.engine.stop()
            }
        }
    }

    func playVoiceAudio(
        data: Data,
        duckMusic: Bool,
        onLevel: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let pcmBuffer = try decodeVoiceDataToEngineFormat(data)
        try Task.checkCancellation()
        let hopSeconds = 1.0 / 30.0
        let envelope = onLevel != nil ? Self.voiceLevelEnvelope(from: pcmBuffer, hopSeconds: hopSeconds) : []

        final class ErrorBox: @unchecked Sendable {
            var error: Error?
        }
        let errorBox = ErrorBox()

        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                audioQueue.async {
                    do {
                        if !self.engine.isRunning {
                            self.configureMaximumFramesPerSlice()
                            self.engine.prepare()
                            try self.engine.start()
                        }
                    } catch {
                        errorBox.error = error
                        continuation.resume()
                        return
                    }

                    self.finishVoicePlaybackLocked()
                    let generation = UUID()
                    self.voiceGeneration = generation
                    self.voiceContinuation = continuation
                    self.voiceLevelHandler = onLevel
                    self.deckMixer.outputVolume = duckMusic ? 0.18 : 1.0

                    self.voiceNode.scheduleBuffer(
                        pcmBuffer,
                        at: nil,
                        options: [],
                        completionCallbackType: .dataPlayedBack
                    ) { [weak self] _ in
                        guard let strongSelf = self else { return }
                        strongSelf.audioQueue.async {
                            guard strongSelf.voiceGeneration == generation else { return }
                            strongSelf.finishVoicePlaybackLocked()
                        }
                    }
                    self.voiceNode.play()

                    if let onLevel, !envelope.isEmpty {
                        let sampleRate = max(pcmBuffer.format.sampleRate, 1)
                        var smoothed: Float = 0
                        let timer = DispatchSource.makeTimerSource(queue: self.audioQueue)
                        timer.schedule(deadline: .now(), repeating: .milliseconds(33))
                        timer.setEventHandler { [weak self] in
                            guard let self, self.voiceGeneration == generation else { return }
                            let sampleTime: Double = if let nodeTime = self.voiceNode.lastRenderTime,
                                                        let playerTime = self.voiceNode.playerTime(forNodeTime: nodeTime) {
                                max(0, Double(playerTime.sampleTime))
                            } else {
                                0
                            }
                            let idx = min(envelope.count - 1, max(0, Int((sampleTime / sampleRate) / hopSeconds)))
                            let target = envelope[idx]
                            let coeff: Float = target > smoothed ? 0.58 : 0.22
                            smoothed += (target - smoothed) * coeff
                            onLevel(Double(smoothed))
                        }
                        self.voiceMeterTimer = timer
                        timer.resume()
                    }
                }
            }
        } onCancel: {
            self.stopVoiceAudio()
        }

        if let error = errorBox.error {
            throw error
        }
    }

    func stopVoiceAudio() {
        audioQueue.async {
            self.finishVoicePlaybackLocked()
        }
    }

    func setVoiceDucking(_ ducked: Bool) {
        audioQueue.async {
            self.deckMixer.outputVolume = ducked ? 0.25 : 1.0
        }
    }

    private func finishVoicePlaybackLocked() {
        voiceGeneration = UUID()
        voiceMeterTimer?.cancel()
        voiceMeterTimer = nil
        let levelHandler = voiceLevelHandler
        voiceLevelHandler = nil
        levelHandler?(0)
        voiceNode.stop()
        deckMixer.outputVolume = 1.0
        let pending = voiceContinuation
        voiceContinuation = nil
        pending?.resume()
    }

    private func decodeVoiceDataToEngineFormat(_ data: Data) throws -> AVAudioPCMBuffer {
        let isWave = data.count >= 12
            && data[0] == 0x52 && data[1] == 0x49 && data[2] == 0x46 && data[3] == 0x46 // RIFF
            && data[8] == 0x57 && data[9] == 0x41 && data[10] == 0x56 && data[11] == 0x45 // WAVE
        let fileExtension = isWave ? "wav" : "mp3"

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kanagawa-dj-voice-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
        try data.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let audioFile = try AVAudioFile(forReading: tempURL)
        let sourceFormat = audioFile.processingFormat
        let sourceFrameCount = AVAudioFrameCount(audioFile.length)
        guard sourceFrameCount > 0 else {
            throw NSError(
                domain: "KanagawaAudio.Voice",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Voice clip contains no audio frames."]
            )
        }

        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceFrameCount) else {
            throw NSError(
                domain: "KanagawaAudio.Voice",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate voice decode buffer."]
            )
        }
        try audioFile.read(into: sourceBuffer)

        if sourceFormat == format {
            Self.normalizeVoicePCMBuffer(sourceBuffer)
            return sourceBuffer
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: format) else {
            throw NSError(
                domain: "KanagawaAudio.Voice",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Unsupported voice audio format."]
            )
        }

        let ratio = format.sampleRate / sourceFormat.sampleRate
        let outputCapacity = max(AVAudioFrameCount(ceil(Double(sourceBuffer.frameLength) * ratio)) + 1024, 1024)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outputCapacity) else {
            throw NSError(
                domain: "KanagawaAudio.Voice",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate converted voice buffer."]
            )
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
        Self.normalizeVoicePCMBuffer(outputBuffer)
        return outputBuffer
    }

    static func voiceLevelEnvelope(
        from buffer: AVAudioPCMBuffer,
        hopSeconds: Double = 1.0 / 30.0
    ) -> [Float] {
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        let sampleRate = buffer.format.sampleRate
        guard frameCount > 0, channelCount > 0, sampleRate > 0, let channelData = buffer.floatChannelData else {
            return []
        }

        let framesPerBucket = max(128, Int((sampleRate * hopSeconds).rounded()))
        let bucketCount = max(1, (frameCount + framesPerBucket - 1) / framesPerBucket)
        var result = [Float]()
        result.reserveCapacity(bucketCount)

        let samples = channelData[0]
        var start = 0
        while start < frameCount {
            let end = min(frameCount, start + framesPerBucket)
            let count = end - start
            var sumSq: Double = 0
            for i in start..<end {
                let s = samples[i]
                sumSq += Double(s * s)
            }
            let rms = Float(sqrt(sumSq / Double(max(count, 1))))
            let db = rms > 1e-6 ? 20.0 * log10(rms) : -80.0
            let normalized = min(max((db + 36.0) / 28.0, 0.0), 1.0)
            result.append(pow(normalized, 0.85))
            start = end
        }
        return result
    }

    static func normalizeVoicePCMBuffer(
        _ buffer: AVAudioPCMBuffer,
        targetRMSDb: Float = -12.5,
        maxBoostDb: Float = 22.0
    ) {
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frameCount > 0, channelCount > 0, let channelData = buffer.floatChannelData else {
            return
        }

        var voicedSumSquares: Double = 0
        var voicedCount = 0
        var activeSumSquares: Double = 0
        var activeCount = 0
        var totalSumSquares: Double = 0
        let totalCount = frameCount * channelCount

        for ch in 0..<channelCount {
            let samples = channelData[ch]
            for i in 0..<frameCount {
                let s = samples[i]
                let sq = Double(s * s)
                totalSumSquares += sq
                let mag = abs(s)
                if mag > 0.012 {
                    voicedSumSquares += sq
                    voicedCount += 1
                }
                if mag > 0.003 {
                    activeSumSquares += sq
                    activeCount += 1
                }
            }
        }

        let rms: Double = if voicedCount > max(totalCount / 20, 1) {
            sqrt(voicedSumSquares / Double(voicedCount))
        } else if activeCount > 0 {
            sqrt(activeSumSquares / Double(activeCount))
        } else {
            sqrt(totalSumSquares / Double(max(totalCount, 1)))
        }
        guard rms > 1e-6 else { return }

        let currentDb = 20.0 * Float(log10(rms))
        let gainDb = min(max(targetRMSDb - currentDb, -6.0), maxBoostDb)
        let gain = pow(10.0, gainDb / 20.0)

        let knee: Float = 0.85
        let headroom: Float = 0.13

        for ch in 0..<channelCount {
            let samples = channelData[ch]
            for i in 0..<frameCount {
                let scaled = samples[i] * gain
                let mag = abs(scaled)
                if mag > knee {
                    let sign: Float = scaled >= 0 ? 1.0 : -1.0
                    samples[i] = sign * (knee + headroom * tanh((mag - knee) / headroom))
                } else {
                    samples[i] = scaled
                }
            }
        }
    }

    func applyLoudnessNormalization(loudnessDb: Double?, enabled: Bool, on deck: DeckID) {
        audioQueue.async {
            if enabled, let loudnessDb {
                let clampedDb = min(max(-loudnessDb, -12.0), 6.0)
                self.deckBaseGain[deck] = Float(pow(10.0, clampedDb / 20.0))
            } else {
                self.deckBaseGain[deck] = 1.0
            }
            self.updateDeckVolumeLocked(deck)
        }
    }

    private func updateDeckVolumeLocked(_ deck: DeckID) {
        let base = deckBaseGain[deck] ?? 1.0
        let fade = deckFadeGain[deck] ?? 1.0
        playerNode(for: deck).volume = base * fade
    }

    func setOutputVolume(_ volume: Float) {
        audioQueue.async {
            self.engine.mainMixerNode.outputVolume = min(max(volume, 0), 1)
        }
    }

    func setEQEnabled(_ enabled: Bool) {
        audioQueue.async {
            self.eqNode.bypass = !enabled
        }
    }

    func setEQBand(index: Int, gainDb: Float) {
        audioQueue.async {
            guard self.eqNode.bands.indices.contains(index) else { return }
            self.eqNode.bands[index].gain = min(max(gainDb, -12.0), 12.0)
        }
    }

    func scheduleBuffer(
        _ buffer: AVAudioPCMBuffer,
        on deck: DeckID,
        at time: AVAudioTime? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        audioQueue.async {
            let node = self.playerNode(for: deck)
            node.scheduleBuffer(
                buffer,
                at: time,
                options: [],
                completionCallbackType: .dataPlayedBack
            ) { _ in
                completion?()
            }
        }
    }

    func currentDeckPlayedSeconds(on deck: DeckID) -> Double? {
        var result: Double?
        audioQueue.sync {
            let node = self.playerNode(for: deck)
            guard let nodeTime = node.lastRenderTime,
                  nodeTime.isSampleTimeValid,
                  let playerTime = node.playerTime(forNodeTime: nodeTime) else {
                result = nil
                return
            }
            result = Double(playerTime.sampleTime) / playerTime.sampleRate
        }
        return result
    }

    private func configureNodes() {
        for tp in [timePitchA, timePitchB] {
            tp.rate = 1.0
            tp.pitch = 0.0
            tp.bypass = true
        }
        for deckEQ in [deckEQA, deckEQB] {
            deckEQ.bypass = false
            let lowBand = deckEQ.bands[0]
            lowBand.filterType = .lowShelf
            lowBand.frequency = 140.0
            lowBand.gain = 0.0
            lowBand.bypass = false

            let midBand = deckEQ.bands[1]
            midBand.filterType = .parametric
            midBand.frequency = 1_200.0
            midBand.bandwidth = 1.0
            midBand.gain = 0.0
            midBand.bypass = false

            let hpfBand = deckEQ.bands[2]
            hpfBand.filterType = .highPass
            hpfBand.frequency = 25.0
            hpfBand.bypass = true

            let lpfBand = deckEQ.bands[3]
            lpfBand.filterType = .lowPass
            lpfBand.frequency = 18_000.0
            lpfBand.bypass = true
        }
        for delay in [deckDelayA, deckDelayB] {
            delay.delayTime = 0.35
            delay.feedback = 34.0
            delay.lowPassCutoff = 2_800.0
            delay.wetDryMix = 0.0
            delay.bypass = true
        }
        for reverb in [deckReverbA, deckReverbB] {
            reverb.loadFactoryPreset(.largeHall)
            reverb.wetDryMix = 0.0
            reverb.bypass = true
        }

        eqNode.bypass = true
        for (index, freq) in Self.eqFrequencies.enumerated() {
            let band = eqNode.bands[index]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0.0
            band.bypass = false
        }

        AudioUnitSetParameter(voiceCompressorNode.audioUnit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -15.0, 0)
        AudioUnitSetParameter(voiceCompressorNode.audioUnit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 8.0, 0)
        AudioUnitSetParameter(voiceCompressorNode.audioUnit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.005, 0)
        AudioUnitSetParameter(voiceCompressorNode.audioUnit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.14, 0)
        AudioUnitSetParameter(voiceCompressorNode.audioUnit, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, 4.5, 0)

        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -1.0, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 0.5, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.001, 0)
        AudioUnitSetParameter(limiterNode.audioUnit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.05, 0)
    }

    func prepareForTesting() {
        audioQueue.sync {
            configureMaximumFramesPerSlice()
            engine.prepare()
        }
    }

    func deckMixStateForTesting(_ deck: DeckID) -> (
        rate: Float,
        pitch: Float,
        timePitchBypass: Bool,
        highPassHz: Float,
        highPassBypass: Bool,
        lowPassHz: Float,
        lowPassBypass: Bool,
        delayBypass: Bool,
        reverbBypass: Bool
    ) {
        audioQueue.sync {
            let tp = timePitchNode(for: deck)
            let eq = deckEQNode(for: deck)
            let delay = deckDelayNode(for: deck)
            let reverb = deckReverbNode(for: deck)
            return (
                tp.rate,
                tp.pitch,
                tp.bypass,
                eq.bands[2].frequency,
                eq.bands[2].bypass,
                eq.bands[3].frequency,
                eq.bands[3].bypass,
                delay.bypass,
                reverb.bypass
            )
        }
    }

    var graphMaximumFramesPerSlice: [AUAudioFrameCount] {
        audioQueue.sync {
            [
                engine.mainMixerNode.auAudioUnit.maximumFramesToRender,
                limiterNode.auAudioUnit.maximumFramesToRender,
                voiceMixer.auAudioUnit.maximumFramesToRender,
                voiceCompressorNode.auAudioUnit.maximumFramesToRender,
                voiceNode.auAudioUnit.maximumFramesToRender,
                eqNode.auAudioUnit.maximumFramesToRender,
                deckMixer.auAudioUnit.maximumFramesToRender,
                deckEQA.auAudioUnit.maximumFramesToRender,
                deckEQB.auAudioUnit.maximumFramesToRender,
                deckDelayA.auAudioUnit.maximumFramesToRender,
                deckDelayB.auAudioUnit.maximumFramesToRender,
                deckReverbA.auAudioUnit.maximumFramesToRender,
                deckReverbB.auAudioUnit.maximumFramesToRender,
                timePitchA.auAudioUnit.maximumFramesToRender,
                timePitchB.auAudioUnit.maximumFramesToRender
            ]
        }
    }

    private func configureMaximumFramesPerSlice() {
        let nodes: [AVAudioNode] = [
            engine.outputNode,
            engine.mainMixerNode,
            limiterNode,
            voiceMixer,
            voiceCompressorNode,
            voiceNode,
            eqNode,
            deckMixer,
            deckEQA,
            deckEQB,
            deckDelayA,
            deckDelayB,
            deckReverbA,
            deckReverbB,
            timePitchA,
            timePitchB,
            deckA,
            deckB
        ]
        for node in nodes {
            let au = node.auAudioUnit
            if au.maximumFramesToRender < Self.minimumMaxFramesPerSlice {
                au.maximumFramesToRender = Self.minimumMaxFramesPerSlice
            }
        }
    }

    private func observeConfigurationChanges() {
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    private func handleConfigurationChange() {
        audioQueue.async {
            if !self.engine.isRunning {
                self.engine.connect(self.voiceNode, to: self.voiceCompressorNode, format: self.format)
                self.engine.connect(self.voiceCompressorNode, to: self.voiceMixer, format: self.format)
                self.engine.connect(self.voiceMixer, to: self.limiterNode, format: self.format)
                self.engine.connect(self.limiterNode, to: self.engine.mainMixerNode, format: self.format)
                self.engine.connect(self.engine.mainMixerNode, to: self.engine.outputNode, format: nil)
                self.configureMaximumFramesPerSlice()
                if self.shouldBePlaying {
                    self.engine.prepare()
                    try? self.engine.start()
                    let activeNode = self.playerNode(for: self.activeDeck)
                    if !activeNode.isPlaying {
                        activeNode.play()
                    }
                }
            }
        }
    }

    private func connectGraph() {
        engine.attach(deckA)
        engine.attach(deckB)
        engine.attach(timePitchA)
        engine.attach(timePitchB)
        engine.attach(deckEQA)
        engine.attach(deckEQB)
        engine.attach(deckDelayA)
        engine.attach(deckDelayB)
        engine.attach(deckReverbA)
        engine.attach(deckReverbB)
        engine.attach(deckMixer)
        engine.attach(eqNode)
        engine.attach(voiceNode)
        engine.attach(voiceCompressorNode)
        engine.attach(voiceMixer)
        engine.attach(limiterNode)

        engine.connect(deckA, to: timePitchA, format: format)
        engine.connect(timePitchA, to: deckEQA, format: format)
        engine.connect(deckEQA, to: deckDelayA, format: format)
        engine.connect(deckDelayA, to: deckReverbA, format: format)
        engine.connect(deckReverbA, to: deckMixer, format: format)
        engine.connect(deckB, to: timePitchB, format: format)
        engine.connect(timePitchB, to: deckEQB, format: format)
        engine.connect(deckEQB, to: deckDelayB, format: format)
        engine.connect(deckDelayB, to: deckReverbB, format: format)
        engine.connect(deckReverbB, to: deckMixer, format: format)
        engine.connect(deckMixer, to: eqNode, format: format)
        engine.connect(eqNode, to: voiceMixer, format: format)
        engine.connect(voiceNode, to: voiceCompressorNode, format: format)
        engine.connect(voiceCompressorNode, to: voiceMixer, format: format)
        engine.connect(voiceMixer, to: limiterNode, format: format)
        engine.connect(limiterNode, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        configureMaximumFramesPerSlice()
    }
}
