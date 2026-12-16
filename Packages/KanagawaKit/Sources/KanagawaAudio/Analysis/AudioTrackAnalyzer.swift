import Accelerate
import AVFAudio
import Foundation
import KanagawaCore

/// Detects quiet fade-outs, slope fade-outs, and beatless drum exits in the closing window of a track so crossfades avoid dead air or double-fading.
public struct OutroSilenceDetector: Sendable, Equatable {
    private struct RMSSecondBucket: Equatable, Sendable {
        let sec: Int
        var sum: Float
        var count: Int
        var average: Float { count > 0 ? sum / Float(count) : -120 }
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

    private var bodyWeightedRMSSum: Double = 0
    private var bodyRMSWeightSeconds: Double = 0
    private var bodyEMARMSDB: Double = -18.0
    private var bodyWeightedPulseSum: Double = 0
    private var bodyPulseWeightSeconds: Double = 0
    private var bodyEMALowBandPulse: Double = 0
    private var closingRMSBuckets: [RMSSecondBucket] = []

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
        lowBandPulse: Float? = nil
    ) {
        guard trackDuration >= 25.0, bufferDuration > 0 else {
            return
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
            if detectedOutroKind == .naturalFadeOut, rmsDB >= bodyRMS - 2.5 {
                detectedOutroStart = nil
                detectedOutroKind = .none
                closingRMSBuckets.removeAll()
            }

            let bucketSec = Int(floor(ptsSeconds))
            if let lastIdx = closingRMSBuckets.indices.last, closingRMSBuckets[lastIdx].sec == bucketSec {
                closingRMSBuckets[lastIdx].sum += rmsDB
                closingRMSBuckets[lastIdx].count += 1
            } else {
                closingRMSBuckets.append(RMSSecondBucket(sec: bucketSec, sum: rmsDB, count: 1))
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
        guard meanBin > 1e-6, (maxBin / meanBin) >= 1.35 else {
            return nil
        }
        return (Double(bestBin) + 0.5) / Double(binCount) * period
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

    public static func isSilentBuffer(_ buffer: AVAudioPCMBuffer, thresholdDB: Float = -45.0) -> Bool {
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
            var vocalEnergy: Double = 0
            var vocalMagSum: Double = 0
            var vocalMagMax: Double = 0
            if rmsDB >= -36.0, vocalMinBin <= vocalMaxBin, fullEnergy > 1e-8 {
                for bin in vocalMinBin...vocalMaxBin {
                    let m = Double(magnitudes[bin])
                    vocalEnergy += m * m
                    vocalMagSum += m
                    if m > vocalMagMax { vocalMagMax = m }
                }
                let vocalRatio = vocalEnergy / fullEnergy
                let vocalMean = vocalMagSum / Double(max(1, vocalMaxBin - vocalMinBin + 1))
                let peakiness = vocalMean > 1e-8 ? min(1.0, (vocalMagMax / vocalMean) / 6.0) : 0
                frameVocalScore.append(min(max((vocalRatio * peakiness - 0.08) / 0.45, 0), 1))
            } else {
                frameVocalScore.append(0)
            }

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
            bodyLowFlux: bodyLowFlux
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
        var frameLowFlux = [Double]()
        frameLowFlux.reserveCapacity(frameCount)

        for frameIndex in 0..<frameCount {
            let start = frameIndex * hopSize
            var frameRMS: Float = 0
            tailMonoSamples.withUnsafeBufferPointer { samplePtr in
                let base = samplePtr.baseAddress! + start
                vDSP_rmsqv(base, 1, &frameRMS, vDSP_Length(fftSize))
                vDSP_vmul(base, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            frameRMSDB.append(frameRMS > 1e-6 ? 20.0 * log10(frameRMS) : -120.0)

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

            var lowBandFlux = 0.0
            if frameIndex > 0 {
                for k in lowMinBin...max(lowMinBin, lowMaxBin) {
                    let diff = magnitudes[k] - prevMagnitudes[k]
                    if diff > 0 { lowBandFlux += Double(diff) }
                    prevMagnitudes[k] = magnitudes[k]
                }
            } else {
                for k in lowMinBin...max(lowMinBin, lowMaxBin) {
                    prevMagnitudes[k] = magnitudes[k]
                }
            }
            frameLowFlux.append(lowBandFlux)
        }

        var bucketRMSDB = [Float](repeating: -120, count: totalTailSeconds)
        var bucketLowFlux = [Double](repeating: 0, count: totalTailSeconds)
        for s in 0..<totalTailSeconds {
            let lo = min(frameCount, Int(Double(s) * frameRate))
            let hi = min(frameCount, Int(Double(s + 1) * frameRate))
            let count = max(1, hi - lo)
            var rmsSum: Float = 0
            var fluxSum = 0.0
            for idx in lo..<hi {
                rmsSum += frameRMSDB[idx]
                fluxSum += frameLowFlux[idx]
            }
            bucketRMSDB[s] = rmsSum / Float(count)
            bucketLowFlux[s] = fluxSum / Double(count)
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
        }

        guard let relIdx = rawRelativeOutroIdx else {
            return .none
        }

        let rawAbsMixOut = tailStartTimeSeconds + Double(relIdx)
        let minAllowed = max(20.0, headFeatures.mixInSeconds + 12.0)
        let maxAllowed = max(minAllowed, totalTrackDurationSeconds - 2.0)
        let clampedMixOut = min(maxAllowed, max(minAllowed, rawAbsMixOut))

        return TrackTailFeatures(
            mixOutSeconds: clampedMixOut,
            naturalFadeOutSeconds: resolvedFadeOutSeconds,
            outroKind: resolvedKind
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
        frameRate: Double
    ) -> Int {
        guard frameRate > 0 else { return 0 }
        let totalSeconds = Int(floor(Double(frameRMSDB.count) / frameRate))
        guard totalSeconds >= 16 else { return 0 }

        var bucketRMSDB = [Float](repeating: -120, count: totalSeconds)
        var bucketLowFlux = [Double](repeating: 0, count: totalSeconds)

        for s in 0..<totalSeconds {
            let lo = min(frameRMSDB.count, Int(Double(s) * frameRate))
            let hi = min(frameRMSDB.count, Int(Double(s + 1) * frameRate))
            let count = max(1, hi - lo)
            var rmsSum: Float = 0
            var fluxSum = 0.0
            for idx in lo..<hi {
                rmsSum += frameRMSDB[idx]
                fluxSum += frameLowFlux[idx]
            }
            bucketRMSDB[s] = rmsSum / Float(count)
            bucketLowFlux[s] = fluxSum / Double(count)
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

        let isQuietIntro = (bodyRMSDB - introRMSDB) >= 8.0 && (bucketRMSDB[detectedEntry] - introRMSDB) >= 5.0
        let isBeatlessIntro = bodyLowFlux > 1e-4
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
            if rms > 1e-6, 20.0 * log10(rms) >= -45.0 {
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
