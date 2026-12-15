import Accelerate
import AVFAudio
import Foundation
import KanagawaCore

/// Detects a sustained quiet outro tail in the closing window of a track so crossfades start before dead air.
public struct OutroSilenceDetector: Sendable, Equatable {
    public let windowFromEndSeconds: TimeInterval
    public let thresholdDB: Float
    public let resetLoudThresholdDB: Float
    public let minSustainedSeconds: TimeInterval

    public private(set) var detectedOutroStart: TimeInterval?
    private var quietRunStart: TimeInterval?
    private var quietRunDuration: TimeInterval = 0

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
        trackDuration: TimeInterval
    ) {
        guard trackDuration >= 25.0,
              bufferDuration > 0,
              ptsSeconds >= trackDuration - windowFromEndSeconds else {
            return
        }

        if rmsDB <= thresholdDB {
            if quietRunStart == nil {
                quietRunStart = ptsSeconds
            }
            quietRunDuration += bufferDuration
            if quietRunDuration >= minSustainedSeconds, detectedOutroStart == nil {
                detectedOutroStart = quietRunStart
            }
        } else {
            quietRunStart = nil
            quietRunDuration = 0
            if detectedOutroStart != nil, rmsDB >= resetLoudThresholdDB {
                detectedOutroStart = nil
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
        var frameChroma = [Double](repeating: 0, count: frameCount * 12)

        let binHz = sampleRate / Double(fftSize)
        let minBin = max(1, Int(ceil(65.0 / binHz)))
        let maxBin = min(halfN - 1, Int(floor(2000.0 / binHz)))
        let lowMinBin = max(1, Int(ceil(40.0 / binHz)))
        let lowMaxBin = min(halfN - 1, Int(floor(180.0 / binHz)))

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

            if minBin <= maxBin {
                let rowOffset = frameIndex * 12
                for bin in minBin...maxBin {
                    frameChroma[rowOffset + binPitchClasses[bin]] += Double(magnitudes[bin])
                }
            }
        }

        let frameRate = sampleRate / Double(hopSize)
        let rawEntrySecond = detectMixInSeconds(
            frameRMSDB: frameRMSDB,
            frameLowFlux: frameLowFlux,
            frameRate: frameRate
        )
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

        let mixInSeconds: Double
        if rawEntrySecond >= 6 {
            if bpm > 0 && confidence >= 0.25 {
                let period = 60.0 / bpm
                let rawTarget = Double(rawEntrySecond)
                let snapped = beatOffsetSeconds + ((rawTarget - beatOffsetSeconds) / period).rounded() * period
                mixInSeconds = min(55.0, max(6.0, snapped))
            } else {
                mixInSeconds = min(55.0, Double(rawEntrySecond))
            }
        } else {
            mixInSeconds = 0
        }

        return TrackAudioFeatures(
            trackID: trackID,
            bpm: bpm,
            beatConfidence: confidence,
            beatOffsetSeconds: beatOffsetSeconds,
            key: key,
            leadingSilenceSeconds: leadingSilence,
            mixInSeconds: mixInSeconds,
            analyzedDurationSeconds: analyzedDuration
        )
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
