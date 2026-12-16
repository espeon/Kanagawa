import Accelerate
import AVFAudio
import Foundation
import KanagawaCore

/// Detects quiet fade-outs, slope fade-outs, and beatless drum exits in the closing window of a track so crossfades avoid dead air or double-fading.
public struct OutroSilenceDetector: Sendable, Equatable {
    private struct RMSSecondBucket: Equatable, Sendable {
        let sec: Int
        var sum: Float
        var pulseSum: Float
        var count: Int
        var average: Float { count > 0 ? sum / Float(count) : -120 }
        var pulseAverage: Float { count > 0 ? pulseSum / Float(count) : 0 }
    }

    public let windowFromEndSeconds: TimeInterval
    public let thresholdDB: Float
    public let resetLoudThresholdDB: Float
    public let minSustainedSeconds: TimeInterval

    public private(set) var detectedOutroStart: TimeInterval?
    public private(set) var detectedOutroKind: DetectedOutroKind = .none
    private var quietRunStart: TimeInterval?
    private var quietRunDuration: TimeInterval = 0
    private var beatlessRunStart: TimeInterval?
    private var beatlessRunDuration: TimeInterval = 0
    private var boringRunStart: TimeInterval?
    private var boringRunDuration: TimeInterval = 0
    private var fadeResetLoudDuration: TimeInterval = 0
    private var closingShelfBuckets: [RMSSecondBucket] = []
    private var sustainedChorusPeakRMSDB: Float = -120.0
    private var sustainedChorusPeakPulse: Float = 0

    private var bodyWeightedRMSSum: Double = 0
    private var bodyRMSWeightSeconds: Double = 0
    private var bodyEMARMSDB: Double = -18.0
    private var bodyWeightedPulseSum: Double = 0
    private var bodyPulseWeightSeconds: Double = 0
    private var bodyEMALowBandPulse: Double = 0
    private var closingRMSBuckets: [RMSSecondBucket] = []
    private var recentRMSDB: Float = -120.0
    private var hasObservedRecent = false

    /// True once live closing RMS has dropped >= 6 dB below the track's body average or <= -26 dB (so cut FX should not fire on dying air).
    public var isTailQuietOrFading: Bool {
        if detectedOutroKind == .quiet || detectedOutroKind == .naturalFadeOut {
            return true
        }
        guard bodyRMSWeightSeconds >= 4.0, hasObservedRecent else {
            return false
        }
        return recentRMSDB <= effectiveBodyRMSDB - 6.0 || recentRMSDB <= -26.0
    }

    private var effectiveBodyRMSDB: Float {
        guard bodyRMSWeightSeconds > 0 else { return -18.0 }
        let mean = bodyWeightedRMSSum / bodyRMSWeightSeconds
        return Float(0.65 * mean + 0.35 * bodyEMARMSDB)
    }

    private var effectiveBodyLowBandPulse: Float {
        guard bodyPulseWeightSeconds > 0 else { return 0 }
        let mean = bodyWeightedPulseSum / bodyPulseWeightSeconds
        return Float(0.65 * mean + 0.35 * bodyEMALowBandPulse)
    }

    public init(
        windowFromEndSeconds: TimeInterval = 20.0,
        thresholdDB: Float = -28.0,
        resetLoudThresholdDB: Float = -22.0,
        minSustainedSeconds: TimeInterval = 1.25
    ) {
        self.windowFromEndSeconds = windowFromEndSeconds
        self.thresholdDB = thresholdDB
        self.resetLoudThresholdDB = resetLoudThresholdDB
        self.minSustainedSeconds = minSustainedSeconds
    }

    public mutating func observe(
        ptsSeconds: TimeInterval,
        bufferDuration: TimeInterval,
        rmsDB: Float,
        trackDuration: TimeInterval,
        lowBandPulse: Float? = nil,
        vocalPresence: Double? = nil
    ) {
        guard trackDuration >= 25.0, bufferDuration > 0 else {
            return
        }

        if ptsSeconds >= 12.0 {
            let recentAlpha = Float(1.0 - exp(-bufferDuration / 0.8))
            if !hasObservedRecent {
                recentRMSDB = rmsDB
                hasObservedRecent = true
            } else {
                recentRMSDB += recentAlpha * (rmsDB - recentRMSDB)
            }
        }

        // Accumulate time-weighted body baseline + slow tau=15s EMA over steady mid-body, skipping silence gaps.
        if trackDuration >= 40.0,
           ptsSeconds >= 15.0,
           ptsSeconds < trackDuration - 32.0,
           rmsDB > -55.0 {
            let alpha = 1.0 - exp(-bufferDuration / 15.0)
            if bodyRMSWeightSeconds == 0 {
                bodyEMARMSDB = Double(rmsDB)
            } else {
                bodyEMARMSDB += alpha * (Double(rmsDB) - bodyEMARMSDB)
            }
            bodyWeightedRMSSum += Double(rmsDB) * bufferDuration
            bodyRMSWeightSeconds += bufferDuration

            if let pulse = lowBandPulse {
                if bodyPulseWeightSeconds == 0 {
                    bodyEMALowBandPulse = Double(pulse)
                } else {
                    bodyEMALowBandPulse += alpha * (Double(pulse) - bodyEMALowBandPulse)
                }
                bodyWeightedPulseSum += Double(pulse) * bufferDuration
                bodyPulseWeightSeconds += bufferDuration
            }
        }

        // Multi-scale linear regression (4s..14s) for natural fade-out detection in the closing 28s.
        if trackDuration >= 40.0,
           ptsSeconds >= trackDuration - 28.0,
           bodyRMSWeightSeconds >= 4.0 {
            let bodyRMS = effectiveBodyRMSDB
            if detectedOutroKind == .naturalFadeOut {
                if rmsDB >= bodyRMS - 2.5 {
                    fadeResetLoudDuration += bufferDuration
                    if fadeResetLoudDuration >= 0.75 {
                        detectedOutroStart = nil
                        detectedOutroKind = .none
                        fadeResetLoudDuration = 0
                        closingRMSBuckets.removeAll()
                    }
                } else {
                    fadeResetLoudDuration = max(0, fadeResetLoudDuration - bufferDuration * 2.0)
                }
            } else {
                fadeResetLoudDuration = 0
            }

            let bucketSec = Int(floor(ptsSeconds))
            let pulseVal = lowBandPulse ?? 0
            if let lastIdx = closingRMSBuckets.indices.last, closingRMSBuckets[lastIdx].sec == bucketSec {
                closingRMSBuckets[lastIdx].sum += rmsDB
                closingRMSBuckets[lastIdx].pulseSum += pulseVal
                closingRMSBuckets[lastIdx].count += 1
            } else {
                closingRMSBuckets.append(RMSSecondBucket(sec: bucketSec, sum: rmsDB, pulseSum: pulseVal, count: 1))
                if closingRMSBuckets.count > 15 {
                    closingRMSBuckets.removeFirst(closingRMSBuckets.count - 15)
                }
            }

            if detectedOutroStart == nil, closingRMSBuckets.count >= 4 {
                let end = closingRMSBuckets.count
                let maxWindow = min(14, end)
                for width in stride(from: maxWindow, through: 4, by: -1) {
                    let start = end - width
                    let firstSec = closingRMSBuckets[start].sec
                    let lastSec = closingRMSBuckets[end - 1].sec
                    guard lastSec - firstSec == width - 1 else { continue }

                    let windowAverages = closingRMSBuckets[start..<end].map(\.average)
                    let firstAvg = windowAverages[0]
                    let lastAvg = windowAverages[width - 1]
                    let startMargin: Float = width <= 5 ? 2.0 : 0.5
                    let leadIdx = min(3, width - 2)
                    let leadingOk = width < 7 || (firstAvg - windowAverages[leadIdx]) >= Float(leadIdx) * 0.20

                    guard lastAvg <= bodyRMS - 3.0,
                          firstAvg <= bodyRMS - startMargin,
                          leadingOk,
                          (firstAvg - lastAvg) >= 1.8 else {
                        continue
                    }

                    let (slope, r2) = AudioTrackAnalyzer.linearRegression(windowAverages[...])
                    if slope <= -0.32,
                       (-slope * Double(width - 1)) >= 2.2,
                       r2 >= 0.72 {
                        detectedOutroStart = Double(firstSec)
                        detectedOutroKind = .naturalFadeOut
                        break
                    }
                }
            }
        }

        // Check boring outro / sustained post-chorus energy cliff in the closing tail window.
        let tailWindowStart = max(trackDuration * 0.68, trackDuration - 52.0)
        if trackDuration >= 60.0,
           ptsSeconds >= tailWindowStart,
           rmsDB > -55.0 {
            let sec = Int(floor(ptsSeconds))
            let pulseVal = lowBandPulse ?? 0
            if let lastIdx = closingShelfBuckets.indices.last, closingShelfBuckets[lastIdx].sec == sec {
                closingShelfBuckets[lastIdx].sum += rmsDB
                closingShelfBuckets[lastIdx].pulseSum += pulseVal
                closingShelfBuckets[lastIdx].count += 1
            } else {
                closingShelfBuckets.append(RMSSecondBucket(sec: sec, sum: rmsDB, pulseSum: pulseVal, count: 1))
                if closingShelfBuckets.count > 12 {
                    closingShelfBuckets.removeFirst(closingShelfBuckets.count - 12)
                }
            }
            if closingShelfBuckets.count >= 6 {
                let shelfSlice = closingShelfBuckets.suffix(6)
                let firstSec = shelfSlice.first!.sec
                let lastSec = shelfSlice.last!.sec
                if lastSec - firstSec <= 6 {
                    let shelfRMS = shelfSlice.reduce(Float(0)) { $0 + $1.average } / 6.0
                    if shelfRMS >= effectiveBodyRMSDB - 1.0, shelfRMS > sustainedChorusPeakRMSDB {
                        sustainedChorusPeakRMSDB = shelfRMS
                        let shelfPulse = shelfSlice.reduce(Float(0)) { $0 + $1.pulseAverage } / 6.0
                        if shelfPulse > 0 {
                            sustainedChorusPeakPulse = shelfPulse
                        }
                    }
                }
            }
        }
        if trackDuration >= 60.0,
           ptsSeconds >= max(trackDuration * 0.72, trackDuration - 44.0),
           bodyRMSWeightSeconds >= 6.0 {
            let bodyRMS = effectiveBodyRMSDB
            let lowVocals = vocalPresence.map { $0 < 0.30 } ?? true
            let hasSustainedChorus = sustainedChorusPeakRMSDB >= bodyRMS - 1.0
            let pulseDropped: Bool = if let pulse = lowBandPulse, sustainedChorusPeakPulse > 1e-4 {
                pulse <= sustainedChorusPeakPulse * 0.70
            } else {
                true
            }
            let bodyPulseRef = effectiveBodyLowBandPulse
            let isDrumsGoneBeatless = if let pulse = lowBandPulse, bodyPulseRef > 0.008 {
                pulse <= bodyPulseRef * 0.22
            } else {
                false
            }
            // Chorus cliffs drop >=3 dB from the chorus peak into an active lower-flux vamp, not a -12 dB breakdown or beatless drum exit.
            let isChorusCliff = hasSustainedChorus
                && !isDrumsGoneBeatless
                && rmsDB <= sustainedChorusPeakRMSDB - 3.0
                && rmsDB >= sustainedChorusPeakRMSDB - 8.5
                && pulseDropped
            let isPlateauBoring = ptsSeconds >= trackDuration - 38.0
                && !isDrumsGoneBeatless
                && rmsDB <= bodyRMS - 2.5
            let sustainedRequired: TimeInterval = isChorusCliff ? 3.2 : 5.5
            if (isPlateauBoring || isChorusCliff) && rmsDB > thresholdDB && lowVocals {
                if boringRunStart == nil {
                    boringRunStart = ptsSeconds
                }
                boringRunDuration += bufferDuration
                if boringRunDuration >= sustainedRequired, detectedOutroStart == nil {
                    detectedOutroStart = boringRunStart
                    detectedOutroKind = .boring
                }
            } else {
                boringRunDuration = max(0, boringRunDuration - bufferDuration * 2.0)
                if boringRunDuration == 0 {
                    boringRunStart = nil
                }
                if detectedOutroKind == .boring,
                   (rmsDB >= bodyRMS - 1.2 || (vocalPresence ?? 0) >= 0.45),
                   quietRunDuration == 0,
                   beatlessRunDuration == 0 {
                    detectedOutroStart = nil
                    detectedOutroKind = .none
                    boringRunDuration = 0
                    boringRunStart = nil
                }
            }
        }

        // Check beatless outro (drums dropping out) with leaky hysteresis in the closing 28s.
        let bodyPulse = effectiveBodyLowBandPulse
        if trackDuration >= 45.0,
           ptsSeconds >= trackDuration - 28.0,
           let pulse = lowBandPulse,
           bodyPulseWeightSeconds >= 4.0,
           bodyPulse > 0.008 {
            if pulse <= bodyPulse * 0.22 {
                if beatlessRunStart == nil {
                    beatlessRunStart = ptsSeconds
                }
                beatlessRunDuration += bufferDuration
                if beatlessRunDuration >= 2.5, detectedOutroStart == nil {
                    detectedOutroStart = beatlessRunStart
                    detectedOutroKind = .beatless
                }
            } else {
                beatlessRunDuration = max(0, beatlessRunDuration - bufferDuration * 2.0)
                if beatlessRunDuration == 0 {
                    beatlessRunStart = nil
                }
                if detectedOutroKind == .beatless,
                   pulse >= bodyPulse * 0.50,
                   quietRunDuration == 0 {
                    detectedOutroStart = nil
                    detectedOutroKind = .none
                    beatlessRunDuration = 0
                    beatlessRunStart = nil
                }
            }
        }

        guard ptsSeconds >= trackDuration - windowFromEndSeconds else {
            return
        }

        if rmsDB <= thresholdDB {
            if quietRunStart == nil {
                quietRunStart = ptsSeconds
            }
            quietRunDuration += bufferDuration
            if quietRunDuration >= minSustainedSeconds, detectedOutroStart == nil {
                detectedOutroStart = quietRunStart
                detectedOutroKind = .quiet
            }
        } else {
            quietRunDuration = max(0, quietRunDuration - bufferDuration * 2.0)
            if quietRunDuration == 0 {
                quietRunStart = nil
            }
            if detectedOutroKind == .quiet, rmsDB >= resetLoudThresholdDB, beatlessRunDuration == 0 {
                detectedOutroStart = nil
                detectedOutroKind = .none
                quietRunDuration = 0
                quietRunStart = nil
            }
        }
    }
}

/// Tracks the last ~6.5s of live low-band kick pulses so beat phase can be re-locked before transition planning.
public struct LiveBeatPhaseTracker: Sendable, Equatable {
    private struct Sample: Sendable, Equatable {
        let ptsSeconds: TimeInterval
        let lowBandPulse: Float
    }

    private var samples: [Sample] = []
    private let windowSeconds: TimeInterval = 6.5

    public init() {}

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    public mutating func observe(ptsSeconds: TimeInterval, lowBandPulse: Float) {
        if let last = samples.last, ptsSeconds < last.ptsSeconds - 0.5 {
            samples.removeAll(keepingCapacity: true)
        }
        samples.append(Sample(ptsSeconds: ptsSeconds, lowBandPulse: lowBandPulse))
        let cutoff = ptsSeconds - windowSeconds
        var trimCount = 0
        while trimCount < samples.count, samples[trimCount].ptsSeconds < cutoff {
            trimCount += 1
        }
        if trimCount > 0 {
            samples.removeFirst(trimCount)
        }
    }

    public func estimatedBeatOffsetSeconds(bpm: Double, minWindowSeconds: TimeInterval = 3.5) -> TimeInterval? {
        estimatedBeatLock(bpm: bpm, minWindowSeconds: minWindowSeconds)?.offset
    }

    public func estimatedBeatLock(
        bpm: Double,
        minWindowSeconds: TimeInterval = 3.5
    ) -> (offset: TimeInterval, sharpness: Double)? {
        guard bpm > 0,
              samples.count >= 24,
              let first = samples.first,
              let last = samples.last,
              (last.ptsSeconds - first.ptsSeconds) >= minWindowSeconds else {
            return nil
        }

        let period = 60.0 / bpm
        guard period > 0.2 else { return nil }

        let binCount = 32
        var phaseBins = [Double](repeating: 0, count: binCount)
        for i in 1..<samples.count {
            let onset = max(0.0, Double(samples[i].lowBandPulse - samples[i - 1].lowBandPulse))
            guard onset > 0 else { continue }
            let rawPhase = samples[i].ptsSeconds.truncatingRemainder(dividingBy: period)
            let normPhase = rawPhase < 0 ? rawPhase + period : rawPhase
            let bin = min(binCount - 1, max(0, Int((normPhase / period) * Double(binCount))))
            phaseBins[bin] += onset
        }

        var smoothed = [Double](repeating: 0, count: binCount)
        for i in 0..<binCount {
            let prev = phaseBins[(i + binCount - 1) % binCount]
            let next = phaseBins[(i + 1) % binCount]
            smoothed[i] = 0.25 * prev + 0.50 * phaseBins[i] + 0.25 * next
        }

        let meanBin = smoothed.reduce(0, +) / Double(binCount)
        var bestBin = 0
        var maxBin = 0.0
        for i in 0..<binCount where smoothed[i] > maxBin {
            maxBin = smoothed[i]
            bestBin = i
        }
        guard meanBin > 1e-6 else { return nil }
        let sharpness = maxBin / meanBin
        guard sharpness >= 1.35 else {
            return nil
        }
        return ((Double(bestBin) + 0.5) / Double(binCount) * period, sharpness)
    }
}

/// Captures the most recent ~4.5s of active deck PCM so cold/abrupt track endings can extend smoothly via a beat-locked loop.
public struct BeatLoopRecorder: Sendable {
    private var channels: [[Float]] = []
    private var sampleRate: Double = 0
    private var latestEndPTS: TimeInterval = 0
    private let maxDurationSeconds: TimeInterval = 8.0

    public init() {}

    public mutating func reset() {
        channels.removeAll(keepingCapacity: true)
        sampleRate = 0
        latestEndPTS = 0
    }

    public mutating func append(_ buffer: AVAudioPCMBuffer, ptsSeconds: TimeInterval) {
        let frames = Int(buffer.frameLength)
        let chCount = Int(buffer.format.channelCount)
        let rate = buffer.format.sampleRate
        guard frames > 0, chCount > 0, rate > 0, let ptrs = buffer.floatChannelData else {
            return
        }

        if sampleRate != rate || channels.count != chCount || ptsSeconds < latestEndPTS - 0.5 {
            channels = Array(repeating: [], count: chCount)
            sampleRate = rate
        }

        let maxFrames = Int((maxDurationSeconds * rate).rounded())
        for ch in 0..<chCount {
            let slice = UnsafeBufferPointer(start: ptrs[ch], count: frames)
            channels[ch].append(contentsOf: slice)
            if channels[ch].count > maxFrames {
                channels[ch].removeFirst(channels[ch].count - maxFrames)
            }
        }
        latestEndPTS = ptsSeconds + Double(frames) / rate
    }

    private func findAlignedSpan(
        bpm: Double,
        beatOffsetSeconds: Double,
        beats: Double
    ) -> (startFrame: Int, endFrame: Int, seamFrames: Int)? {
        guard bpm > 0, beats > 0, sampleRate > 0, let primary = channels.first else {
            return nil
        }
        let totalFrames = primary.count
        let hop = max(1, Int((0.02 * sampleRate).rounded()))
        guard totalFrames > hop else { return nil }

        // Measure recent groove loudness so quiet fade-out tails (e.g. -32 dB decay) don't get looped as dead air.
        var peakHopRMS: Float = 0
        var scanPos = 0
        while scanPos + hop <= totalFrames {
            var hopRMS: Float = 0
            primary.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + scanPos, 1, &hopRMS, vDSP_Length(hop))
            }
            if hopRMS > peakHopRMS { peakHopRMS = hopRMS }
            scanPos += hop
        }
        let tailActivityFloor = max(Float(0.035), peakHopRMS * 0.22)
        guard peakHopRMS >= 0.035 else { return nil }

        // Trim trailing silence and faint fade-out tails so loops grab audible groove rather than dead air.
        var effectiveEndFrame = 0
        var scanEnd = totalFrames
        while scanEnd >= hop {
            let scanStart = scanEnd - hop
            var rms: Float = 0
            primary.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + scanStart, 1, &rms, vDSP_Length(hop))
            }
            if rms >= tailActivityFloor {
                effectiveEndFrame = scanEnd
                break
            }
            scanEnd = scanStart
        }
        guard effectiveEndFrame > 0 else { return nil }

        let beatPeriod = 60.0 / bpm
        let spanSeconds = beatPeriod * beats
        let spanFrames = Int((spanSeconds * sampleRate).rounded())
        let seamFrames = min(spanFrames / 8, max(32, Int((0.008 * sampleRate).rounded())))
        guard spanFrames > seamFrames * 2 else { return nil }

        let endPTS = latestEndPTS - Double(totalFrames - effectiveEndFrame) / sampleRate
        let beatIndex = floor((endPTS - beatOffsetSeconds) / beatPeriod)
        let alignedEndPTS = beatOffsetSeconds + beatIndex * beatPeriod
        let shiftFrames = Int(((endPTS - alignedEndPTS) * sampleRate).rounded())
        let candidateAlignedEnd = effectiveEndFrame - max(0, shiftFrames)
        let spanEndFrame = (candidateAlignedEnd - spanFrames >= seamFrames) ? candidateAlignedEnd : effectiveEndFrame

        let spanStartFrame = spanEndFrame - spanFrames
        guard spanStartFrame >= seamFrames else { return nil }

        var spanRMS: Float = 0
        primary.withUnsafeBufferPointer { ptr in
            vDSP_rmsqv(ptr.baseAddress! + spanStartFrame, 1, &spanRMS, vDSP_Length(spanFrames))
        }
        guard spanRMS >= max(Float(0.045), peakHopRMS * 0.28) else { return nil }
        return (spanStartFrame, spanEndFrame, seamFrames)
    }

    public func buildLoopBuffer(bpm: Double, beatOffsetSeconds: Double) -> AVAudioPCMBuffer? {
        let beatPeriod = 60.0 / max(bpm, 1.0)
        let loopBeats = (beatPeriod * 4.0) <= 2.4 ? 4.0 : 2.0
        guard let span = findAlignedSpan(bpm: bpm, beatOffsetSeconds: beatOffsetSeconds, beats: loopBeats) else {
            return nil
        }
        let loopFrames = span.endFrame - span.startFrame
        let seamFrames = span.seamFrames

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels.count),
            interleaved: false
        ),
        let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(loopFrames)),
        let outChannels = outBuffer.floatChannelData else {
            return nil
        }

        outBuffer.frameLength = AVAudioFrameCount(loopFrames)
        let fadeStart = loopFrames - seamFrames
        for ch in 0..<channels.count {
            let src = channels[ch]
            let dst = outChannels[ch]
            src.withUnsafeBufferPointer { srcPtr in
                dst.update(from: srcPtr.baseAddress! + span.startFrame, count: loopFrames)
            }
            for i in 0..<seamFrames {
                let u = Float(i + 1) / Float(seamFrames + 1)
                let angle = u * (.pi * 0.5)
                let tailSample = src[span.endFrame - seamFrames + i]
                let preStartSample = src[span.startFrame - seamFrames + i]
                dst[fadeStart + i] = tailSample * cos(angle) + preStartSample * sin(angle)
            }
        }
        return outBuffer
    }

    /// Builds an accelerating stutter roll (`1, 1, 1/2, 1/2, 4x1/4, 4x1/8` beats) for Wild-mode transitions, optionally extending `1/8`-beat slices to cover `minimumDurationSeconds`.
    public func buildStutterRollBuffer(
        bpm: Double,
        beatOffsetSeconds: Double,
        minimumDurationSeconds: TimeInterval = 0
    ) -> AVAudioPCMBuffer? {
        guard let span = findAlignedSpan(bpm: bpm, beatOffsetSeconds: beatOffsetSeconds, beats: 1.0) else {
            return nil
        }
        let beatFrames = span.endFrame - span.startFrame
        let fractions: [Double] = [1.0, 1.0, 0.5, 0.5, 0.25, 0.25, 0.25, 0.25, 0.125, 0.125, 0.125, 0.125]
        var sliceLengths = fractions.compactMap { frac -> Int? in
            let len = Int((Double(beatFrames) * frac).rounded())
            return len >= 64 ? len : nil
        }
        var totalOutFrames = sliceLengths.reduce(0, +)
        if minimumDurationSeconds > 0, let tailSlice = sliceLengths.last {
            let minFrames = Int((minimumDurationSeconds * sampleRate).rounded())
            var extraSlices = 0
            while totalOutFrames < minFrames && extraSlices < 64 {
                sliceLengths.append(tailSlice)
                totalOutFrames += tailSlice
                extraSlices += 1
            }
        }
        return renderSliceLoopBuffer(span: span, sliceLengths: sliceLengths)
    }

    private func renderSliceLoopBuffer(
        span: (startFrame: Int, endFrame: Int, seamFrames: Int),
        sliceLengths: [Int]
    ) -> AVAudioPCMBuffer? {
        let unitFrames = span.endFrame - span.startFrame
        let totalOutFrames = sliceLengths.reduce(0, +)
        guard totalOutFrames > 0,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: sampleRate,
                  channels: AVAudioChannelCount(channels.count),
                  interleaved: false
              ),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalOutFrames)),
              let outChannels = outBuffer.floatChannelData else {
            return nil
        }

        outBuffer.frameLength = AVAudioFrameCount(totalOutFrames)
        for ch in 0..<channels.count {
            let src = channels[ch]
            let dst = outChannels[ch]
            var writeCursor = 0
            for sliceLen in sliceLengths {
                let copyCount = min(sliceLen, unitFrames)
                let sliceSeam = min(span.seamFrames, max(8, copyCount / 6))
                src.withUnsafeBufferPointer { srcPtr in
                    (dst + writeCursor).update(from: srcPtr.baseAddress! + span.startFrame, count: copyCount)
                }
                for i in 0..<sliceSeam {
                    let u = Float(i + 1) / Float(sliceSeam + 1)
                    let angle = u * (.pi * 0.5)
                    let tailSample = src[span.startFrame + copyCount - sliceSeam + i]
                    let preStartSample = src[span.startFrame - sliceSeam + i]
                    dst[writeCursor + copyCount - sliceSeam + i] = tailSample * cos(angle) + preStartSample * sin(angle)
                }
                writeCursor += copyCount
            }
        }
        return outBuffer
    }
}

/// On-device `vDSP`-accelerated analyzer for RMS loudness, leading silence, BPM, beat phase, and Camelot musical key.
public enum AudioTrackAnalyzer {
    private static let fftSize = 2048
    private static let log2n: vDSP_Length = 11
    private static let hopSize = 512

    // Krumhansl-Schmuckler key profiles (index 0 = tonic).
    private static let majorProfile: [Double] = [
        6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88
    ]
    private static let minorProfile: [Double] = [
        6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17
    ]

    public static func rmsDB(of buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frameCount > 0, channelCount > 0, let channelData = buffer.floatChannelData else {
            return -120.0
        }

        var meanSquareSum: Float = 0
        for ch in 0..<channelCount {
            var rms: Float = 0
            vDSP_rmsqv(channelData[ch], 1, &rms, vDSP_Length(frameCount))
            meanSquareSum += rms * rms
        }
        let combinedRMS = sqrt(meanSquareSum / Float(channelCount))
        guard combinedRMS > 1e-6 else { return -120.0 }
        return 20.0 * log10(combinedRMS)
    }

    /// Builds a 1-bar (or 1/2-bar at slow BPMs) seamless instrumental loop from standby opener buffers,
    /// returning `nil` if vocals are already present or audio is too quiet to loop cleanly.
    public static func buildIncomingIntroLoopBuffer(
        from buffers: [AVAudioPCMBuffer],
        bpm: Double,
        beatsPerBar: Int = 4
    ) -> AVAudioPCMBuffer? {
        guard bpm > 0, let first = buffers.first else { return nil }
        let sampleRate = first.format.sampleRate
        let channelCount = Int(first.format.channelCount)
        guard sampleRate > 0, channelCount > 0 else { return nil }

        var channels = Array(repeating: [Float](), count: channelCount)
        for buffer in buffers {
            guard Int(buffer.format.channelCount) == channelCount,
                  abs(buffer.format.sampleRate - sampleRate) < 1.0,
                  let ptrs = buffer.floatChannelData else {
                continue
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { continue }
            for ch in 0..<channelCount {
                let slice = UnsafeBufferPointer(start: ptrs[ch], count: frames)
                channels[ch].append(contentsOf: slice)
            }
        }

        let primary = channels[0]
        let totalFrames = primary.count
        let hop = max(1, Int((0.02 * sampleRate).rounded()))
        guard totalFrames > hop * 4 else { return nil }

        var startFrame = 0
        while startFrame + hop <= totalFrames {
            var hopRMS: Float = 0
            primary.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + startFrame, 1, &hopRMS, vDSP_Length(hop))
            }
            if hopRMS >= 0.03 { break }
            startFrame += hop
        }

        let beatPeriod = 60.0 / bpm
        let barBeats = Double(max(2, beatsPerBar))
        let spanBeats = (beatPeriod * barBeats) <= 2.4 ? barBeats : 2.0
        let loopFrames = Int((spanBeats * beatPeriod * sampleRate).rounded())
        let seamFrames = min(loopFrames / 8, max(32, Int((0.008 * sampleRate).rounded())))
        guard loopFrames > seamFrames * 2,
              totalFrames >= startFrame + loopFrames,
              let format = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: sampleRate,
                  channels: AVAudioChannelCount(channelCount),
                  interleaved: false
              ),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(loopFrames)),
              let outChannels = outBuffer.floatChannelData else {
            return nil
        }

        outBuffer.frameLength = AVAudioFrameCount(loopFrames)
        let fadeStart = loopFrames - seamFrames
        for ch in 0..<channelCount {
            let src = channels[ch]
            let dst = outChannels[ch]
            src.withUnsafeBufferPointer { srcPtr in
                dst.update(from: srcPtr.baseAddress! + startFrame, count: loopFrames)
            }
            if startFrame >= seamFrames {
                for i in 0..<seamFrames {
                    let u = Float(i + 1) / Float(seamFrames + 1)
                    let angle = u * (.pi * 0.5)
                    let tailSample = src[startFrame + loopFrames - seamFrames + i]
                    let preStartSample = src[startFrame - seamFrames + i]
                    dst[fadeStart + i] = tailSample * cos(angle) + preStartSample * sin(angle)
                }
            } else {
                for i in 0..<seamFrames {
                    let u = Float(i + 1) / Float(seamFrames + 1)
                    let angle = u * (.pi * 0.5)
                    dst[i] *= sin(angle)
                    dst[fadeStart + i] *= cos(angle)
                }
            }
        }

        guard rmsDB(of: outBuffer) >= -24.0, vocalPresence(of: outBuffer) < 0.25 else {
            return nil
        }
        return outBuffer
    }

    public static func isSilentBuffer(_ buffer: AVAudioPCMBuffer, thresholdDB: Float = -54.0) -> Bool {
        rmsDB(of: buffer) < thresholdDB
    }

    /// Lightweight low-band (< 160 Hz) RMS energy of a live PCM buffer for beatless-outro detection.
    public static func lowBandPulse(of buffer: AVAudioPCMBuffer) -> Float {
        let mono = extractMonoSamples(from: buffer, decimationFactor: 2)
        let rate = buffer.format.sampleRate / 2.0
        guard !mono.isEmpty, rate > 0 else { return 0 }
        let dt = 1.0 / rate
        let rc = 1.0 / (2.0 * Double.pi * 160.0)
        let alpha = Float(dt / (rc + dt))
        var lp: Float = 0
        var sumSq: Double = 0
        for s in mono {
            lp += alpha * (s - lp)
            sumSq += Double(lp * lp)
        }
        return Float(sqrt(sumSq / Double(mono.count)))
    }

    /// Lightweight vocal-presence heuristic (300–3,400 Hz energy ratio, 0...1) on a live PCM buffer.
    public static func vocalPresence(of buffer: AVAudioPCMBuffer) -> Double {
        guard rmsDB(of: buffer) >= -36.0 else { return 0 }
        let mono = extractMonoSamples(from: buffer, decimationFactor: 2)
        let rate = buffer.format.sampleRate / 2.0
        guard mono.count >= 64, rate > 0 else { return 0 }

        let dt = 1.0 / rate
        let hpRC = 1.0 / (2.0 * Double.pi * 300.0)
        let hpAlpha = Float(hpRC / (hpRC + dt))
        let lpRC = 1.0 / (2.0 * Double.pi * 3_400.0)
        let lpAlpha = Float(dt / (lpRC + dt))

        var hpPrevOut: Float = 0
        var hpPrevIn: Float = 0
        var lpPrev: Float = 0
        var totalEnergy: Double = 0
        var vocalEnergy: Double = 0

        for x in mono {
            let hp = hpAlpha * (hpPrevOut + x - hpPrevIn)
            hpPrevIn = x
            hpPrevOut = hp
            lpPrev += lpAlpha * (hp - lpPrev)
            totalEnergy += Double(x * x)
            vocalEnergy += Double(lpPrev * lpPrev)
        }
        guard totalEnergy > 1e-8 else { return 0 }
        let ratio = vocalEnergy / totalEnergy
        return min(max((ratio - 0.18) / 0.55, 0.0), 1.0)
    }

    public static func extractMonoSamples(from buffer: AVAudioPCMBuffer, decimationFactor: Int = 2) -> [Float] {
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        let step = max(1, decimationFactor)
        guard frameCount > 0, channelCount > 0, let channelData = buffer.floatChannelData else {
            return []
        }

        let outputCount = (frameCount + step - 1) / step
        var mono = [Float]()
        mono.reserveCapacity(outputCount)
        let invChannels = 1.0 / Float(channelCount)

        if channelCount == 1 {
            let src = channelData[0]
            var i = 0
            while i < frameCount {
                mono.append(src[i])
                i += step
            }
        } else if channelCount == 2 {
            let left = channelData[0]
            let right = channelData[1]
            var i = 0
            while i < frameCount {
                mono.append((left[i] + right[i]) * 0.5)
                i += step
            }
        } else {
            var i = 0
            while i < frameCount {
                var sum: Float = 0
                for ch in 0..<channelCount {
                    sum += channelData[ch][i]
                }
                mono.append(sum * invChannels)
                i += step
            }
        }
        return mono
    }

    public static func analyze(monoSamples: [Float], sampleRate: Double, trackID: String) -> TrackAudioFeatures {
        guard sampleRate > 0, !monoSamples.isEmpty else {
            return TrackAudioFeatures(
                trackID: trackID,
                bpm: 0,
                beatConfidence: 0,
                beatOffsetSeconds: 0,
                key: nil,
                leadingSilenceSeconds: 0
            )
        }

        let analyzedDuration = Double(monoSamples.count) / sampleRate
        let leadingSilence = detectLeadingSilence(monoSamples: monoSamples, sampleRate: sampleRate)

        guard monoSamples.count >= fftSize else {
            return TrackAudioFeatures(
                trackID: trackID,
                bpm: 0,
                beatConfidence: 0,
                beatOffsetSeconds: 0,
                key: nil,
                leadingSilenceSeconds: leadingSilence,
                mixInSeconds: 0,
                analyzedDurationSeconds: analyzedDuration
            )
        }

        let halfN = fftSize / 2
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return TrackAudioFeatures(
                trackID: trackID,
                bpm: 0,
                beatConfidence: 0,
                beatOffsetSeconds: 0,
                key: nil,
                leadingSilenceSeconds: leadingSilence,
                mixInSeconds: 0,
                analyzedDurationSeconds: analyzedDuration
            )
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftSize)
        var magnitudes = [Float](repeating: 0, count: halfN)
        var prevMagnitudes = [Float](repeating: 0, count: halfN)

        let frameCount = 1 + (monoSamples.count - fftSize) / hopSize
        var flux = [Double]()
        flux.reserveCapacity(frameCount)
        var frameRMSDB = [Float]()
        frameRMSDB.reserveCapacity(frameCount)
        var frameLowFlux = [Double]()
        frameLowFlux.reserveCapacity(frameCount)
        var frameVocalScore = [Double]()
        frameVocalScore.reserveCapacity(frameCount)
        var frameMidRatio = [Double]()
        frameMidRatio.reserveCapacity(frameCount)
        var frameHighRatio = [Double]()
        frameHighRatio.reserveCapacity(frameCount)
        var frameChroma = [Double](repeating: 0, count: frameCount * 12)

        let binHz = sampleRate / Double(fftSize)
        let minBin = max(1, Int(ceil(65.0 / binHz)))
        let maxBin = min(halfN - 1, Int(floor(2000.0 / binHz)))
        let lowMinBin = max(1, Int(ceil(40.0 / binHz)))
        let lowMaxBin = min(halfN - 1, Int(floor(180.0 / binHz)))
        let vocalMinBin = max(1, Int(ceil(300.0 / binHz)))
        let vocalMaxBin = min(halfN - 1, Int(floor(3_400.0 / binHz)))
        let midFullMinBin = max(1, Int(ceil(60.0 / binHz)))
        let midFullMaxBin = min(halfN - 1, Int(floor(8_000.0 / binHz)))
        let highMinBin = max(1, Int(ceil(2_000.0 / binHz)))
        let highMaxBin = min(halfN - 1, Int(floor(8_000.0 / binHz)))

        var binPitchClasses = [Int](repeating: 0, count: halfN)
        if minBin <= maxBin {
            for bin in minBin...maxBin {
                let freq = Double(bin) * binHz
                let midi = 69.0 + 12.0 * log2(freq / 440.0)
                binPitchClasses[bin] = ((Int(round(midi)) % 12) + 12) % 12
            }
        }

        for frameIndex in 0..<frameCount {
            let start = frameIndex * hopSize
            var frameRMS: Float = 0
            monoSamples.withUnsafeBufferPointer { samplePtr in
                let base = samplePtr.baseAddress! + start
                vDSP_rmsqv(base, 1, &frameRMS, vDSP_Length(fftSize))
                vDSP_vmul(base, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            let rmsDB: Float = frameRMS > 1e-6 ? 20.0 * log10(frameRMS) : -120.0
            frameRMSDB.append(rmsDB)

            for k in 0..<halfN {
                real[k] = windowed[2 * k]
                imag[k] = windowed[2 * k + 1]
            }

            real.withUnsafeMutableBufferPointer { realPtr in
                imag.withUnsafeMutableBufferPointer { imagPtr in
                    var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                    vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
                }
            }

            // First element holds packed DC/Nyquist, skip bin 0.
            var frameFlux: Double = 0
            var lowBandFlux: Double = 0
            if frameIndex > 0 {
                for k in 1..<halfN {
                    let diff = magnitudes[k] - prevMagnitudes[k]
                    if diff > 0 {
                        let d = Double(diff)
                        frameFlux += d
                        if k >= lowMinBin && k <= lowMaxBin {
                            lowBandFlux += d
                        }
                    }
                    prevMagnitudes[k] = magnitudes[k]
                }
            } else {
                for k in 1..<halfN {
                    prevMagnitudes[k] = magnitudes[k]
                }
            }
            flux.append(frameFlux)
            frameLowFlux.append(lowBandFlux)

            var fullEnergy: Double = 0
            if midFullMinBin <= midFullMaxBin {
                for bin in midFullMinBin...midFullMaxBin {
                    let m = Double(magnitudes[bin])
                    fullEnergy += m * m
                }
            }
            let vocalMetrics = Self.spectralVocalAnalysis(
                magnitudes: magnitudes,
                rmsDB: rmsDB,
                fullEnergy: fullEnergy,
                vocalMinBin: vocalMinBin,
                vocalMaxBin: vocalMaxBin
            )
            frameVocalScore.append(vocalMetrics.score)
            frameMidRatio.append(vocalMetrics.midRatio)

            var highEnergy: Double = 0
            if highMinBin <= highMaxBin, fullEnergy > 1e-8 {
                for bin in highMinBin...highMaxBin {
                    let m = Double(magnitudes[bin])
                    highEnergy += m * m
                }
                frameHighRatio.append(highEnergy / fullEnergy)
            } else {
                frameHighRatio.append(0)
            }

            if minBin <= maxBin {
                let rowOffset = frameIndex * 12
                for bin in minBin...maxBin {
                    frameChroma[rowOffset + binPitchClasses[bin]] += Double(magnitudes[bin])
                }
            }
        }

        let frameRate = sampleRate / Double(hopSize)
        let naturalFadeInSeconds = detectNaturalFadeInSeconds(
            frameRMSDB: frameRMSDB,
            frameRate: frameRate,
            leadingSilenceSeconds: leadingSilence
        )
        let rawEntrySecond: Int = if naturalFadeInSeconds >= 3.0 {
            0
        } else {
            detectMixInSeconds(
                frameRMSDB: frameRMSDB,
                frameLowFlux: frameLowFlux,
                frameMidBandRatio: frameMidRatio,
                frameVocalScore: frameVocalScore,
                frameRate: frameRate
            )
        }
        let bodyStartFrame = rawEntrySecond >= 6
            ? min(max(0, frameCount - 16), Int((Double(rawEntrySecond) * frameRate).rounded()))
            : 0

        let (bpm, confidence, bodyBeatOffset) = estimateTempo(
            from: bodyStartFrame > 0 ? Array(flux[bodyStartFrame...]) : flux,
            frameRate: frameRate
        )

        var chroma = [Double](repeating: 0, count: 12)
        for f in bodyStartFrame..<frameCount {
            let rowOffset = f * 12
            for p in 0..<12 {
                chroma[p] += frameChroma[rowOffset + p]
            }
        }
        let key = estimateKey(from: chroma)

        let beatOffsetSeconds: Double
        if bpm > 0 && bodyStartFrame > 0 {
            let period = 60.0 / bpm
            let rawAbs = (Double(bodyStartFrame) / frameRate) + bodyBeatOffset
            beatOffsetSeconds = ((rawAbs.truncatingRemainder(dividingBy: period)) + period)
                .truncatingRemainder(dividingBy: period)
        } else {
            beatOffsetSeconds = bodyBeatOffset
        }

        let downbeatOffsetSeconds = estimateDownbeatOffset(
            bpm: bpm,
            confidence: confidence,
            beatOffsetSeconds: beatOffsetSeconds,
            flux: flux,
            frameLowFlux: frameLowFlux,
            bodyStartFrame: bodyStartFrame,
            frameRate: frameRate
        )

        let mixInSeconds: Double
        if rawEntrySecond >= 6 {
            if bpm > 0 && confidence >= 0.25 {
                let period = 60.0 / bpm
                let barPeriod = period * 4.0
                let rawTarget = Double(rawEntrySecond)
                let snappedDownbeat = downbeatOffsetSeconds + ((rawTarget - downbeatOffsetSeconds) / barPeriod).rounded() * barPeriod
                if abs(snappedDownbeat - rawTarget) <= 1.5 {
                    mixInSeconds = min(55.0, max(6.0, snappedDownbeat))
                } else {
                    let snappedBeat = beatOffsetSeconds + ((rawTarget - beatOffsetSeconds) / period).rounded() * period
                    mixInSeconds = min(55.0, max(6.0, snappedBeat))
                }
            } else {
                mixInSeconds = min(55.0, Double(rawEntrySecond))
            }
        } else {
            mixInSeconds = 0
        }

        let vocalWindowStart = min(frameCount - 1, Int((mixInSeconds * frameRate).rounded()))
        let vocalWindowEnd = min(frameCount, vocalWindowStart + Int((8.0 * frameRate).rounded()))
        let introVocalPresence: Double
        if vocalWindowStart < vocalWindowEnd {
            let sortedVocals = frameVocalScore[vocalWindowStart..<vocalWindowEnd].sorted()
            let idx = min(sortedVocals.count - 1, Int(floor(Double(sortedVocals.count - 1) * 0.75)))
            introVocalPresence = sortedVocals[idx]
        } else {
            introVocalPresence = 0
        }

        let bodyRMSSlice = frameRMSDB[bodyStartFrame..<frameCount].sorted()
        let bodyRMSMedian = bodyRMSSlice.isEmpty ? Float(-24.0) : bodyRMSSlice[bodyRMSSlice.count / 2]
        let bodyLowFlux = Self.percentileSecondBucketFlux(
            frameLowFlux[bodyStartFrame..<frameCount],
            frameRate: frameRate,
            quantile: 0.65
        )
        let bodyFluxMean = flux[bodyStartFrame..<frameCount].reduce(0, +) / Double(max(1, frameCount - bodyStartFrame))
        let bodyHighMean = frameHighRatio[bodyStartFrame..<frameCount].reduce(0, +) / Double(max(1, frameCount - bodyStartFrame))

        let rmsNorm = min(max((Double(bodyRMSMedian) + 26.0) / 18.0, 0.0), 1.0)
        let fluxNorm = min(max(bodyFluxMean / 35.0, 0.0), 1.0)
        let brightNorm = min(max(bodyHighMean * 2.5, 0.0), 1.0)
        let energy = min(max(rmsNorm * 0.50 + fluxNorm * 0.30 + brightNorm * 0.20, 0.0), 1.0)

        var headTempoDriftBPM = 0.0
        let halfSpanFrames = (frameCount - bodyStartFrame) / 2
        if bpm > 0, confidence >= 0.35, Double(halfSpanFrames) / frameRate >= 18.0 {
            let midFrame = bodyStartFrame + halfSpanFrames
            let firstHalf = estimateTempo(from: Array(flux[bodyStartFrame..<midFrame]), frameRate: frameRate)
            let secondHalf = estimateTempo(from: Array(flux[midFrame..<frameCount]), frameRate: frameRate)
            if firstHalf.confidence >= 0.45, secondHalf.confidence >= 0.45 {
                let halfDrift = TrackAudioFeatures.octaveFoldedBPMDrift(from: firstHalf.bpm, to: secondHalf.bpm)
                // Require high confidence on both halves before reporting large non-octave jumps (avoids noisy 3:2/subharmonic splits).
                let passesConfidence = halfDrift <= 8.0 || (firstHalf.confidence >= 0.62 && secondHalf.confidence >= 0.62)
                if passesConfidence, halfDrift >= 0.8 {
                    headTempoDriftBPM = halfDrift
                }
            }
        }

        return TrackAudioFeatures(
            trackID: trackID,
            bpm: bpm,
            beatConfidence: confidence,
            beatOffsetSeconds: beatOffsetSeconds,
            key: key,
            leadingSilenceSeconds: leadingSilence,
            mixInSeconds: mixInSeconds,
            analyzedDurationSeconds: analyzedDuration,
            energy: energy,
            downbeatOffsetSeconds: downbeatOffsetSeconds,
            introVocalPresence: introVocalPresence,
            naturalFadeInSeconds: naturalFadeInSeconds,
            bodyRMSDB: Double(bodyRMSMedian),
            bodyLowFlux: bodyLowFlux,
            tempoDriftBPM: headTempoDriftBPM
        )
    }

    /// Analyzes a decoded tail window (seeked near EOF for offline tracks) using head-anchored body baselines and without extrapolating the head's beat grid.
    public static func analyzeTail(
        tailMonoSamples: [Float],
        sampleRate: Double,
        tailStartTimeSeconds: Double,
        totalTrackDurationSeconds: Double,
        headFeatures: TrackAudioFeatures
    ) -> TrackTailFeatures {
        guard sampleRate > 0,
              totalTrackDurationSeconds >= 50.0,
              tailStartTimeSeconds > 10.0,
              tailMonoSamples.count >= fftSize else {
            return .none
        }

        let tailDuration = Double(tailMonoSamples.count) / sampleRate
        guard (tailStartTimeSeconds + tailDuration) >= (totalTrackDurationSeconds - 1.5) else {
            return .none
        }

        let halfN = fftSize / 2
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return .none
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let binHz = sampleRate / Double(fftSize)
        let lowMinBin = max(1, Int(ceil(40.0 / binHz)))
        let lowMaxBin = min(halfN - 1, Int(floor(180.0 / binHz)))
        let vocalMinBin = max(1, Int(ceil(300.0 / binHz)))
        let vocalMaxBin = min(halfN - 1, Int(floor(3_400.0 / binHz)))
        let midFullMinBin = max(1, Int(ceil(60.0 / binHz)))
        let midFullMaxBin = min(halfN - 1, Int(floor(8_000.0 / binHz)))

        let frameCount = 1 + (tailMonoSamples.count - fftSize) / hopSize
        let frameRate = sampleRate / Double(hopSize)
        let totalTailSeconds = Int(floor(Double(frameCount) / frameRate))
        guard totalTailSeconds >= 24 else { return .none }

        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)
        var windowed = [Float](repeating: 0, count: fftSize)
        var magnitudes = [Float](repeating: 0, count: halfN)
        var prevMagnitudes = [Float](repeating: 0, count: halfN)

        var frameRMSDB = [Float]()
        frameRMSDB.reserveCapacity(frameCount)
        var frameAllFlux = [Double]()
        frameAllFlux.reserveCapacity(frameCount)
        var frameLowFlux = [Double]()
        frameLowFlux.reserveCapacity(frameCount)
        var frameVocalScore = [Double]()
        frameVocalScore.reserveCapacity(frameCount)

        for frameIndex in 0..<frameCount {
            let start = frameIndex * hopSize
            var frameRMS: Float = 0
            tailMonoSamples.withUnsafeBufferPointer { samplePtr in
                let base = samplePtr.baseAddress! + start
                vDSP_rmsqv(base, 1, &frameRMS, vDSP_Length(fftSize))
                vDSP_vmul(base, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            let rmsDB: Float = frameRMS > 1e-6 ? 20.0 * log10(frameRMS) : -120.0
            frameRMSDB.append(rmsDB)

            for k in 0..<halfN {
                real[k] = windowed[2 * k]
                imag[k] = windowed[2 * k + 1]
            }
            real.withUnsafeMutableBufferPointer { realPtr in
                imag.withUnsafeMutableBufferPointer { imagPtr in
                    var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                    vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
                }
            }

            var allFlux = 0.0
            var lowBandFlux = 0.0
            if frameIndex > 0 {
                for k in 1..<halfN {
                    let diff = magnitudes[k] - prevMagnitudes[k]
                    if diff > 0 {
                        let d = Double(diff)
                        allFlux += d
                        if k >= lowMinBin && k <= lowMaxBin {
                            lowBandFlux += d
                        }
                    }
                    prevMagnitudes[k] = magnitudes[k]
                }
            } else {
                for k in 1..<halfN {
                    prevMagnitudes[k] = magnitudes[k]
                }
            }
            frameAllFlux.append(allFlux)
            frameLowFlux.append(lowBandFlux)

            var fullEnergy = 0.0
            if midFullMinBin <= midFullMaxBin {
                for bin in midFullMinBin...midFullMaxBin {
                    let m = Double(magnitudes[bin])
                    fullEnergy += m * m
                }
            }
            frameVocalScore.append(
                Self.spectralVocalAnalysis(
                    magnitudes: magnitudes,
                    rmsDB: rmsDB,
                    fullEnergy: fullEnergy,
                    vocalMinBin: vocalMinBin,
                    vocalMaxBin: vocalMaxBin
                ).score
            )
        }

        var bucketRMSDB = [Float](repeating: -120, count: totalTailSeconds)
        var bucketLowFlux = [Double](repeating: 0, count: totalTailSeconds)
        var bucketVocal = [Double](repeating: 0, count: totalTailSeconds)
        for s in 0..<totalTailSeconds {
            let lo = min(frameCount, Int(Double(s) * frameRate))
            let hi = min(frameCount, Int(Double(s + 1) * frameRate))
            let count = max(1, hi - lo)
            var rmsSum: Float = 0
            var fluxSum = 0.0
            var vocalSum = 0.0
            for idx in lo..<hi {
                rmsSum += frameRMSDB[idx]
                fluxSum += frameLowFlux[idx]
                vocalSum += frameVocalScore[idx]
            }
            bucketRMSDB[s] = rmsSum / Float(count)
            bucketLowFlux[s] = fluxSum / Double(count)
            bucketVocal[s] = vocalSum / Double(count)
        }

        var smoothRMS = bucketRMSDB
        var smoothFlux = bucketLowFlux
        for s in 1..<(totalTailSeconds - 1) {
            smoothRMS[s] = bucketRMSDB[s - 1] * 0.25 + bucketRMSDB[s] * 0.50 + bucketRMSDB[s + 1] * 0.25
            smoothFlux[s] = bucketLowFlux[s - 1] * 0.25 + bucketLowFlux[s] * 0.50 + bucketLowFlux[s + 1] * 0.25
        }

        let anchorEnd = max(8, min(totalTailSeconds - 12, Int(Double(totalTailSeconds) * 0.35)))
        let anchorRMSValues = bucketRMSDB[0..<anchorEnd].filter { $0 > -55.0 }.sorted()
        let anchorFluxValues = bucketLowFlux[0..<anchorEnd].sorted()
        guard !anchorRMSValues.isEmpty || headFeatures.bodyRMSDB > -55.0,
              !anchorFluxValues.isEmpty else {
            return .none
        }

        let tailAnchorRMSDB: Float = anchorRMSValues.isEmpty ? -120.0 : anchorRMSValues[anchorRMSValues.count / 2]
        let fluxIdx = min(anchorFluxValues.count - 1, Int(floor(Double(anchorFluxValues.count - 1) * 0.65)))
        let tailAnchorLowFlux = anchorFluxValues[fluxIdx]

        let bodyRMSDB: Float = headFeatures.bodyRMSDB > -55.0
            ? max(Float(headFeatures.bodyRMSDB), tailAnchorRMSDB)
            : tailAnchorRMSDB
        let bodyLowFlux = max(headFeatures.bodyLowFlux, tailAnchorLowFlux)

        var activeEndIdx = totalTailSeconds - 1
        while activeEndIdx > anchorEnd && bucketRMSDB[activeEndIdx] <= -45.0 {
            activeEndIdx -= 1
        }
        let trailingSilenceSecs = (totalTailSeconds - 1) - activeEndIdx

        let fadeSpan = detectBackwardNaturalFadeOutSeconds(
            smoothRMS: smoothRMS,
            activeEndSec: activeEndIdx,
            bodyRMSDB: bodyRMSDB,
            minAllowedStartSec: 2
        )

        var rawRelativeOutroIdx: Int?
        var resolvedFadeOutSeconds = 0.0
        var resolvedKind: DetectedOutroKind = .none

        if fadeSpan >= 3.5 {
            rawRelativeOutroIdx = max(2, activeEndIdx - Int(fadeSpan.rounded()) + 1)
            resolvedFadeOutSeconds = fadeSpan + Double(trailingSilenceSecs)
            resolvedKind = .naturalFadeOut
        } else {
            let hasPunchyBody = bodyLowFlux > 1e-4
            func isBodySecond(_ idx: Int) -> Bool {
                let loud = smoothRMS[idx] >= bodyRMSDB - 5.5
                let punchy = !hasPunchyBody || smoothFlux[idx] >= bodyLowFlux * 0.38
                return loud && punchy
            }

            var lastBodyIdx: Int?
            for s in stride(from: activeEndIdx, through: 4, by: -1) {
                if isBodySecond(s) && isBodySecond(s - 1) && isBodySecond(s - 2) {
                    lastBodyIdx = s
                    break
                }
            }

            if let bodyExit = lastBodyIdx {
                let candStart = bodyExit + 1
                let outroSpan = totalTailSeconds - candStart
                if outroSpan >= 3, candStart <= activeEndIdx {
                    let outroRMSSorted = bucketRMSDB[candStart...activeEndIdx].sorted()
                    let outroFluxSorted = bucketLowFlux[candStart...activeEndIdx].sorted()
                    let medRMS = outroRMSSorted[outroRMSSorted.count / 2]
                    let medFlux = outroFluxSorted[outroFluxSorted.count / 2]

                    let isBeatless = hasPunchyBody
                        && outroSpan >= 4
                        && medFlux <= bodyLowFlux * 0.26
                        && smoothFlux[bodyExit] >= max(medFlux * 2.0, bodyLowFlux * 0.38)
                    let isQuiet = (bodyRMSDB - medRMS) >= 8.0 || medRMS <= -28.0

                    if isBeatless {
                        rawRelativeOutroIdx = candStart
                        resolvedKind = .beatless
                    } else if isQuiet {
                        rawRelativeOutroIdx = candStart
                        resolvedKind = .quiet
                    }
                }
            }

            if rawRelativeOutroIdx == nil, trailingSilenceSecs >= 2 {
                rawRelativeOutroIdx = activeEndIdx + 1
                resolvedKind = .quiet
            }

            // Detect extended low-energy vamp or post-chorus energy cliff in the final ~48s so we mix out early.
            if rawRelativeOutroIdx == nil {
                let searchStart = max(anchorEnd, totalTailSeconds - 48)
                if activeEndIdx - searchStart >= 3 {
                    for s in searchStart...(activeEndIdx - 2) {
                        let tailWindow = s...activeEndIdx
                        let vals = tailWindow.map { Double(bucketRMSDB[$0]) }
                        let mean = vals.reduce(0, +) / Double(vals.count)
                        let variance = vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count)
                        let meanVocal = tailWindow.reduce(0.0) { $0 + bucketVocal[$1] } / Double(tailWindow.count)
                        if tailWindow.count >= 6 {
                            let allDepressedAndInstrumental = tailWindow.allSatisfy {
                                smoothRMS[$0] <= bodyRMSDB - 2.2 && bucketVocal[$0] < 0.30
                            }
                            if allDepressedAndInstrumental, sqrt(variance) <= 1.6 {
                                rawRelativeOutroIdx = s
                                resolvedKind = .boring
                                break
                            }
                        }

                        if tailWindow.count >= 3, s >= 6, meanVocal < 0.32, sqrt(variance) <= 1.8 {
                            let preMeanRMS = (s - 6..<s).reduce(0.0) { $0 + Double(smoothRMS[$1]) } / 6.0
                            let preMeanFlux = (s - 6..<s).reduce(0.0) { $0 + smoothFlux[$1] } / 6.0
                            let postMeanFlux = tailWindow.reduce(0.0) { $0 + smoothFlux[$1] } / Double(tailWindow.count)
                            let fluxDropped = preMeanFlux <= 1e-4 || postMeanFlux <= preMeanFlux * 0.70
                            if preMeanRMS >= Double(bodyRMSDB) - 1.0, mean <= preMeanRMS - 3.0, fluxDropped {
                                rawRelativeOutroIdx = s
                                resolvedKind = .boring
                                break
                            }
                        }
                    }
                }
            }
        }

        let activeTailFrames = min(frameCount, Int((Double(activeEndIdx + 1) * frameRate).rounded()))
        let resolvedTailBPM: Double = if Double(activeTailFrames) / frameRate >= 16.0 {
            {
                let tailTempo = estimateTempo(from: Array(frameAllFlux[0..<activeTailFrames]), frameRate: frameRate)
                return tailTempo.confidence >= 0.35 ? tailTempo.bpm : 0
            }()
        } else {
            0
        }

        guard let relIdx = rawRelativeOutroIdx else {
            return TrackTailFeatures(
                mixOutSeconds: 0,
                naturalFadeOutSeconds: 0,
                outroKind: .none,
                tailBPM: resolvedTailBPM
            )
        }

        let rawAbsMixOut = tailStartTimeSeconds + Double(relIdx)
        let minAllowed = max(20.0, headFeatures.mixInSeconds + 12.0)
        let maxAllowed = max(minAllowed, totalTrackDurationSeconds - 2.0)
        let clampedMixOut = min(maxAllowed, max(minAllowed, rawAbsMixOut))

        return TrackTailFeatures(
            mixOutSeconds: clampedMixOut,
            naturalFadeOutSeconds: resolvedFadeOutSeconds,
            outroKind: resolvedKind,
            tailBPM: resolvedTailBPM
        )
    }

    static func linearRegression(_ values: ArraySlice<Float>) -> (slope: Double, r2: Double) {
        let count = values.count
        guard count >= 2 else { return (0, 0) }
        let n = Double(count)
        let meanX = (n - 1.0) * 0.5
        let meanY = values.reduce(0.0) { $0 + Double($1) } / n

        var sxx = 0.0
        var sxy = 0.0
        var syy = 0.0
        for (offset, val) in values.enumerated() {
            let dx = Double(offset) - meanX
            let dy = Double(val) - meanY
            sxx += dx * dx
            sxy += dx * dy
            syy += dy * dy
        }
        guard sxx > 1e-12 else { return (0, 0) }
        let slope = sxy / sxx
        let r2 = syy > 1e-9 ? (sxy * sxy) / (sxx * syy) : 0
        return (slope, r2)
    }

    static func detectBackwardNaturalFadeOutSeconds(
        smoothRMS: [Float],
        activeEndSec: Int,
        bodyRMSDB: Float,
        minAllowedStartSec: Int
    ) -> Double {
        guard activeEndSec > minAllowedStartSec else { return 0 }
        let maxSpan = min(32, activeEndSec - minAllowedStartSec + 1)
        guard maxSpan >= 4 else { return 0 }

        for span in stride(from: maxSpan, through: 4, by: -1) {
            let startSec = activeEndSec - span + 1
            let slice = smoothRMS[startSec...activeEndSec]
            let startVal = smoothRMS[startSec]
            let endVal = smoothRMS[activeEndSec]

            guard startVal >= bodyRMSDB - 5.5,
                  endVal <= bodyRMSDB - 4.5 else {
                continue
            }

            // Do not absorb a flat pre-fade plateau into the fade start.
            if span >= 7 {
                let leadLen = min(4, max(2, span / 3))
                let (leadSlope, _) = linearRegression(smoothRMS[startSec...(startSec + leadLen)])
                if leadSlope > -0.22 {
                    continue
                }
            }

            let (slope, r2) = linearRegression(slice)
            let netDrop = Double(startVal - endVal)
            let projectedDrop = -slope * Double(span - 1)
            if slope <= -0.32,
               r2 >= 0.72,
               (netDrop >= 3.0 || projectedDrop >= 3.0) {
                return Double(span)
            }
        }
        return 0
    }

    private static func spectralVocalAnalysis(
        magnitudes: [Float],
        rmsDB: Float,
        fullEnergy: Double,
        vocalMinBin: Int,
        vocalMaxBin: Int
    ) -> (score: Double, midRatio: Double) {
        guard rmsDB >= -36.0, vocalMinBin <= vocalMaxBin, fullEnergy > 1e-8 else {
            return (0, 0)
        }
        var vocalEnergy = 0.0
        var vocalMagSum = 0.0
        var vocalMagMax = 0.0
        for bin in vocalMinBin...vocalMaxBin {
            let m = Double(magnitudes[bin])
            vocalEnergy += m * m
            vocalMagSum += m
            if m > vocalMagMax { vocalMagMax = m }
        }
        let vocalRatio = vocalEnergy / fullEnergy
        let vocalMean = vocalMagSum / Double(max(1, vocalMaxBin - vocalMinBin + 1))
        let peakiness = vocalMean > 1e-8 ? min(1.0, (vocalMagMax / vocalMean) / 6.0) : 0
        let score = min(max((vocalRatio * peakiness - 0.18) / 0.55, 0), 1)
        return (score, min(max(vocalRatio, 0), 1))
    }

    private static func percentileSecondBucketFlux(
        _ frameFlux: ArraySlice<Double>,
        frameRate: Double,
        quantile: Double
    ) -> Double {
        guard frameRate > 0, !frameFlux.isEmpty else { return 0 }
        let totalSeconds = Int(floor(Double(frameFlux.count) / frameRate))
        guard totalSeconds >= 1 else {
            return frameFlux.reduce(0, +) / Double(frameFlux.count)
        }
        let base = frameFlux.startIndex
        var buckets = [Double]()
        buckets.reserveCapacity(totalSeconds)
        for s in 0..<totalSeconds {
            let lo = base + min(frameFlux.count, Int(Double(s) * frameRate))
            let hi = base + min(frameFlux.count, Int(Double(s + 1) * frameRate))
            guard hi > lo else { continue }
            let sum = frameFlux[lo..<hi].reduce(0, +)
            buckets.append(sum / Double(hi - lo))
        }
        guard !buckets.isEmpty else { return 0 }
        buckets.sort()
        let idx = min(buckets.count - 1, max(0, Int(floor(Double(buckets.count - 1) * quantile))))
        return buckets[idx]
    }

    static func detectNaturalFadeInSeconds(
        frameRMSDB: [Float],
        frameRate: Double,
        leadingSilenceSeconds: Double
    ) -> Double {
        guard frameRate > 0 else { return 0 }
        let totalSeconds = Int(floor(Double(frameRMSDB.count) / frameRate))
        guard totalSeconds >= 16 else { return 0 }

        var bucketRMSDB = [Float](repeating: -120, count: totalSeconds)
        for s in 0..<totalSeconds {
            let lo = min(frameRMSDB.count, Int(Double(s) * frameRate))
            let hi = min(frameRMSDB.count, Int(Double(s + 1) * frameRate))
            let count = max(1, hi - lo)
            var rmsSum: Float = 0
            for idx in lo..<hi {
                rmsSum += frameRMSDB[idx]
            }
            bucketRMSDB[s] = rmsSum / Float(count)
        }

        let bodyStart = max(12, totalSeconds / 2)
        let bodySorted = Array(bucketRMSDB[bodyStart...]).sorted()
        guard !bodySorted.isEmpty else { return 0 }
        let bodyRMSDB = bodySorted[bodySorted.count / 2]

        let startSec = min(totalSeconds - 1, max(0, Int(floor(leadingSilenceSeconds))))
        guard startSec + 13 < totalSeconds else { return 0 }
        guard bucketRMSDB[startSec] <= bodyRMSDB - 9.0 else { return 0 }

        let maxSearch = min(startSec + 12, totalSeconds - 1)
        guard let reach = ((startSec + 3)...maxSearch).first(where: { bucketRMSDB[$0] >= bodyRMSDB - 3.5 }) else {
            return 0
        }

        let span = reach - startSec
        let totalRise = bucketRMSDB[reach] - bucketRMSDB[startSec]
        guard totalRise >= 6.0, totalRise / Float(span) >= 0.9 else {
            return 0
        }

        var risingSteps = 0
        var maxStep: Float = 0
        for s in startSec..<reach {
            let stepDelta = bucketRMSDB[s + 1] - bucketRMSDB[s]
            if stepDelta < -1.2 {
                return 0
            }
            if stepDelta >= 0.4 {
                risingSteps += 1
            }
            if stepDelta > maxStep {
                maxStep = stepDelta
            }
        }

        guard Double(risingSteps) / Double(span) >= 0.65,
              maxStep <= totalRise * 0.65 else {
            return 0
        }
        return Double(span)
    }

    private static func estimateDownbeatOffset(
        bpm: Double,
        confidence: Double,
        beatOffsetSeconds: Double,
        flux: [Double],
        frameLowFlux: [Double],
        bodyStartFrame: Int,
        frameRate: Double
    ) -> Double {
        guard bpm > 0, confidence >= 0.25, frameRate > 0, flux.count == frameLowFlux.count else {
            return beatOffsetSeconds
        }
        let period = 60.0 / bpm
        let barPeriod = period * 4.0
        let bodyStartTime = Double(bodyStartFrame) / frameRate
        let totalTime = Double(flux.count) / frameRate
        guard totalTime - bodyStartTime >= barPeriod else {
            return beatOffsetSeconds
        }

        var slotScores = [Double](repeating: 0, count: 4)
        for slot in 0..<4 {
            var t = beatOffsetSeconds + Double(slot) * period
            while t < bodyStartTime {
                t += barPeriod
            }
            var slotSum = 0.0
            var count = 0
            while t < totalTime {
                let centerFrame = Int((t * frameRate).rounded())
                let lo = max(bodyStartFrame, centerFrame - 1)
                let hi = min(flux.count - 1, centerFrame + 1)
                var peak = 0.0
                if lo <= hi {
                    for f in lo...hi {
                        peak = max(peak, flux[f] + frameLowFlux[f] * 1.5)
                    }
                }
                slotSum += peak
                count += 1
                t += barPeriod
            }
            slotScores[slot] = count > 0 ? slotSum / Double(count) : 0
        }

        let bestSlot = (0..<4).max { slotScores[$0] < slotScores[$1] } ?? 0
        let rawDownbeat = beatOffsetSeconds + Double(bestSlot) * period
        return ((rawDownbeat.truncatingRemainder(dividingBy: barPeriod)) + barPeriod)
            .truncatingRemainder(dividingBy: barPeriod)
    }

    static func detectMixInSeconds(
        frameRMSDB: [Float],
        frameLowFlux: [Double],
        frameMidBandRatio: [Double]? = nil,
        frameVocalScore: [Double]? = nil,
        frameRate: Double
    ) -> Int {
        guard frameRate > 0 else { return 0 }
        let totalSeconds = Int(floor(Double(frameRMSDB.count) / frameRate))
        guard totalSeconds >= 16 else { return 0 }

        var bucketRMSDB = [Float](repeating: -120, count: totalSeconds)
        var bucketLowFlux = [Double](repeating: 0, count: totalSeconds)
        var bucketMidRatio = [Double](repeating: 0, count: totalSeconds)
        var bucketVocal = [Double](repeating: 0, count: totalSeconds)
        let hasMidRatio = frameMidBandRatio?.count == frameRMSDB.count
        let hasVocalScore = frameVocalScore?.count == frameRMSDB.count

        for s in 0..<totalSeconds {
            let lo = min(frameRMSDB.count, Int(Double(s) * frameRate))
            let hi = min(frameRMSDB.count, Int(Double(s + 1) * frameRate))
            let count = max(1, hi - lo)
            var rmsSum: Float = 0
            var fluxSum = 0.0
            var midSum = 0.0
            var vocalSum = 0.0
            for idx in lo..<hi {
                rmsSum += frameRMSDB[idx]
                fluxSum += frameLowFlux[idx]
                if let frameMidBandRatio, hasMidRatio {
                    midSum += frameMidBandRatio[idx]
                }
                if let frameVocalScore, hasVocalScore {
                    vocalSum += frameVocalScore[idx]
                }
            }
            bucketRMSDB[s] = rmsSum / Float(count)
            bucketLowFlux[s] = fluxSum / Double(count)
            bucketMidRatio[s] = midSum / Double(count)
            bucketVocal[s] = vocalSum / Double(count)
        }

        let bodyStart = max(12, totalSeconds / 2)
        let bodyRMSValues = Array(bucketRMSDB[bodyStart...]).sorted()
        let bodyFluxValues = Array(bucketLowFlux[bodyStart...]).sorted()
        guard !bodyRMSValues.isEmpty, !bodyFluxValues.isEmpty else { return 0 }

        let bodyRMSDB = bodyRMSValues[bodyRMSValues.count / 2]
        let fluxPercentileIdx = min(bodyFluxValues.count - 1, Int(floor(Double(bodyFluxValues.count - 1) * 0.65)))
        let bodyLowFlux = bodyFluxValues[fluxPercentileIdx]

        let scanLimit = min(55, totalSeconds - 8)
        guard scanLimit >= 6 else { return 0 }

        func isBodyLike(_ sec: Int) -> Bool {
            let loudEnough = bucketRMSDB[sec] >= bodyRMSDB - 6.0
            let punchyEnough = bodyLowFlux <= 1e-4 || bucketLowFlux[sec] >= bodyLowFlux * 0.40
            return loudEnough && punchyEnough
        }

        var detectedEntry = 0
        for s in 0...scanLimit {
            if isBodyLike(s) && isBodyLike(s + 1) && isBodyLike(s + 2) {
                detectedEntry = s
                break
            }
        }
        guard detectedEntry >= 6 else { return 0 }

        let introRMSValues = Array(bucketRMSDB[0..<detectedEntry]).sorted()
        let introFluxValues = Array(bucketLowFlux[0..<detectedEntry]).sorted()
        let introRMSDB = introRMSValues[introRMSValues.count / 2]
        let introLowFlux = introFluxValues[introFluxValues.count / 2]
        let nonSilentIntroRMS = introRMSValues.filter { $0 > -55.0 }
        let activePool = nonSilentIntroRMS.isEmpty ? introRMSValues : nonSilentIntroRMS
        let activeIdx = min(activePool.count - 1, Int(floor(Double(activePool.count - 1) * 0.75)))
        let introActiveRMSDB = activePool[activeIdx]
        let introMidValues = Array(bucketMidRatio[0..<detectedEntry]).sorted()
        let introMidRatio = introMidValues[introMidValues.count / 2]

        // Protect Verse 1 openings: never skip over active singing, though trim long dead/ultra-quiet air before Verse 1 starts.
        if hasVocalScore {
            let vocalActiveSeconds = (0..<detectedEntry).filter {
                bucketRMSDB[$0] > -42.0 && bucketVocal[$0] >= 0.28
            }.count
            let introVocalP75Values = Array(bucketVocal[0..<detectedEntry]).sorted()
            let vocalP75Idx = min(introVocalP75Values.count - 1, Int(floor(Double(introVocalP75Values.count - 1) * 0.75)))
            if vocalActiveSeconds >= 3 || introVocalP75Values[vocalP75Idx] >= 0.35 {
                func isAudibleMusicOrVocal(_ sec: Int) -> Bool {
                    let loudMusic = bucketRMSDB[sec] >= bodyRMSDB - 14.0 && bucketRMSDB[sec] > -34.0
                    let activeVocal = bucketRMSDB[sec] > -40.0 && bucketVocal[sec] >= 0.25
                    return loudMusic || activeVocal
                }
                var firstAudibleSec: Int?
                if detectedEntry >= 8 {
                    for s in 0...(detectedEntry - 2) {
                        if isAudibleMusicOrVocal(s) && isAudibleMusicOrVocal(s + 1) {
                            firstAudibleSec = s
                            break
                        }
                    }
                }
                if let musicStart = firstAudibleSec, musicStart >= 8 {
                    let preRMSValues = Array(bucketRMSDB[0..<musicStart]).sorted()
                    let preRMS = preRMSValues[preRMSValues.count / 2]
                    if (bodyRMSDB - preRMS) >= 14.0 || preRMS <= -30.0 {
                        // Step 2s ahead of first sung/audible frame so beat-snapping never clips Verse 1's opening syllable.
                        return max(6, musicStart - 2)
                    }
                }
                return 0
            }
        }

        let isQuietIntro = (bodyRMSDB - introRMSDB) >= 8.0 && (bucketRMSDB[detectedEntry] - introRMSDB) >= 5.0
        // Keep melodic guitar/synth riffs intact when they carry mid-band content near body volume.
        let looksLikeMelodicRiffIntro = hasMidRatio
            && introMidRatio >= 0.25
            && ((bodyRMSDB - introRMSDB) < 8.5 || (bodyRMSDB - introActiveRMSDB) < 7.0)
        let isBeatlessIntro = bodyLowFlux > 1e-4
            && !looksLikeMelodicRiffIntro
            && introLowFlux <= bodyLowFlux * 0.25
            && bucketLowFlux[detectedEntry] >= max(introLowFlux * 2.2, bodyLowFlux * 0.40)

        return (isQuietIntro || isBeatlessIntro) ? detectedEntry : 0
    }

    private static func detectLeadingSilence(monoSamples: [Float], sampleRate: Double) -> Double {
        let windowSamples = max(1, Int((0.05 * sampleRate).rounded()))
        let maxSamples = min(monoSamples.count, Int(10.0 * sampleRate))
        var index = 0
        while index + windowSamples <= maxSamples {
            var rms: Float = 0
            monoSamples.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + index, 1, &rms, vDSP_Length(windowSamples))
            }
            if rms > 1e-6, 20.0 * log10(rms) >= -54.0 {
                return min(Double(index) / sampleRate, 10.0)
            }
            index += windowSamples
        }
        return 0
    }

    private static func estimateTempo(
        from flux: [Double],
        frameRate: Double
    ) -> (bpm: Double, confidence: Double, beatOffsetSeconds: Double) {
        let n = flux.count
        guard n >= 16, frameRate > 0 else { return (0, 0, 0) }

        // Rectify by subtracting local moving average (~0.32s window).
        let halfWin = 7
        var env = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let lo = max(0, i - halfWin)
            let hi = min(n - 1, i + halfWin)
            var sum = 0.0
            for j in lo...hi { sum += flux[j] }
            let mean = sum / Double(hi - lo + 1)
            env[i] = max(0, flux[i] - mean)
        }

        var energy0 = 0.0
        for i in 0..<n { energy0 += env[i] * env[i] }
        let r0 = energy0 / Double(n)
        guard r0 > 1e-9 else { return (0, 0, 0) }

        let minLag = max(2, Int(floor(60.0 * frameRate / 175.0)))
        let maxLag = min(n / 2, Int(ceil(60.0 * frameRate / 65.0)))
        guard minLag < maxLag else { return (0, 0, 0) }

        var rawACF = [Double](repeating: 0, count: maxLag + 2)
        var bestLag = minLag
        var bestWeightedScore = -Double.infinity
        let logCenter = log(120.0)
        let sigma = 0.55

        for lag in minLag...maxLag {
            var dot = 0.0
            let limit = n - lag
            for i in 0..<limit {
                dot += env[i] * env[i + lag]
            }
            let r = dot / Double(limit)
            rawACF[lag] = r

            let candidateBPM = 60.0 * frameRate / Double(lag)
            let z = (log(candidateBPM) - logCenter) / sigma
            let prior = exp(-0.5 * z * z)
            let weighted = r * prior
            if weighted > bestWeightedScore {
                bestWeightedScore = weighted
                bestLag = lag
            }
        }

        // Compute upper neighbor at maxLag + 1 if in bounds so parabolic refinement works cleanly.
        if bestLag == maxLag && maxLag + 1 < n {
            var dot = 0.0
            let limit = n - (maxLag + 1)
            for i in 0..<limit {
                dot += env[i] * env[i + maxLag + 1]
            }
            rawACF[maxLag + 1] = dot / Double(limit)
        }

        var refinedLag = Double(bestLag)
        if bestLag > minLag && bestLag < maxLag {
            let left = rawACF[bestLag - 1]
            let center = rawACF[bestLag]
            let right = rawACF[bestLag + 1]
            let denom = left - 2.0 * center + right
            if denom < -1e-12 {
                let shift = 0.5 * (left - right) / denom
                refinedLag += min(max(shift, -0.5), 0.5)
            }
        }

        let bpm = (60.0 * frameRate) / refinedLag
        let confidence = min(max(rawACF[bestLag] / r0, 0), 1)

        // Fold onset envelope modulo period to estimate beat phase offset.
        let period = max(2, Int(refinedLag.rounded()))
        var phaseBins = [Double](repeating: 0, count: period)
        for i in 0..<n {
            phaseBins[i % period] += env[i]
        }
        var bestPhase = 0
        var bestPhaseValue = -Double.infinity
        for p in 0..<period where phaseBins[p] > bestPhaseValue {
            bestPhaseValue = phaseBins[p]
            bestPhase = p
        }
        let beatOffset = Double(bestPhase) / frameRate
        return (bpm, confidence, beatOffset)
    }

    private static func estimateKey(from chroma: [Double]) -> MusicalKey? {
        guard chroma.count == 12 else { return nil }
        let meanChroma = chroma.reduce(0, +) / 12.0
        var varChroma = 0.0
        for v in chroma {
            let d = v - meanChroma
            varChroma += d * d
        }
        guard varChroma > 1e-9 else { return nil }

        var bestCorrelation = -Double.infinity
        var bestRoot = 0
        var bestIsMinor = false

        for root in 0..<12 {
            let majCorr = pearsonCorrelation(chroma: chroma, meanChroma: meanChroma, varChroma: varChroma, profile: majorProfile, root: root)
            if majCorr > bestCorrelation {
                bestCorrelation = majCorr
                bestRoot = root
                bestIsMinor = false
            }
            let minCorr = pearsonCorrelation(chroma: chroma, meanChroma: meanChroma, varChroma: varChroma, profile: minorProfile, root: root)
            if minCorr > bestCorrelation {
                bestCorrelation = minCorr
                bestRoot = root
                bestIsMinor = true
            }
        }

        guard bestCorrelation > 0 else { return nil }
        return MusicalKey(pitchClass: bestRoot, isMinor: bestIsMinor)
    }

    private static func pearsonCorrelation(
        chroma: [Double],
        meanChroma: Double,
        varChroma: Double,
        profile: [Double],
        root: Int
    ) -> Double {
        let meanProfile = profile.reduce(0, +) / 12.0
        var num = 0.0
        var varProfile = 0.0
        for i in 0..<12 {
            let cDiff = chroma[(root + i) % 12] - meanChroma
            let pDiff = profile[i] - meanProfile
            num += cDiff * pDiff
            varProfile += pDiff * pDiff
        }
        let denom = sqrt(varChroma * varProfile)
        return denom > 1e-12 ? num / denom : 0
    }
}
