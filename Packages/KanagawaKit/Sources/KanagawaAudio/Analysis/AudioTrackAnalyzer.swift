import Accelerate
import AVFAudio
import Foundation
import KanagawaCore

public enum DetectedOutroKind: String, Equatable, Sendable {
    case none
    case quiet
    case beatless
    case naturalFadeOut
}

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
    private var bodyLowBandPulse: Float = 0
    private var bodyPulseSamples: Int = 0
    private var bodyRMSDB: Float = -18.0
    private var bodyRMSSamples: Int = 0
    private var closingRMSBuckets: [RMSSecondBucket] = []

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

        // Accumulate baseline body loudness and kick pulse from the steady mid-body of longer tracks.
        if trackDuration >= 40.0,
           ptsSeconds >= 15.0,
           ptsSeconds < trackDuration - 32.0 {
            if bodyRMSSamples == 0 {
                bodyRMSDB = rmsDB
            } else {
                bodyRMSDB = bodyRMSDB * 0.92 + rmsDB * 0.08
            }
            bodyRMSSamples += 1

            if let pulse = lowBandPulse {
                if bodyPulseSamples == 0 {
                    bodyLowBandPulse = pulse
                } else {
                    bodyLowBandPulse = bodyLowBandPulse * 0.92 + pulse * 0.08
                }
                bodyPulseSamples += 1
            }
        }

        // Slope-based natural fade-out detection in the closing 26s.
        if trackDuration >= 40.0,
           ptsSeconds >= trackDuration - 26.0,
           bodyRMSSamples >= 10 {
            if detectedOutroKind == .naturalFadeOut, rmsDB >= bodyRMSDB - 2.5 {
                detectedOutroStart = nil
                detectedOutroKind = .none
                closingRMSBuckets.removeAll()
            }

            let bucketSec = Int(floor(ptsSeconds))
            if let lastIdx = closingRMSBuckets.indices.last, closingRMSBuckets[lastIdx].sec == bucketSec {
                closingRMSBuckets[lastIdx].sum += rmsDB
                closingRMSBuckets[lastIdx].count += 1
            } else {
                if closingRMSBuckets.count >= 3, detectedOutroStart == nil {
                    let tail = closingRMSBuckets.suffix(3)
                    let i0 = tail.startIndex
                    let i1 = tail.index(after: i0)
                    let i2 = tail.index(after: i1)
                    let b0 = tail[i0]
                    let b1 = tail[i1]
                    let b2 = tail[i2]
                    if b1.sec == b0.sec + 1,
                       b2.sec == b1.sec + 1,
                       b0.average <= bodyRMSDB - 3.5,
                       b1.average <= b0.average - 0.8,
                       b2.average <= b1.average - 0.8,
                       (b0.average - b2.average) >= 2.4 {
                        detectedOutroStart = Double(b0.sec)
                        detectedOutroKind = .naturalFadeOut
                    }
                }
                closingRMSBuckets.append(RMSSecondBucket(sec: bucketSec, sum: rmsDB, count: 1))
                if closingRMSBuckets.count > 6 {
                    closingRMSBuckets.removeFirst(closingRMSBuckets.count - 6)
                }
            }
        }

        // Check beatless outro (drums dropping out) in the closing 28s.
        if trackDuration >= 45.0,
           ptsSeconds >= trackDuration - 28.0,
           let pulse = lowBandPulse,
           bodyPulseSamples >= 10,
           bodyLowBandPulse > 0.008 {
            if pulse <= bodyLowBandPulse * 0.22 {
                if beatlessRunStart == nil {
                    beatlessRunStart = ptsSeconds
                }
                beatlessRunDuration += bufferDuration
                if beatlessRunDuration >= 2.5, detectedOutroStart == nil {
                    detectedOutroStart = beatlessRunStart
                    detectedOutroKind = .beatless
                }
            } else {
                beatlessRunStart = nil
                beatlessRunDuration = 0
                if detectedOutroKind == .beatless,
                   pulse >= bodyLowBandPulse * 0.50,
                   quietRunDuration == 0 {
                    detectedOutroStart = nil
                    detectedOutroKind = .none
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
            quietRunStart = nil
            quietRunDuration = 0
            if detectedOutroKind == .quiet, rmsDB >= resetLoudThresholdDB, beatlessRunDuration == 0 {
                detectedOutroStart = nil
                detectedOutroKind = .none
            }
        }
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
            naturalFadeInSeconds: naturalFadeInSeconds
        )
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
