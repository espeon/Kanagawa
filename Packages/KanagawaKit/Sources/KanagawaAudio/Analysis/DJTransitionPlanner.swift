import Foundation
import KanagawaCore

public enum DJTransitionMode: String, Equatable, Sendable {
    case harmonicBeatBlend
    case tempoCutBlend
    case filterSweep
    case echoOut
    case cleanCrossfade
}

public struct DJTransitionPlan: Equatable, Sendable {
    public let mode: DJTransitionMode
    public let durationSeconds: TimeInterval
    public let incomingInitialRate: Float
    public let outgoingTargetRate: Float
    public let useBassSwap: Bool
    public let beatAlignmentDelaySeconds: TimeInterval
    public let incomingStartSeconds: TimeInterval
    public let echoDelayTimeSeconds: TimeInterval
    public let vocalClashDetected: Bool
    public let preserveOutgoingFadeOut: Bool
    public let preserveIncomingFadeIn: Bool
    public let reason: String

    public init(
        mode: DJTransitionMode,
        durationSeconds: TimeInterval,
        incomingInitialRate: Float,
        outgoingTargetRate: Float = 1.0,
        useBassSwap: Bool,
        beatAlignmentDelaySeconds: TimeInterval,
        incomingStartSeconds: TimeInterval = 0,
        echoDelayTimeSeconds: TimeInterval = 0,
        vocalClashDetected: Bool = false,
        preserveOutgoingFadeOut: Bool = false,
        preserveIncomingFadeIn: Bool = false,
        reason: String = ""
    ) {
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.incomingInitialRate = incomingInitialRate
        self.outgoingTargetRate = outgoingTargetRate
        self.useBassSwap = useBassSwap
        self.beatAlignmentDelaySeconds = beatAlignmentDelaySeconds
        self.incomingStartSeconds = incomingStartSeconds
        self.echoDelayTimeSeconds = echoDelayTimeSeconds
        self.vocalClashDetected = vocalClashDetected
        self.preserveOutgoingFadeOut = preserveOutgoingFadeOut
        self.preserveIncomingFadeIn = preserveIncomingFadeIn
        self.reason = reason
    }
}

public struct DJTransitionMixFrame: Equatable, Sendable {
    public let outgoingGain: Float
    public let incomingGain: Float
    public let outgoingLowDb: Float
    public let incomingLowDb: Float
    public let outgoingMidDb: Float
    public let incomingMidDb: Float
    public let outgoingHighPassHz: Float?
    public let incomingLowPassHz: Float?
    public let outgoingDelayWetMix: Float
    public let outgoingRate: Float
}

/// Deterministic DJ mix planner selecting blend duration, tempo rate match, beat alignment, EQ pocket, filters, and echo-out curves.
public enum DJTransitionPlanner {
    public static let minBeatConfidence: Double = 0.25
    public static let maxTempoRatioDelta: Double = 0.06

    public static func bassSwapGains(
        progress: Float,
        mode: DJTransitionMode
    ) -> (outgoingLowDb: Float, incomingLowDb: Float) {
        let p = min(max(progress, 0), 1)
        switch mode {
        case .cleanCrossfade, .filterSweep, .echoOut:
            return (0, 0)
        case .harmonicBeatBlend:
            if p < 0.40 { return (0, -18) }
            if p > 0.65 { return (-18, 0) }
            let u = (p - 0.40) / 0.25
            return (-18.0 * u, -18.0 * (1.0 - u))
        case .tempoCutBlend:
            if p < 0.30 { return (0, -18) }
            if p > 0.55 { return (-18, 0) }
            let u = (p - 0.30) / 0.25
            return (-18.0 * u, -18.0 * (1.0 - u))
        }
    }

    private static func smoothstep(_ t: Float) -> Float {
        let x = min(max(t, 0), 1)
        return x * x * (3.0 - 2.0 * x)
    }

    private static func logLerp(_ a: Float, _ b: Float, t: Float) -> Float {
        a * pow(b / a, min(max(t, 0), 1))
    }

    public static func mixFrame(progress: Float, plan: DJTransitionPlan) -> DJTransitionMixFrame {
        let p = min(max(progress, 0), 1)
        let lows = bassSwapGains(progress: p, mode: plan.mode)
        let angle = p * (.pi / 2.0)
        let outgoingGain: Float = plan.preserveOutgoingFadeOut
            ? (p < 0.70 ? 1.0 : 1.0 - smoothstep((p - 0.70) / 0.30))
            : cos(angle)
        let incomingGain: Float = plan.preserveIncomingFadeIn
            ? smoothstep(p / 0.12)
            : sin(angle)

        switch plan.mode {
        case .harmonicBeatBlend:
            let midDip: Float = plan.vocalClashDetected ? -5.5 : -3.5
            let outMid = midDip * smoothstep((p - 0.35) / 0.40)
            let inMid = -3.5 * (1.0 - smoothstep((p - 0.15) / 0.40))
            let outRate = 1.0 + (plan.outgoingTargetRate - 1.0) * smoothstep(p / 0.45)
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: inMid,
                outgoingHighPassHz: nil,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: 0,
                outgoingRate: outRate
            )

        case .tempoCutBlend:
            let outMid = -2.5 * smoothstep((p - 0.30) / 0.50)
            let outHPF = logLerp(25, 1_100, t: smoothstep((p - 0.25) / 0.75))
            let inLPF = logLerp(2_000, 18_000, t: smoothstep(p / 0.70))
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: 0,
                outgoingRate: 1.0
            )

        case .filterSweep:
            let outHPF = logLerp(25, 1_400, t: smoothstep((p - 0.20) / 0.80))
            let inLPF = logLerp(1_600, 18_000, t: smoothstep(p / 0.75))
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: 0,
                incomingLowDb: 0,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: 0,
                outgoingRate: 1.0
            )

        case .echoOut:
            let wet = 26.0 * smoothstep(p / 0.55) * (1.0 - 0.5 * smoothstep((p - 0.65) / 0.35))
            let outHPF = logLerp(25, 900, t: smoothstep((p - 0.30) / 0.70))
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: 0,
                incomingLowDb: 0,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0
            )

        case .cleanCrossfade:
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: 0,
                incomingLowDb: 0,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: nil,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: 0,
                outgoingRate: 1.0
            )
        }
    }

    public static func plan(
        outgoing: TrackAudioFeatures?,
        incoming: TrackAudioFeatures?,
        outgoingPosition: TimeInterval,
        baseCrossfadeDuration: TimeInterval,
        allowIntroSkip: Bool = false,
        allowCreativeEffects: Bool = false,
        crossfadeMode: CrossfadeMode = .auto,
        outgoingVocalPresence: Double = 0,
        outgoingHasNaturalFadeOut: Bool = false
    ) -> DJTransitionPlan {
        guard baseCrossfadeDuration > 0, crossfadeMode != .off else {
            return DJTransitionPlan(
                mode: .cleanCrossfade,
                durationSeconds: 0,
                incomingInitialRate: 1.0,
                useBassSwap: false,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: 0,
                reason: "crossfade off"
            )
        }

        if crossfadeMode == .timed {
            let secs = min(max(baseCrossfadeDuration, 1.0), 12.0)
            return DJTransitionPlan(
                mode: .cleanCrossfade,
                durationSeconds: secs,
                incomingInitialRate: 1.0,
                useBassSwap: false,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: 0,
                reason: "timed crossfade (\(Int(secs.rounded()))s)"
            )
        }

        let vocalClash = outgoingVocalPresence >= 0.45 && (incoming?.introVocalPresence ?? 0) >= 0.45
        let clashNote = vocalClash ? ", vocal clash avoided" : ""
        let fadeOutNote = outgoingHasNaturalFadeOut ? ", fadeOut=natural" : ""
        func introNote(_ seconds: TimeInterval) -> String {
            seconds >= 0.5 ? ", mix-in @\(Int(seconds.rounded()))s" : ""
        }
        func preserveIn(_ incomingStart: TimeInterval) -> Bool {
            incomingStart == 0 && (incoming?.naturalFadeInSeconds ?? 0) >= 3.0
        }
        func fadeInNote(_ preserve: Bool) -> String {
            guard preserve, let secs = incoming?.naturalFadeInSeconds else { return "" }
            return ", fadeIn=\(Int(secs.rounded()))s"
        }
        func effectiveDuration(_ raw: TimeInterval, preserveIn: Bool) -> TimeInterval {
            guard preserveIn, !vocalClash, let secs = incoming?.naturalFadeInSeconds else {
                return raw
            }
            return min(max(secs, raw), 10.0)
        }

        var cleanFallbackReason = (outgoing == nil || incoming == nil)
            ? "missing track analysis -> clean crossfade"
            : "low beat confidence -> clean crossfade"

        if let outgoing,
           let incoming,
           outgoing.bpm > 0,
           incoming.bpm > 0,
           outgoing.beatConfidence >= minBeatConfidence,
           incoming.beatConfidence >= minBeatConfidence {
            let candidates = [outgoing.bpm, outgoing.bpm * 2.0, outgoing.bpm * 0.5]
            let targetBPM = candidates.min {
                abs($0 / incoming.bpm - 1.0) < abs($1 / incoming.bpm - 1.0)
            } ?? outgoing.bpm
            let ratio = targetBPM / incoming.bpm
            let delta = abs(ratio - 1.0)
            let deltaPct = Int((delta * 100.0).rounded())

            if delta <= maxTempoRatioDelta {
                let harmonicallyCompatible: Bool = if let k1 = outgoing.key, let k2 = incoming.key {
                    MusicalKey.areHarmonicallyCompatible(k1, k2)
                } else {
                    true
                }
                let resolvedMode: DJTransitionMode = harmonicallyCompatible ? .harmonicBeatBlend : .tempoCutBlend
                let incomingStart = resolveIncomingStartSeconds(
                    mode: resolvedMode,
                    outgoing: outgoing,
                    incoming: incoming,
                    allowIntroSkip: allowIntroSkip
                )

                let outgoingTargetRate: Float
                let incomingInitialRate: Float
                let activeTargetBPM: Double
                if resolvedMode == .harmonicBeatBlend, allowCreativeEffects {
                    let rawOut = min(max(1.0 + (1.0 / ratio - 1.0) * 0.35, 0.97), 1.03)
                    outgoingTargetRate = Float(rawOut)
                    incomingInitialRate = Float(min(max(ratio * rawOut, 0.94), 1.06))
                    activeTargetBPM = targetBPM * rawOut
                } else {
                    outgoingTargetRate = 1.0
                    incomingInitialRate = Float(ratio)
                    activeTargetBPM = targetBPM
                }

                let period = 60.0 / activeTargetBPM
                let effectiveInStart = incomingStart > 0 ? incomingStart : incoming.leadingSilenceSeconds

                let barPeriod = period * 4.0
                let rawBarPhase = (outgoingPosition - outgoing.downbeatOffsetSeconds)
                    .truncatingRemainder(dividingBy: barPeriod)
                let normBarPhase = rawBarPhase < 0 ? rawBarPhase + barPeriod : rawBarPhase
                let timeToNextOutBar = (barPeriod - normBarPhase)
                    .truncatingRemainder(dividingBy: barPeriod)
                let inBarPhase = ((incoming.downbeatOffsetSeconds - effectiveInStart)
                    .truncatingRemainder(dividingBy: barPeriod) + barPeriod)
                    .truncatingRemainder(dividingBy: barPeriod)
                var barDelay = (timeToNextOutBar - inBarPhase).truncatingRemainder(dividingBy: barPeriod)
                if barDelay < 0 {
                    barDelay += barPeriod
                }

                let rawPhase = (outgoingPosition - outgoing.beatOffsetSeconds)
                    .truncatingRemainder(dividingBy: period)
                let normPhase = rawPhase < 0 ? rawPhase + period : rawPhase
                let timeToNextOutBeat = (period - normPhase)
                    .truncatingRemainder(dividingBy: period)
                let inPhase = ((incoming.beatOffsetSeconds - effectiveInStart)
                    .truncatingRemainder(dividingBy: period) + period)
                    .truncatingRemainder(dividingBy: period)
                var beatDelay = (timeToNextOutBeat - inPhase).truncatingRemainder(dividingBy: period)
                if beatDelay < 0 {
                    beatDelay += period
                }

                let usedDownbeat = outgoing.beatConfidence >= 0.35 && incoming.beatConfidence >= 0.35 && barDelay <= 1.6
                let delay: TimeInterval = usedDownbeat
                    ? barDelay
                    : min(min(beatDelay, period), 0.65)
                let alignLabel = usedDownbeat ? "bar-aligned" : "beat-aligned"
                let outKeyLabel = outgoing.key?.camelotCode ?? "?"
                let inKeyLabel = incoming.key?.camelotCode ?? "?"
                let keepInFade = preserveIn(incomingStart)

                if resolvedMode == .harmonicBeatBlend {
                    let baseDur = vocalClash
                        ? min(baseCrossfadeDuration, 4.0)
                        : min(max(baseCrossfadeDuration, 8.0), 10.0)
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), keys \(outKeyLabel)->\(inKeyLabel) compatible, \(alignLabel)\(introNote(incomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .harmonicBeatBlend,
                        durationSeconds: duration,
                        incomingInitialRate: incomingInitialRate,
                        outgoingTargetRate: outgoingTargetRate,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: outgoingHasNaturalFadeOut,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                } else {
                    let baseDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : min(baseCrossfadeDuration, 4.5)
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), key clash \(outKeyLabel) vs \(inKeyLabel), \(alignLabel)\(introNote(incomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .tempoCutBlend,
                        durationSeconds: duration,
                        incomingInitialRate: incomingInitialRate,
                        outgoingTargetRate: 1.0,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: outgoingHasNaturalFadeOut,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                }
            }

            if allowCreativeEffects {
                if delta <= 0.14 {
                    let sweepStart = resolveIncomingStartSeconds(
                        mode: .filterSweep,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip
                    )
                    let keepInFade = preserveIn(sweepStart)
                    let baseDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : min(baseCrossfadeDuration, 5.5)
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM delta \(deltaPct)% (6-14%) -> conservative filter sweep\(introNote(sweepStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .filterSweep,
                        durationSeconds: duration,
                        incomingInitialRate: 1.0,
                        useBassSwap: false,
                        beatAlignmentDelaySeconds: 0,
                        incomingStartSeconds: sweepStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: outgoingHasNaturalFadeOut,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                } else if outgoing.beatConfidence >= 0.35 {
                    let echoStart = resolveIncomingStartSeconds(
                        mode: .echoOut,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip
                    )
                    let keepInFade = preserveIn(echoStart)
                    let duration = effectiveDuration(min(baseCrossfadeDuration, 4.5), preserveIn: keepInFade)
                    let eighthNote = (60.0 / outgoing.bpm) * 0.5
                    let echoDelay = min(max(eighthNote, 0.22), 0.45)
                    let reason = "BPM delta \(deltaPct)% (>14%) -> warm 1/8 echo-out (\(Int((echoDelay * 1000).rounded()))ms)\(introNote(echoStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .echoOut,
                        durationSeconds: duration,
                        incomingInitialRate: 1.0,
                        useBassSwap: false,
                        beatAlignmentDelaySeconds: 0,
                        incomingStartSeconds: echoStart,
                        echoDelayTimeSeconds: echoDelay,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: outgoingHasNaturalFadeOut,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                }
            } else {
                cleanFallbackReason = "BPM delta \(deltaPct)% (>6%, creative effects off) -> clean crossfade"
            }
        }

        let cleanIncomingStart = resolveIncomingStartSeconds(
            mode: .cleanCrossfade,
            outgoing: outgoing,
            incoming: incoming,
            allowIntroSkip: allowIntroSkip
        )
        let keepInFade = preserveIn(cleanIncomingStart)
        let baseCleanDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : min(baseCrossfadeDuration, 4.5)
        let cleanDuration = effectiveDuration(baseCleanDur, preserveIn: keepInFade)
        return DJTransitionPlan(
            mode: .cleanCrossfade,
            durationSeconds: cleanDuration,
            incomingInitialRate: 1.0,
            useBassSwap: false,
            beatAlignmentDelaySeconds: 0,
            incomingStartSeconds: cleanIncomingStart,
            vocalClashDetected: vocalClash,
            preserveOutgoingFadeOut: outgoingHasNaturalFadeOut,
            preserveIncomingFadeIn: keepInFade,
            reason: "\(cleanFallbackReason)\(introNote(cleanIncomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
        )
    }

    private static func resolveIncomingStartSeconds(
        mode: DJTransitionMode,
        outgoing: TrackAudioFeatures?,
        incoming: TrackAudioFeatures?,
        allowIntroSkip: Bool
    ) -> TimeInterval {
        guard allowIntroSkip, let incoming, incoming.mixInSeconds >= 6.0 else {
            return 0
        }
        // Less conservative when both decks have confident beat-matched grooves.
        if (mode == .harmonicBeatBlend || mode == .tempoCutBlend),
           (outgoing?.beatConfidence ?? 0) >= 0.35,
           incoming.beatConfidence >= 0.35 {
            return min(incoming.mixInSeconds, 55.0)
        }
        // Moderately conservative for clean blends into a strong groove after a longer mismatched intro.
        if incoming.beatConfidence >= 0.45, incoming.mixInSeconds >= 10.0 {
            return min(incoming.mixInSeconds, 45.0)
        }
        // Conservative on ambient / free-time / low-beat-confidence transitions so organic intros stay intact.
        return 0
    }

    /// Computes effective crossfade duration, disabling crossfade when disabled or for gapless same-album transitions.
    public static func effectiveCrossfadeDuration(
        mode: CrossfadeMode,
        configuredDuration: TimeInterval,
        skipSameAlbum: Bool,
        isDJModeActive: Bool,
        currentTrack: Track?,
        nextTrack: Track?
    ) -> TimeInterval {
        if !isDJModeActive && mode == .off {
            return 0
        }
        if !isDJModeActive && skipSameAlbum && Track.isSameAlbum(currentTrack, nextTrack) {
            return 0
        }
        return min(max(configuredDuration, 1.0), 12.0)
    }

    public static func effectiveCrossfadeDuration(
        crossfadeEnabled: Bool,
        configuredDuration: TimeInterval,
        skipSameAlbum: Bool,
        isDJModeActive: Bool,
        currentTrack: Track?,
        nextTrack: Track?
    ) -> TimeInterval {
        effectiveCrossfadeDuration(
            mode: crossfadeEnabled ? .auto : .off,
            configuredDuration: configuredDuration,
            skipSameAlbum: skipSameAlbum,
            isDJModeActive: isDJModeActive,
            currentTrack: currentTrack,
            nextTrack: nextTrack
        )
    }

    /// Compatibility score used to greedily order a small upcoming set for smoother tempo and harmonic flow.
    public static func transitionScore(
        from outgoing: TrackAudioFeatures,
        to incoming: TrackAudioFeatures
    ) -> Double {
        var score = 0.0
        if outgoing.bpm > 0,
           incoming.bpm > 0,
           outgoing.beatConfidence >= minBeatConfidence,
           incoming.beatConfidence >= minBeatConfidence {
            let candidates = [outgoing.bpm, outgoing.bpm * 2.0, outgoing.bpm * 0.5]
            let targetBPM = candidates.min {
                abs($0 / incoming.bpm - 1.0) < abs($1 / incoming.bpm - 1.0)
            } ?? outgoing.bpm
            let delta = abs(targetBPM / incoming.bpm - 1.0)
            if delta <= maxTempoRatioDelta {
                score += 60.0 * (1.0 - delta / maxTempoRatioDelta)
            } else if delta <= 0.12 {
                score += 15.0 * (1.0 - (delta - maxTempoRatioDelta) / 0.06)
            } else {
                score -= min(30.0, delta * 80.0)
            }
        }

        if let outKey = outgoing.key, let inKey = incoming.key {
            score += MusicalKey.areHarmonicallyCompatible(outKey, inKey) ? 40.0 : -20.0
        }

        // Smooth energy pacing: penalize sharp energy drops/spikes, gently reward modest upward lift.
        let energyDelta = incoming.energy - outgoing.energy
        score -= abs(energyDelta) * 25.0
        if energyDelta >= 0 && energyDelta <= 0.20 {
            score += 5.0
        }
        return score
    }

    /// Greedily orders tracks by tempo/Camelot compatibility; preserves the opener when `anchor == nil`.
    public static func orderHarmonically(
        tracks: [Track],
        anchor: TrackAudioFeatures?,
        featuresByID: [String: TrackAudioFeatures]
    ) -> [Track] {
        guard tracks.count > 1 else { return tracks }

        var result: [Track] = []
        var remaining = tracks
        var currentAnchor = anchor

        if currentAnchor == nil {
            let opener = remaining.removeFirst()
            result.append(opener)
            guard let openerFeatures = featuresByID[opener.id] else {
                return tracks
            }
            currentAnchor = openerFeatures
        }

        while let activeAnchor = currentAnchor, !remaining.isEmpty {
            var bestIndex: Int?
            var bestScore = -Double.infinity
            for (index, candidate) in remaining.enumerated() {
                guard let candidateFeatures = featuresByID[candidate.id] else { continue }
                let score = transitionScore(from: activeAnchor, to: candidateFeatures)
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }
            guard let pickedIndex = bestIndex else { break }
            let picked = remaining.remove(at: pickedIndex)
            result.append(picked)
            currentAnchor = featuresByID[picked.id]
        }

        result.append(contentsOf: remaining)
        return result
    }
}
