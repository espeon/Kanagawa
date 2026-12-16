import Foundation
import KanagawaCore

public enum DJTransitionMode: String, Equatable, Sendable {
    case harmonicBeatBlend
    case basslineTeaseBlend
    case tempoCutBlend
    case filterSweep
    case tensionLift
    case echoOut
    case dubDropCut
    case vinylBrakeCut
    case smashCutOnTheOne
    case cleanTailSegue
    case cleanCrossfade
}

public struct DJTransitionPlan: Equatable, Sendable {
    public let mode: DJTransitionMode
    public let durationSeconds: TimeInterval
    public let incomingInitialRate: Float
    public let outgoingTargetRate: Float
    public let incomingInitialPitchCents: Float
    public let outgoingTargetPitchCents: Float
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
        incomingInitialPitchCents: Float = 0,
        outgoingTargetPitchCents: Float = 0,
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
        self.incomingInitialPitchCents = incomingInitialPitchCents
        self.outgoingTargetPitchCents = outgoingTargetPitchCents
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
    public let outgoingPitchCents: Float
    public let incomingPitchCents: Float

    public init(
        outgoingGain: Float,
        incomingGain: Float,
        outgoingLowDb: Float,
        incomingLowDb: Float,
        outgoingMidDb: Float,
        incomingMidDb: Float,
        outgoingHighPassHz: Float?,
        incomingLowPassHz: Float?,
        outgoingDelayWetMix: Float,
        outgoingRate: Float,
        outgoingPitchCents: Float = 0,
        incomingPitchCents: Float = 0
    ) {
        self.outgoingGain = outgoingGain
        self.incomingGain = incomingGain
        self.outgoingLowDb = outgoingLowDb
        self.incomingLowDb = incomingLowDb
        self.outgoingMidDb = outgoingMidDb
        self.incomingMidDb = incomingMidDb
        self.outgoingHighPassHz = outgoingHighPassHz
        self.incomingLowPassHz = incomingLowPassHz
        self.outgoingDelayWetMix = outgoingDelayWetMix
        self.outgoingRate = outgoingRate
        self.outgoingPitchCents = outgoingPitchCents
        self.incomingPitchCents = incomingPitchCents
    }
}

/// Deterministic DJ mix planner selecting blend duration, tempo rate match, key bend, beat alignment, EQ pocket, filters, and echo-out curves.
public enum DJTransitionPlanner {
    public static let minBeatConfidence: Double = 0.25
    public static let maxTempoRatioDelta: Double = 0.06
    public static let maxAdventurousTempoRatioDelta: Double = 0.125

    public static func bassSwapGains(
        progress: Float,
        mode: DJTransitionMode
    ) -> (outgoingLowDb: Float, incomingLowDb: Float) {
        let p = min(max(progress, 0), 1)
        switch mode {
        case .cleanCrossfade:
            let inLow = -12.0 * (1.0 - smoothstep(p / 0.45))
            return (0, inLow)
        case .filterSweep, .echoOut, .dubDropCut:
            let inLow = -15.0 * (1.0 - smoothstep((p - 0.25) / 0.30))
            return (0, inLow)
        case .tensionLift:
            let inLow = -18.0 * (1.0 - smoothstep((p - 0.58) / 0.08))
            return (0, inLow)
        case .vinylBrakeCut:
            let inLow = -24.0 * (1.0 - smoothstep((p - 0.50) / 0.12))
            return (0, inLow)
        case .smashCutOnTheOne:
            if p < 0.48 { return (0, -24) }
            return (-24, 0)
        case .cleanTailSegue:
            let outLow = -18.0 * smoothstep(p / 0.45)
            return (outLow, 0.0)
        case .harmonicBeatBlend:
            if p < 0.46 { return (0, -20) }
            if p > 0.54 { return (-20, 0) }
            let u = smoothstep((p - 0.46) / 0.08)
            return (-20.0 * u, -20.0 * (1.0 - u))
        case .basslineTeaseBlend:
            if p < 0.60 { return (0, -22) }
            if p > 0.66 { return (-22, 0) }
            let u = smoothstep((p - 0.60) / 0.06)
            return (-22.0 * u, -22.0 * (1.0 - u))
        case .tempoCutBlend:
            if p < 0.34 { return (0, -20) }
            if p > 0.44 { return (-20, 0) }
            let u = smoothstep((p - 0.34) / 0.10)
            return (-20.0 * u, -20.0 * (1.0 - u))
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
        let holdOutgoingFade = plan.preserveOutgoingFadeOut
            && !plan.vocalClashDetected
            && plan.mode != .tempoCutBlend
            && plan.mode != .cleanTailSegue
        let outgoingGain: Float = holdOutgoingFade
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
            let outPitch = plan.outgoingTargetPitchCents * smoothstep((p - 0.25) / 0.45)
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
                outgoingRate: outRate,
                outgoingPitchCents: outPitch,
                incomingPitchCents: plan.incomingInitialPitchCents
            )

        case .basslineTeaseBlend:
            let teaseInGain = plan.preserveIncomingFadeIn
                ? incomingGain
                : (0.78 * smoothstep(p / 0.22) + 0.22 * smoothstep((p - 0.58) / 0.12))
            let teaseOutGain = plan.preserveOutgoingFadeOut
                ? outgoingGain
                : (p < 0.58 ? 1.0 - 0.15 * smoothstep(p / 0.58) : 0.85 * (1.0 - smoothstep((p - 0.58) / 0.42)))
            let outMid = -4.0 * smoothstep((p - 0.45) / 0.35)
            let inMid = -2.5 * (1.0 - smoothstep((p - 0.10) / 0.35))
            let outRate = 1.0 + (plan.outgoingTargetRate - 1.0) * smoothstep(p / 0.40)
            let outPitch = plan.outgoingTargetPitchCents * smoothstep((p - 0.25) / 0.45)
            return DJTransitionMixFrame(
                outgoingGain: teaseOutGain,
                incomingGain: teaseInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: inMid,
                outgoingHighPassHz: p > 0.60 ? logLerp(25, 420, t: smoothstep((p - 0.60) / 0.40)) : nil,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: 0,
                outgoingRate: outRate,
                outgoingPitchCents: outPitch,
                incomingPitchCents: plan.incomingInitialPitchCents
            )

        case .tempoCutBlend:
            // When unlocked on tight BPM pairs (>=6.5s), ride 4 full bars with punchy incoming entry & brighter LPF so quiet intros don't vanish.
            let isExtendedPhraseCut = plan.durationSeconds >= 6.5
            let cutOutGain: Float = if plan.preserveOutgoingFadeOut || !isExtendedPhraseCut {
                outgoingGain
            } else if p < 0.35 {
                1.0
            } else {
                1.0 - smoothstep((p - 0.35) / 0.65)
            }
            let cutInGain: Float = if plan.preserveIncomingFadeIn || !isExtendedPhraseCut {
                incomingGain
            } else {
                smoothstep(p / 0.35)
            }
            let outMid = -2.5 * smoothstep((p - 0.30) / 0.50)
            let outHPF = logLerp(25, isExtendedPhraseCut ? 1_300 : 1_100, t: smoothstep((p - 0.18) / 0.80))
            let inLPFStart: Float = isExtendedPhraseCut ? 5_500 : 4_200
            let inLPF = logLerp(inLPFStart, 18_000, t: smoothstep(p / (isExtendedPhraseCut ? 0.40 : 0.60)))
            return DJTransitionMixFrame(
                outgoingGain: cutOutGain,
                incomingGain: cutInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: 0,
                outgoingRate: 1.0,
                incomingPitchCents: plan.incomingInitialPitchCents
            )

        case .filterSweep:
            let outHPF = logLerp(25, 1_400, t: smoothstep((p - 0.10) / 0.85))
            let inLPF = logLerp(1_600, 18_000, t: smoothstep(p / 0.75))
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: 0,
                outgoingRate: 1.0
            )

        case .tensionLift:
            let outHPF = logLerp(25, 1_100, t: smoothstep((p - 0.15) / 0.65))
            let inLPF = logLerp(900, 18_000, t: smoothstep(p / 0.65))
            let wet = 20.0 * smoothstep(p / 0.50) * (1.0 - smoothstep((p - 0.65) / 0.35))
            let outMid = -2.5 * smoothstep((p - 0.35) / 0.45)
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0
            )

        case .echoOut:
            let wet = 26.0 * smoothstep(p / 0.55) * (1.0 - 0.5 * smoothstep((p - 0.65) / 0.35))
            let outHPF = logLerp(25, 900, t: smoothstep((p - 0.20) / 0.75))
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0
            )

        case .dubDropCut:
            let dubOutGain = plan.preserveOutgoingFadeOut
                ? min(outgoingGain, 1.0 - smoothstep((p - 0.45) / 0.22))
                : (1.0 - smoothstep((p - 0.42) / 0.22))
            let dubInGain = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - 0.50) / 0.12)
            let wet = 38.0 * smoothstep(p / 0.45) * (1.0 - smoothstep((p - 0.72) / 0.28))
            let outHPF = logLerp(25, 1_400, t: smoothstep((p - 0.12) / 0.50))
            return DJTransitionMixFrame(
                outgoingGain: dubOutGain,
                incomingGain: dubInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: p < 0.50 ? -24.0 : 0.0,
                outgoingMidDb: -3.0 * smoothstep((p - 0.25) / 0.35),
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0
            )

        case .vinylBrakeCut:
            let brakeU = smoothstep((p - 0.42) / 0.18)
            let brakeOutGain = plan.preserveOutgoingFadeOut
                ? min(outgoingGain, 1.0 - smoothstep((p - 0.44) / 0.14))
                : (1.0 - smoothstep((p - 0.42) / 0.15))
            let brakeInGain = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - 0.52) / 0.10)
            let wet = 30.0 * smoothstep((p - 0.35) / 0.25) * (1.0 - smoothstep((p - 0.72) / 0.28))
            let outHPF = logLerp(25, 950, t: smoothstep((p - 0.30) / 0.45))
            return DJTransitionMixFrame(
                outgoingGain: brakeOutGain,
                incomingGain: brakeInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: -2.5 * brakeU,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0 - 0.45 * brakeU,
                outgoingPitchCents: -950.0 * brakeU
            )

        case .smashCutOnTheOne:
            // Keep outgoing full into an echo/HPF wash, then drop incoming at unity dead on beat 1 (no gentle sin ramp).
            let smashOutGain: Float = p < 0.48
                ? 1.0
                : 1.0 - smoothstep((p - 0.48) / 0.12)
            let smashInGain: Float = p < 0.46
                ? 0.0
                : smoothstep((p - 0.46) / 0.03)
            let wet = 36.0 * smoothstep(p / 0.45) * (1.0 - smoothstep((p - 0.60) / 0.38))
            let outHPF = logLerp(25, 780, t: smoothstep((p - 0.12) / 0.40))
            return DJTransitionMixFrame(
                outgoingGain: smashOutGain,
                incomingGain: smashInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: -2.0 * smoothstep((p - 0.28) / 0.25),
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingRate: 1.0
            )

        case .cleanTailSegue:
            // Tail-end radio segue: clear outgoing warmth & gain cleanly with zero incoming LPF so exposed vocals enter in open air.
            let segueOutGain: Float = 1.0 - smoothstep(p / 0.58)
            let segueInGain: Float = plan.preserveIncomingFadeIn
                ? smoothstep(p / 0.12)
                : smoothstep((p - 0.16) / 0.28)
            let outHPF = logLerp(25, 750, t: smoothstep(p / 0.65))
            let wet: Float = plan.echoDelayTimeSeconds > 0
                ? 16.0 * smoothstep(p / 0.35) * (1.0 - smoothstep((p - 0.50) / 0.48))
                : 0
            return DJTransitionMixFrame(
                outgoingGain: segueOutGain,
                incomingGain: segueInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: 0,
                outgoingMidDb: -3.5 * smoothstep(p / 0.40),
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
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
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
        outgoingHasNaturalFadeOut: Bool = false,
        outgoingOutroKind: DetectedOutroKind = .none,
        liveOutgoingBeatOffsetSeconds: Double? = nil,
        aggression: Double = 0.70
    ) -> DJTransitionPlan {
        let a = min(max(aggression, 0.0), 1.0)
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

        let effectiveFadeOut = outgoingHasNaturalFadeOut || outgoingOutroKind == .naturalFadeOut
        let isDriftingBand = (outgoing?.tempoDriftBPM ?? 0) > 1.0 || (incoming?.tempoDriftBPM ?? 0) >= 1.2
        // Use strictly live tail outgoingVocalPresence (never outgoing.introVocalPresence).
        let vocalClash = outgoingVocalPresence >= 0.45 && (incoming?.introVocalPresence ?? 0) >= 0.45
        let rawHarmonicallyCompatible: Bool = if let k1 = outgoing?.key, let k2 = incoming?.key {
            MusicalKey.areHarmonicallyCompatible(k1, k2)
        } else {
            true
        }
        let allowOutgoingFadeHold = effectiveFadeOut && rawHarmonicallyCompatible && !vocalClash
        let clashNote = vocalClash ? ", vocal clash avoided" : ""
        let fadeOutNote = allowOutgoingFadeHold ? ", fadeOut=natural" : ""
        let driftNote = isDriftingBand ? ", live-tempo cap" : ""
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
        func buildExposedVocalSeguePlan(candidateStart: TimeInterval, keysCompatible: Bool) -> DJTransitionPlan? {
            guard let outgoing,
                  let incoming,
                  incoming.introVocalPresence >= 0.75,
                  candidateStart < 1.0,
                  (!keysCompatible || (outgoing.energy - incoming.energy) >= 0.22) else {
                return nil
            }
            let keepInFade = preserveIn(candidateStart)
            let duration = effectiveDuration(min(max(baseCrossfadeDuration * 0.45, 2.2), 3.4), preserveIn: keepInFade)
            let eighthNote: TimeInterval = (allowCreativeEffects && outgoing.bpm > 0)
                ? octaveFoldDelay((60.0 / outgoing.bpm) * 0.5, min: 0.21, max: 0.46)
                : 0
            let triggerTag = !keysCompatible ? "key clash + exposed vocal" : "energy drop + exposed vocal"
            return DJTransitionPlan(
                mode: .cleanTailSegue,
                durationSeconds: duration,
                incomingInitialRate: 1.0,
                outgoingTargetRate: 1.0,
                useBassSwap: false,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: candidateStart,
                echoDelayTimeSeconds: eighthNote,
                vocalClashDetected: vocalClash,
                preserveOutgoingFadeOut: false,
                preserveIncomingFadeIn: keepInFade,
                reason: "\(triggerTag) -> clean tail segue\(introNote(candidateStart))\(fadeInNote(keepInFade))\(clashNote)"
            )
        }
        func buildTensionLiftPlan() -> DJTransitionPlan? {
            guard allowCreativeEffects,
                  !vocalClash,
                  !effectiveFadeOut,
                  let incoming,
                  incoming.beatConfidence >= 0.40,
                  (incoming.energy - (outgoing?.energy ?? 0.5)) >= 0.12 else {
                return nil
            }
            let liftStart = resolveIncomingStartSeconds(
                mode: .tensionLift,
                outgoing: outgoing,
                incoming: incoming,
                allowIntroSkip: allowIntroSkip
            )
            let keepInFade = preserveIn(liftStart)
            let duration = effectiveDuration(min(max(baseCrossfadeDuration, 5.5), 7.5), preserveIn: keepInFade)
            let quarterNote = incoming.bpm > 0 ? (60.0 / incoming.bpm) : 0.45
            let echoDelay = octaveFoldDelay(quarterNote, min: 0.25, max: 0.55)
            return DJTransitionPlan(
                mode: .tensionLift,
                durationSeconds: duration,
                incomingInitialRate: 1.0,
                useBassSwap: true,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: liftStart,
                echoDelayTimeSeconds: echoDelay,
                vocalClashDetected: vocalClash,
                preserveOutgoingFadeOut: false,
                preserveIncomingFadeIn: keepInFade,
                reason: "ambient/boring-end lift -> tension lift\(introNote(liftStart))\(fadeInNote(keepInFade))"
            )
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
            let tempoBridgeLimit = allowCreativeEffects
                && outgoing.beatConfidence >= 0.45
                && incoming.beatConfidence >= 0.45
                ? (0.06 + 0.065 * a)
                : maxTempoRatioDelta

            if delta <= tempoBridgeLimit {
                var harmonicallyCompatible = rawHarmonicallyCompatible
                var keyBendCents: Float = 0
                var outKeyBendCents: Float = 0
                if let k1 = outgoing.key, let k2 = incoming.key, !harmonicallyCompatible, allowCreativeEffects, a >= 0.50, !isDriftingBand {
                    // Prefer ±1 semitone bend first; split ±50c on exposed incoming vocals. Wild (1.0) unlocks ±2st only when both openings lack vocals.
                    let semitoneShifts = ratio >= 1.0 ? [1, -1] : [-1, 1]
                    for shift in semitoneShifts {
                        let shiftedKey = MusicalKey(pitchClass: k2.pitchClass + shift, isMinor: k2.isMinor)
                        if MusicalKey.areHarmonicallyCompatible(k1, shiftedKey) {
                            harmonicallyCompatible = true
                            if incoming.introVocalPresence >= 0.60 {
                                keyBendCents = Float(shift * 50)
                                outKeyBendCents = Float(-shift * 50)
                            } else {
                                keyBendCents = Float(shift * 100)
                            }
                            break
                        }
                    }
                    if !harmonicallyCompatible, a >= 0.95, outgoingVocalPresence < 0.30, incoming.introVocalPresence < 0.30 {
                        let wideShifts = ratio >= 1.0 ? [2, -2] : [-2, 2]
                        for shift in wideShifts {
                            let shiftedKey = MusicalKey(pitchClass: k2.pitchClass + shift, isMinor: k2.isMinor)
                            if MusicalKey.areHarmonicallyCompatible(k1, shiftedKey) {
                                harmonicallyCompatible = true
                                keyBendCents = Float(shift * 100)
                                break
                            }
                        }
                    }
                }
                let oneSidedVocals = outgoingVocalPresence < 0.42 || incoming.introVocalPresence < 0.42
                let teaseDeltaLimit = a >= 0.95 ? 0.07 : 0.05
                let useBasslineTease = harmonicallyCompatible
                    && (a >= 0.95 || keyBendCents == 0)
                    && allowCreativeEffects
                    && !vocalClash
                    && !effectiveFadeOut
                    && !isDriftingBand
                    && delta <= teaseDeltaLimit
                    && outgoing.beatConfidence >= 0.45
                    && incoming.beatConfidence >= 0.45
                    && incoming.energy >= 0.55
                    && oneSidedVocals

                let resolvedMode: DJTransitionMode = if useBasslineTease {
                    .basslineTeaseBlend
                } else if harmonicallyCompatible {
                    .harmonicBeatBlend
                } else {
                    .tempoCutBlend
                }

                let incomingStart = resolveIncomingStartSeconds(
                    mode: resolvedMode,
                    outgoing: outgoing,
                    incoming: incoming,
                    allowIntroSkip: allowIntroSkip
                )

                if let vocalSegue = buildExposedVocalSeguePlan(
                    candidateStart: incomingStart,
                    keysCompatible: harmonicallyCompatible
                ) {
                    return vocalSegue
                }

                let outgoingTargetRate: Float
                let incomingInitialRate: Float
                let activeTargetBPM: Double
                if (resolvedMode == .harmonicBeatBlend || resolvedMode == .basslineTeaseBlend), allowCreativeEffects {
                    let splitShare = delta > maxTempoRatioDelta ? 0.40 : 0.35
                    let maxOutShift = delta > maxTempoRatioDelta ? 1.04 : 1.03
                    let minOutShift = delta > maxTempoRatioDelta ? 0.96 : 0.97
                    let rawOut = min(max(1.0 + (1.0 / ratio - 1.0) * splitShare, minOutShift), maxOutShift)
                    outgoingTargetRate = Float(rawOut)
                    incomingInitialRate = Float(min(max(ratio * rawOut, 0.88), 1.12))
                    activeTargetBPM = targetBPM * rawOut
                } else {
                    outgoingTargetRate = 1.0
                    incomingInitialRate = Float(min(max(ratio, 0.88), 1.12))
                    activeTargetBPM = targetBPM
                }

                let (delay, alignLabel, phaseLockNote) = resolveBeatAlignment(
                    outgoing: outgoing,
                    incoming: incoming,
                    outgoingPosition: outgoingPosition,
                    activeTargetBPM: activeTargetBPM,
                    incomingStart: incomingStart,
                    liveOutgoingBeatOffsetSeconds: liveOutgoingBeatOffsetSeconds
                )
                let period = 60.0 / activeTargetBPM
                let barPeriod = period * Double(max(2, outgoing.beatsPerBar))
                let outKeyLabel = outgoing.key?.camelotCode ?? "?"
                let inKeyLabel = incoming.key?.camelotCode ?? "?"
                let keepInFade = preserveIn(incomingStart)
                let keyBendNote: String = if abs(outKeyBendCents) >= 25 {
                    ", key-bend ±0.5st"
                } else if abs(keyBendCents) >= 50 {
                    ", key-bend \(keyBendCents > 0 ? "+" : "")\(Int((keyBendCents / 100.0).rounded()))st"
                } else {
                    ""
                }

                switch resolvedMode {
                case .basslineTeaseBlend:
                    let teaseBars: Double = (a >= 0.88 && barPeriod * 10.0 <= 22.0) ? 10.0 : 8.0
                    let rawTease = a > 0.75
                        ? min(max(barPeriod * teaseBars, 14.0), 22.0)
                        : min(max(baseCrossfadeDuration * 1.5, 12.0), 15.0)
                    let duration = effectiveDuration(rawTease, preserveIn: keepInFade)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), keys \(outKeyLabel)->\(inKeyLabel)\(keyBendNote), \(alignLabel)\(phaseLockNote) -> bassline tease\(introNote(incomingStart))\(fadeInNote(keepInFade))"
                    return DJTransitionPlan(
                        mode: .basslineTeaseBlend,
                        durationSeconds: duration,
                        incomingInitialRate: incomingInitialRate,
                        outgoingTargetRate: outgoingTargetRate,
                        incomingInitialPitchCents: keyBendCents,
                        outgoingTargetPitchCents: outKeyBendCents,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: false,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )

                case .harmonicBeatBlend:
                    let baseDur: TimeInterval
                    if vocalClash {
                        baseDur = min(baseCrossfadeDuration, 4.0)
                    } else if isDriftingBand {
                        baseDur = min(baseCrossfadeDuration, 5.5)
                    } else if allowCreativeEffects {
                        // Quantize blend length to even bars (4, 6, 8) so p=0.50 snap bass swap lands on beat 1.
                        let upperCap = a > 0.75 ? 18.0 : 12.0
                        let lowerFloor = max(baseCrossfadeDuration, 8.0)
                        var bars = max(4, min(8, Int(((4.0 + 4.0 * a) / 2.0).rounded()) * 2))
                        while bars > 4 && Double(bars) * barPeriod > upperCap {
                            bars -= 2
                        }
                        baseDur = min(max(Double(bars) * barPeriod, lowerFloor), upperCap)
                    } else {
                        baseDur = min(max(baseCrossfadeDuration, 8.0), 10.0)
                    }
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), keys \(outKeyLabel)->\(inKeyLabel) compatible\(keyBendNote), \(alignLabel)\(phaseLockNote)\(driftNote)\(introNote(incomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .harmonicBeatBlend,
                        durationSeconds: duration,
                        incomingInitialRate: incomingInitialRate,
                        outgoingTargetRate: outgoingTargetRate,
                        incomingInitialPitchCents: keyBendCents,
                        outgoingTargetPitchCents: outKeyBendCents,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: allowOutgoingFadeHold,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )

                default:
                    let baseDur: TimeInterval = if vocalClash {
                        min(baseCrossfadeDuration, 3.5)
                    } else if allowCreativeEffects, a >= 0.65, delta <= 0.04, !isDriftingBand {
                        min(max(barPeriod * 4.0, max(baseCrossfadeDuration, 7.0)), 10.0)
                    } else {
                        min(baseCrossfadeDuration, 4.5)
                    }
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), key clash \(outKeyLabel) vs \(inKeyLabel), \(alignLabel)\(phaseLockNote)\(introNote(incomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .tempoCutBlend,
                        durationSeconds: duration,
                        incomingInitialRate: incomingInitialRate,
                        outgoingTargetRate: 1.0,
                        incomingInitialPitchCents: 0,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: false,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                }
            }

            if allowCreativeEffects {
                if (outgoingOutroKind == .beatless || outgoingOutroKind == .boring),
                   let liftPlan = buildTensionLiftPlan() {
                    return liftPlan
                }
                if delta <= 0.16 {
                    let sweepStart = resolveIncomingStartSeconds(
                        mode: .filterSweep,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip
                    )
                    if let vocalSegue = buildExposedVocalSeguePlan(
                        candidateStart: sweepStart,
                        keysCompatible: rawHarmonicallyCompatible
                    ) {
                        return vocalSegue
                    }
                    let keepInFade = preserveIn(sweepStart)
                    let baseDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : min(baseCrossfadeDuration, 5.5)
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let reason = "BPM delta \(deltaPct)% (11-16%) -> conservative filter sweep\(introNote(sweepStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .filterSweep,
                        durationSeconds: duration,
                        incomingInitialRate: 1.0,
                        useBassSwap: false,
                        beatAlignmentDelaySeconds: 0,
                        incomingStartSeconds: sweepStart,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: allowOutgoingFadeHold,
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
                    if let vocalSegue = buildExposedVocalSeguePlan(
                        candidateStart: echoStart,
                        keysCompatible: rawHarmonicallyCompatible
                    ) {
                        return vocalSegue
                    }
                    let keepInFade = preserveIn(echoStart)
                    if !vocalClash,
                       !effectiveFadeOut,
                       !isDriftingBand,
                       outgoing.beatConfidence >= 0.40,
                       incoming.beatConfidence >= 0.45,
                       incoming.energy >= 0.60,
                       (echoStart >= 4.0 || incoming.naturalFadeInSeconds >= 2.0) {
                        let duration = effectiveDuration(min(max(baseCrossfadeDuration, 4.0), 5.5), preserveIn: keepInFade)
                        let quarterNote = 60.0 / outgoing.bpm
                        let dubDelay = octaveFoldDelay(quarterNote, min: 0.25, max: 0.55)
                        let reason = "BPM delta \(deltaPct)% (>16%) -> dub drop cut (\(Int((dubDelay * 1000).rounded()))ms)\(introNote(echoStart))\(fadeOutNote)\(fadeInNote(keepInFade))"
                        return DJTransitionPlan(
                            mode: .dubDropCut,
                            durationSeconds: duration,
                            incomingInitialRate: 1.0,
                            useBassSwap: true,
                            beatAlignmentDelaySeconds: 0,
                            incomingStartSeconds: echoStart,
                            echoDelayTimeSeconds: dubDelay,
                            vocalClashDetected: vocalClash,
                            preserveOutgoingFadeOut: allowOutgoingFadeHold,
                            preserveIncomingFadeIn: keepInFade,
                            reason: reason
                        )
                    }

                    if !vocalClash,
                       !effectiveFadeOut,
                       !isDriftingBand,
                       outgoing.beatConfidence >= 0.40,
                       incoming.beatConfidence >= 0.45,
                       incoming.energy >= 0.65,
                       echoStart == 0,
                       incoming.leadingSilenceSeconds < 0.35 {
                        let duration = effectiveDuration(min(max(baseCrossfadeDuration, 3.5), 4.5), preserveIn: keepInFade)
                        let eighthNote = (60.0 / outgoing.bpm) * 0.5
                        let brakeDelay = octaveFoldDelay(eighthNote, min: 0.21, max: 0.44)
                        let reason = "BPM delta \(deltaPct)% (>16%) -> vinyl brake cut\(fadeInNote(keepInFade))"
                        return DJTransitionPlan(
                            mode: .vinylBrakeCut,
                            durationSeconds: duration,
                            incomingInitialRate: 1.0,
                            useBassSwap: true,
                            beatAlignmentDelaySeconds: 0,
                            incomingStartSeconds: 0,
                            echoDelayTimeSeconds: brakeDelay,
                            vocalClashDetected: vocalClash,
                            preserveOutgoingFadeOut: false,
                            preserveIncomingFadeIn: keepInFade,
                            reason: reason
                        )
                    }

                    let smashStart = resolveIncomingStartSeconds(
                        mode: .smashCutOnTheOne,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip
                    )
                    if !vocalClash,
                       !effectiveFadeOut,
                       !preserveIn(smashStart),
                       a >= 0.50,
                       echoStart == 0,
                       incoming.leadingSilenceSeconds < 0.35,
                       incoming.beatConfidence >= 0.45,
                       incoming.energy >= 0.55 {
                        let rawQuarter = 60.0 / outgoing.bpm
                        let quarterNote = octaveFoldDelay(rawQuarter, min: 0.25, max: 0.55)
                        let duration = effectiveDuration(min(max(quarterNote * 4.0, 2.2), 3.6), preserveIn: false)
                        let (smashDelay, alignLabel, _) = resolveBeatAlignment(
                            outgoing: outgoing,
                            incoming: incoming,
                            outgoingPosition: outgoingPosition,
                            activeTargetBPM: outgoing.bpm,
                            incomingStart: smashStart,
                            liveOutgoingBeatOffsetSeconds: liveOutgoingBeatOffsetSeconds,
                            maxBarDelaySeconds: 2.2
                        )
                        let reason = "BPM delta \(deltaPct)% (>16%) -> smash cut on 1 (\(alignLabel))\(introNote(smashStart))"
                        return DJTransitionPlan(
                            mode: .smashCutOnTheOne,
                            durationSeconds: duration,
                            incomingInitialRate: 1.0,
                            useBassSwap: true,
                            beatAlignmentDelaySeconds: smashDelay,
                            incomingStartSeconds: smashStart,
                            echoDelayTimeSeconds: quarterNote,
                            vocalClashDetected: vocalClash,
                            preserveOutgoingFadeOut: false,
                            preserveIncomingFadeIn: false,
                            reason: reason
                        )
                    }

                    let duration = effectiveDuration(min(baseCrossfadeDuration, 4.5), preserveIn: keepInFade)
                    let eighthNote = (60.0 / outgoing.bpm) * 0.5
                    let echoDelay = octaveFoldDelay(eighthNote, min: 0.21, max: 0.46)
                    let reason = "BPM delta \(deltaPct)% (>16%) -> warm 1/8 echo-out (\(Int((echoDelay * 1000).rounded()))ms)\(introNote(echoStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .echoOut,
                        durationSeconds: duration,
                        incomingInitialRate: 1.0,
                        useBassSwap: false,
                        beatAlignmentDelaySeconds: 0,
                        incomingStartSeconds: echoStart,
                        echoDelayTimeSeconds: echoDelay,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: allowOutgoingFadeHold,
                        preserveIncomingFadeIn: keepInFade,
                        reason: reason
                    )
                }
            } else {
                cleanFallbackReason = "BPM delta \(deltaPct)% (>6%, creative effects off) -> clean crossfade"
            }
        }

        if let liftPlan = buildTensionLiftPlan() {
            return liftPlan
        }

        let cleanIncomingStart = resolveIncomingStartSeconds(
            mode: .cleanCrossfade,
            outgoing: outgoing,
            incoming: incoming,
            allowIntroSkip: allowIntroSkip
        )
        if let vocalSegue = buildExposedVocalSeguePlan(
            candidateStart: cleanIncomingStart,
            keysCompatible: rawHarmonicallyCompatible
        ) {
            return vocalSegue
        }
        let keepInFade = preserveIn(cleanIncomingStart)

        if allowCreativeEffects,
           a >= 0.50,
           let outgoing,
           let incoming,
           !keepInFade {
            if !vocalClash,
               !effectiveFadeOut,
               incoming.energy >= 0.58,
               incoming.leadingSilenceSeconds < 0.40,
               outgoing.beatConfidence >= minBeatConfidence {
                let refBPM = outgoing.bpm > 0 ? outgoing.bpm : 120.0
                let quarterNote = octaveFoldDelay(60.0 / refBPM, min: 0.25, max: 0.55)
                let duration = effectiveDuration(min(max(quarterNote * 4.0, 2.2), 3.6), preserveIn: false)
                let smashStart = resolveIncomingStartSeconds(
                    mode: .smashCutOnTheOne,
                    outgoing: outgoing,
                    incoming: incoming,
                    allowIntroSkip: allowIntroSkip
                )
                let (smashDelay, alignLabel, _) = resolveBeatAlignment(
                    outgoing: outgoing,
                    incoming: incoming,
                    outgoingPosition: outgoingPosition,
                    activeTargetBPM: refBPM,
                    incomingStart: smashStart,
                    liveOutgoingBeatOffsetSeconds: liveOutgoingBeatOffsetSeconds,
                    maxBarDelaySeconds: 2.2
                )
                return DJTransitionPlan(
                    mode: .smashCutOnTheOne,
                    durationSeconds: duration,
                    incomingInitialRate: 1.0,
                    useBassSwap: true,
                    beatAlignmentDelaySeconds: smashDelay,
                    incomingStartSeconds: smashStart,
                    echoDelayTimeSeconds: quarterNote,
                    vocalClashDetected: vocalClash,
                    preserveOutgoingFadeOut: false,
                    preserveIncomingFadeIn: false,
                    reason: "\(cleanFallbackReason) -> smash cut on 1 (\(alignLabel))\(introNote(smashStart))"
                )
            }

            let outBPM = outgoing.bpm > 0 ? outgoing.bpm : 120.0
            let eighthNote = octaveFoldDelay((60.0 / outBPM) * 0.5, min: 0.21, max: 0.46)
            let echoDur = effectiveDuration(min(baseCrossfadeDuration, 4.5), preserveIn: false)
            return DJTransitionPlan(
                mode: .echoOut,
                durationSeconds: echoDur,
                incomingInitialRate: 1.0,
                useBassSwap: false,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: cleanIncomingStart,
                echoDelayTimeSeconds: eighthNote,
                vocalClashDetected: vocalClash,
                preserveOutgoingFadeOut: allowOutgoingFadeHold,
                preserveIncomingFadeIn: false,
                reason: "\(cleanFallbackReason) -> bold echo-out\(introNote(cleanIncomingStart))\(fadeOutNote)\(clashNote)"
            )
        }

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
            preserveOutgoingFadeOut: allowOutgoingFadeHold,
            preserveIncomingFadeIn: keepInFade,
            reason: "\(cleanFallbackReason)\(introNote(cleanIncomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
        )
    }

    private static func octaveFoldDelay(
        _ rawSeconds: TimeInterval,
        min minSeconds: TimeInterval,
        max maxSeconds: TimeInterval
    ) -> TimeInterval {
        guard rawSeconds > 0, minSeconds > 0, maxSeconds >= minSeconds * 2.0 else {
            return min(max(rawSeconds, minSeconds), maxSeconds)
        }
        var delay = rawSeconds
        while delay < minSeconds {
            delay *= 2.0
        }
        while delay > maxSeconds {
            delay *= 0.5
        }
        return min(max(delay, minSeconds), maxSeconds)
    }

    private static func resolveBeatAlignment(
        outgoing: TrackAudioFeatures,
        incoming: TrackAudioFeatures,
        outgoingPosition: TimeInterval,
        activeTargetBPM: Double,
        incomingStart: TimeInterval,
        liveOutgoingBeatOffsetSeconds: Double?,
        maxBarDelaySeconds: TimeInterval = 2.75
    ) -> (delay: TimeInterval, alignLabel: String, phaseLockNote: String) {
        let headPeriod = outgoing.bpm > 0 ? (60.0 / outgoing.bpm) : 0
        let effectiveOutBeatOffset: Double
        let effectiveOutDownbeatOffset: Double
        if let liveOffset = liveOutgoingBeatOffsetSeconds, headPeriod > 0 {
            let normLive = ((liveOffset.truncatingRemainder(dividingBy: headPeriod)) + headPeriod)
                .truncatingRemainder(dividingBy: headPeriod)
            var phaseCorrection = (normLive - outgoing.beatOffsetSeconds).truncatingRemainder(dividingBy: headPeriod)
            if phaseCorrection > headPeriod * 0.5 { phaseCorrection -= headPeriod }
            if phaseCorrection < -headPeriod * 0.5 { phaseCorrection += headPeriod }
            effectiveOutBeatOffset = normLive
            effectiveOutDownbeatOffset = outgoing.downbeatOffsetSeconds + phaseCorrection
        } else {
            effectiveOutBeatOffset = outgoing.beatOffsetSeconds
            effectiveOutDownbeatOffset = outgoing.downbeatOffsetSeconds
        }

        let period = 60.0 / max(activeTargetBPM, 1.0)
        let effectiveInStart = incomingStart > 0 ? incomingStart : incoming.leadingSilenceSeconds
        let outBarPeriod = period * Double(max(2, outgoing.beatsPerBar))
        let inBarPeriod = period * Double(max(2, incoming.beatsPerBar))

        let rawBarPhase = (outgoingPosition - effectiveOutDownbeatOffset)
            .truncatingRemainder(dividingBy: outBarPeriod)
        let normBarPhase = rawBarPhase < 0 ? rawBarPhase + outBarPeriod : rawBarPhase
        let timeToNextOutBar = (outBarPeriod - normBarPhase)
            .truncatingRemainder(dividingBy: outBarPeriod)
        let inBarPhase = ((incoming.downbeatOffsetSeconds - effectiveInStart)
            .truncatingRemainder(dividingBy: inBarPeriod) + inBarPeriod)
            .truncatingRemainder(dividingBy: inBarPeriod)
        var barDelay = (timeToNextOutBar - inBarPhase).truncatingRemainder(dividingBy: outBarPeriod)
        if barDelay < 0 {
            barDelay += outBarPeriod
        }

        let rawPhase = (outgoingPosition - effectiveOutBeatOffset)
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

        // Wait up to one full bar (capped at 2.75s, or 2.2s on smashCutOnTheOne) so phrase drops hit beat 1.
        let usedDownbeat = outgoing.beatConfidence >= 0.35
            && incoming.beatConfidence >= 0.35
            && barDelay <= min(outBarPeriod, maxBarDelaySeconds)
        let delay: TimeInterval = usedDownbeat
            ? barDelay
            : min(min(beatDelay, period), 0.75)
        let alignLabel = usedDownbeat ? "bar-aligned" : "beat-aligned"
        let phaseLockNote = liveOutgoingBeatOffsetSeconds != nil ? ", tail-locked" : ""
        return (delay, alignLabel, phaseLockNote)
    }

    private static func resolveIncomingStartSeconds(
        mode: DJTransitionMode,
        outgoing: TrackAudioFeatures?,
        incoming: TrackAudioFeatures?,
        allowIntroSkip: Bool
    ) -> TimeInterval {
        if mode == .smashCutOnTheOne, let incoming {
            return incoming.leadingSilenceSeconds >= 0.25 ? incoming.leadingSilenceSeconds : 0
        }
        guard allowIntroSkip, let incoming, incoming.mixInSeconds >= 6.0 else {
            return 0
        }
        // Less conservative when both decks have confident beat-matched grooves.
        if (mode == .harmonicBeatBlend || mode == .basslineTeaseBlend || mode == .tempoCutBlend),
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
