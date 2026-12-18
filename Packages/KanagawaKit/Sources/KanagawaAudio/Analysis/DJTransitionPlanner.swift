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
    case submergeDrop
    case smashCutOnTheOne
    case loopRollDrop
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
    public let aggression: Double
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
        aggression: Double = 0.70,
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
        self.aggression = aggression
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
    public let outgoingLowPassHz: Float?
    public let incomingLowPassHz: Float?
    public let outgoingDelayWetMix: Float
    public let outgoingReverbWetMix: Float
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
        outgoingLowPassHz: Float? = nil,
        incomingLowPassHz: Float?,
        outgoingDelayWetMix: Float,
        outgoingReverbWetMix: Float = 0,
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
        self.outgoingLowPassHz = outgoingLowPassHz
        self.incomingLowPassHz = incomingLowPassHz
        self.outgoingDelayWetMix = outgoingDelayWetMix
        self.outgoingReverbWetMix = outgoingReverbWetMix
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
        case .submergeDrop:
            let inLow = -24.0 * (1.0 - smoothstep((p - 0.46) / 0.06))
            return (0, inLow)
        case .smashCutOnTheOne:
            if p < 0.48 { return (0, -24) }
            return (-24, 0)
        case .loopRollDrop:
            if p < 0.68 { return (0, -24) }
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
            let isWild = plan.aggression >= 0.95
            let hasFilterEcho = plan.echoDelayTimeSeconds > 0
            let tailOut = 1.0 - smoothstep((p - 0.86) / 0.14)
            let outHPF = logLerp(25, isWild ? 2_600 : 1_500, t: smoothstep((p - 0.08) / 0.85))
            let inLPF = logLerp(isWild ? 650 : 1_600, 18_000, t: smoothstep(p / (isWild ? 0.65 : 0.75)))
            let wet: Float = hasFilterEcho
                ? (isWild ? 38.0 : 22.0) * smoothstep((p - 0.12) / 0.36) * tailOut
                : 0
            let reverb: Float = (isWild ? 28.0 : 16.0) * smoothstep((p - 0.18) / 0.40) * tailOut
            let sweepLowOut: Float = isWild && p > 0.48 ? -20.0 * smoothstep((p - 0.48) / 0.08) : lows.outgoingLowDb
            let sweepLowIn: Float = isWild && p >= 0.48 ? -15.0 * (1.0 - smoothstep((p - 0.48) / 0.08)) : lows.incomingLowDb
            return DJTransitionMixFrame(
                outgoingGain: outgoingGain,
                incomingGain: incomingGain,
                outgoingLowDb: sweepLowOut,
                incomingLowDb: sweepLowIn,
                outgoingMidDb: isWild ? -4.0 * smoothstep((p - 0.35) / 0.35) : 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: wet,
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .tensionLift:
            let outHPF = logLerp(25, 1_300, t: smoothstep((p - 0.12) / 0.68))
            let inLPF = logLerp(900, 18_000, t: smoothstep(p / 0.62))
            let liftOutGain: Float = plan.preserveOutgoingFadeOut
                ? outgoingGain
                : (1.0 - smoothstep((p - 0.38) / 0.38))
            let tailOut = 1.0 - smoothstep((p - 0.86) / 0.14)
            let wet = 40.0 * smoothstep(p / 0.38) * tailOut
            let reverb = 32.0 * smoothstep(p / 0.45) * tailOut
            let outMid = -2.5 * smoothstep((p - 0.35) / 0.45)
            return DJTransitionMixFrame(
                outgoingGain: liftOutGain,
                incomingGain: incomingGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: outMid,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: inLPF,
                outgoingDelayWetMix: wet,
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .echoOut:
            let isWild = plan.aggression >= 0.95
            let isBold = plan.aggression >= 0.85
            let peakWet: Float = isWild ? 52.0 : (isBold ? 46.0 : 38.0)
            let peakReverb: Float = isWild ? 22.0 : (isBold ? 18.0 : 12.0)
            // Engage delay smoothly, cut dry early (0.18->0.44) with gain comp so repeats never swell louder, then decay FX cleanly 0.55->1.0.
            let fxTail = 1.0 - smoothstep((p - 0.55) / 0.45)
            let wet = peakWet * smoothstep(p / 0.22) * fxTail
            let reverb = peakReverb * smoothstep((p - 0.06) / 0.28) * fxTail
            let wetTrim = 1.0 - 0.18 * (wet / 100.0)
            let echoOutGain: Float = plan.preserveOutgoingFadeOut
                ? outgoingGain
                : (1.0 - smoothstep((p - 0.18) / 0.26)) * wetTrim
            let echoInStart: Float = plan.vocalClashDetected ? 0.30 : 0.12
            let echoInSpan: Float = plan.vocalClashDetected ? 0.45 : 0.52
            let echoInGain: Float = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - echoInStart) / echoInSpan)
            let outHPF = logLerp(25, isWild ? 1_100 : 850, t: smoothstep((p - 0.12) / 0.55))
            return DJTransitionMixFrame(
                outgoingGain: echoOutGain,
                incomingGain: echoInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: 0,
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .dubDropCut:
            let isWild = plan.aggression >= 0.95
            let dubOutGain = plan.preserveOutgoingFadeOut
                ? min(outgoingGain, 1.0 - smoothstep((p - 0.45) / 0.20))
                : (1.0 - smoothstep((p - 0.42) / 0.22))
            let dubInGain = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - 0.50) / 0.12)
            let peakWet: Float = isWild ? 54.0 : 42.0
            let fxTail = 1.0 - smoothstep((p - 0.72) / 0.28)
            let wet = peakWet * smoothstep(p / 0.38) * fxTail
            let reverb: Float = (isWild ? 24.0 : 18.0) * smoothstep((p - 0.15) / 0.38) * fxTail
            let outHPF = logLerp(25, isWild ? 2_100 : 1_400, t: smoothstep((p - 0.12) / 0.50))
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
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .submergeDrop:
            // Bar-quantized underwater low-pass pull-back: beats 1-2 crisp, beats 3-4 LPF dives 18 kHz->300 Hz + reverb bloom, beat 5 incoming opens bright.
            let isWild = plan.aggression >= 0.95
            let submergeU = smoothstep((p - 0.24) / 0.26)
            let outGain = plan.preserveOutgoingFadeOut
                ? min(outgoingGain, 1.0 - smoothstep((p - 0.34) / 0.17))
                : (1.0 - smoothstep((p - 0.34) / 0.17))
            let inGain = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - 0.48) / 0.04)
            let fxTail = 1.0 - smoothstep((p - 0.56) / 0.30)
            let wet = (isWild ? Float(28.0) : 20.0) * smoothstep((p - 0.22) / 0.20) * fxTail
            let reverb: Float = (isWild ? 34.0 : 24.0) * smoothstep((p - 0.20) / 0.22) * fxTail
            let outLPF = logLerp(18_000, isWild ? 280 : 340, t: submergeU)
            return DJTransitionMixFrame(
                outgoingGain: outGain,
                incomingGain: inGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: -3.0 * submergeU,
                incomingMidDb: 0,
                outgoingHighPassHz: nil,
                outgoingLowPassHz: outLPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .smashCutOnTheOne:
            // Keep outgoing full into an echo/HPF/hall splash, then drop incoming dead on beat 1 while the echo tail lingers cleanly.
            let isWild = plan.aggression >= 0.95
            let smashOutGain: Float = p < 0.48
                ? 1.0
                : 1.0 - smoothstep((p - 0.48) / 0.12)
            let smashInGain: Float = p < 0.46
                ? 0.0
                : smoothstep((p - 0.46) / 0.03)
            let fxTail = 1.0 - smoothstep((p - 0.72) / 0.28)
            let wet = (isWild ? Float(48.0) : 38.0) * smoothstep(p / 0.40) * fxTail
            let reverb = (isWild ? Float(22.0) : 16.0) * smoothstep((p - 0.15) / 0.35) * fxTail
            let outHPF = logLerp(25, isWild ? 1_600 : 1_150, t: smoothstep((p - 0.12) / 0.40))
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
                outgoingReverbWetMix: reverb,
                outgoingRate: 1.0
            )

        case .loopRollDrop:
            // Stutter build riser: sweep HPF & tempo push upward + 58% dub echo + hall lift, cut dry at 0.66->0.72 into beat-1 slam!
            let rollOutGain: Float = p < 0.66
                ? 1.0
                : 1.0 - smoothstep((p - 0.66) / 0.08)
            let rollInGain: Float = plan.preserveIncomingFadeIn
                ? incomingGain
                : smoothstep((p - 0.66) / 0.05)
            let fxTail = 1.0 - smoothstep((p - 0.86) / 0.14)
            let wet = 58.0 * smoothstep(p / 0.48) * fxTail
            let reverb = 30.0 * smoothstep((p - 0.25) / 0.38) * fxTail
            let outHPF = logLerp(35, 2_400, t: smoothstep(p / 0.68))
            let pushRate = 1.0 + 0.10 * smoothstep((p - 0.15) / 0.52)
            return DJTransitionMixFrame(
                outgoingGain: rollOutGain,
                incomingGain: rollInGain,
                outgoingLowDb: lows.outgoingLowDb,
                incomingLowDb: lows.incomingLowDb,
                outgoingMidDb: -3.0 * smoothstep((p - 0.40) / 0.28),
                incomingMidDb: 0,
                outgoingHighPassHz: outHPF,
                incomingLowPassHz: nil,
                outgoingDelayWetMix: wet,
                outgoingReverbWetMix: reverb,
                outgoingRate: pushRate,
                incomingPitchCents: plan.incomingInitialPitchCents
            )

        case .cleanTailSegue:
            // Tail-end radio segue: warm hall wash + subtle tail echo with zero incoming LPF so exposed vocals enter in open air.
            let segueOutGain: Float = 1.0 - smoothstep(p / 0.58)
            let segueInGain: Float = plan.preserveIncomingFadeIn
                ? smoothstep(p / 0.12)
                : smoothstep((p - 0.16) / 0.28)
            let outHPF = logLerp(25, 750, t: smoothstep(p / 0.65))
            let fxTail = 1.0 - smoothstep((p - 0.86) / 0.14)
            let wet: Float = plan.echoDelayTimeSeconds > 0
                ? 22.0 * smoothstep(p / 0.35) * fxTail
                : 0
            let reverb: Float = 28.0 * smoothstep(p / 0.35) * fxTail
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
                outgoingReverbWetMix: reverb,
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
        outgoingIsQuietOrFading: Bool = false,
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
        let isOutgoingEndingSilent = outgoingIsQuietOrFading || effectiveFadeOut || outgoingOutroKind == .quiet
        let maxDriftBPM = max(outgoing?.tempoDriftBPM ?? 0, incoming?.tempoDriftBPM ?? 0)
        let isDriftingBand = (outgoing?.tempoDriftBPM ?? 0) > 1.0 || (incoming?.tempoDriftBPM ?? 0) >= 1.2
        // Tracks shifting by >6 BPM (e.g. non-octave 3:2/metrical shifts or tempo switches) cannot reliably lock beat grids or bar-1 smash cuts.
        let hasSevereTempoDrift = maxDriftBPM > 6.0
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
                  candidateStart < 1.0 else {
                return nil
            }
            let dropThreshold: Double = a > 0.79 ? 0.32 : 0.22
            let isEnergyDrop = (outgoing.energy - incoming.energy) >= dropThreshold
            let allowKeyClashOverride = a <= 0.79 && !keysCompatible
            guard isEnergyDrop || allowKeyClashOverride else {
                return nil
            }
            let keepInFade = preserveIn(candidateStart)
            let duration = effectiveDuration(min(max(baseCrossfadeDuration * 0.45, 2.2), 3.4), preserveIn: keepInFade)
            let eighthNote: TimeInterval = (allowCreativeEffects && outgoing.bpm > 0)
                ? octaveFoldDelay((60.0 / outgoing.bpm) * 0.5, min: 0.21, max: 0.46)
                : 0
            let triggerTag = isEnergyDrop ? "energy drop + exposed vocal" : "key clash + exposed vocal"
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
                aggression: a,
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

        var cleanFallbackReason = if outgoing == nil || incoming == nil {
            "missing track analysis"
        } else if hasSevereTempoDrift {
            "drifting/non-octave tempo (\(Int(maxDriftBPM.rounded())) BPM drift)"
        } else {
            "low beat confidence"
        }

        if let outgoing,
           let incoming,
           outgoing.bpm > 0,
           incoming.bpm > 0,
           outgoing.beatConfidence >= minBeatConfidence,
           incoming.beatConfidence >= minBeatConfidence,
           !hasSevereTempoDrift {
            let candidates = [outgoing.bpm, outgoing.bpm * 2.0, outgoing.bpm * 0.5]
            let targetBPM = candidates.min {
                abs($0 / incoming.bpm - 1.0) < abs($1 / incoming.bpm - 1.0)
            } ?? outgoing.bpm
            let ratio = targetBPM / incoming.bpm
            let delta = abs(ratio - 1.0)
            let deltaPct = Int((delta * 100.0).rounded())
            let tempoBridgeLimit: Double = if allowCreativeEffects,
                                              outgoing.beatConfidence >= 0.45,
                                              incoming.beatConfidence >= 0.45 {
                a >= 0.95 ? 0.18 : (0.06 + 0.065 * a)
            } else {
                maxTempoRatioDelta
            }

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
                let bothSidesCleanOfHeavyVocals = outgoingVocalPresence < 0.42 && incoming.introVocalPresence < 0.42
                let teaseDeltaLimit = a >= 0.95 ? 0.08 : 0.05
                let useBasslineTease = harmonicallyCompatible
                    && (a >= 0.95 || keyBendCents == 0)
                    && allowCreativeEffects
                    && !vocalClash
                    && !isOutgoingEndingSilent
                    && !isDriftingBand
                    && delta <= teaseDeltaLimit
                    && outgoing.beatConfidence >= 0.45
                    && incoming.beatConfidence >= 0.45
                    && incoming.energy >= 0.55
                    && bothSidesCleanOfHeavyVocals
                let useWildLoopRoll = a >= 0.95
                    && allowCreativeEffects
                    && !harmonicallyCompatible
                    && !vocalClash
                    && !isOutgoingEndingSilent
                    && !isDriftingBand
                    && outgoingVocalPresence < 0.25
                    && incoming.introVocalPresence < 0.25
                    && delta >= 0.06
                    && outgoing.beatConfidence >= 0.65
                    && incoming.beatConfidence >= 0.65
                    && incoming.energy >= 0.78
                    && (incoming.energy - outgoing.energy) >= 0.08

                let resolvedMode: DJTransitionMode = if useBasslineTease {
                    .basslineTeaseBlend
                } else if useWildLoopRoll {
                    .loopRollDrop
                } else if harmonicallyCompatible {
                    .harmonicBeatBlend
                } else {
                    .tempoCutBlend
                }

                let incomingStart = resolveIncomingStartSeconds(
                    mode: resolvedMode,
                    outgoing: outgoing,
                    incoming: incoming,
                    allowIntroSkip: allowIntroSkip,
                    aggression: a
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
                    let splitShare = delta > 0.10 ? 0.42 : (delta > maxTempoRatioDelta ? 0.40 : 0.35)
                    let maxOutShift = a >= 0.95 ? 1.07 : (delta > maxTempoRatioDelta ? 1.04 : 1.03)
                    let minOutShift = a >= 0.95 ? 0.93 : (delta > maxTempoRatioDelta ? 0.96 : 0.97)
                    let minInShift: Double = a >= 0.95 ? 0.85 : 0.88
                    let maxInShift: Double = a >= 0.95 ? 1.16 : 1.12
                    let rawOut = min(max(1.0 + (1.0 / ratio - 1.0) * splitShare, minOutShift), maxOutShift)
                    outgoingTargetRate = Float(rawOut)
                    incomingInitialRate = Float(min(max(ratio * rawOut, minInShift), maxInShift))
                    activeTargetBPM = targetBPM * rawOut
                } else {
                    outgoingTargetRate = 1.0
                    incomingInitialRate = Float(min(max(ratio, 0.85), 1.16))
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
                case .loopRollDrop:
                    let beatPeriod = 60.0 / outgoing.bpm
                    let rollDur = effectiveDuration(min(max(beatPeriod * 6.5, 2.8), 4.6), preserveIn: keepInFade)
                    let eighthDelay = octaveFoldDelay(beatPeriod * 0.5, min: 0.18, max: 0.45)
                    let reason = "BPM \(Int(outgoing.bpm.rounded()))->\(Int(incoming.bpm.rounded())) (\(deltaPct)%), keys \(outKeyLabel) vs \(inKeyLabel), \(alignLabel)\(phaseLockNote) -> wild loop-roll drop\(introNote(incomingStart))\(fadeInNote(keepInFade))"
                    return DJTransitionPlan(
                        mode: .loopRollDrop,
                        durationSeconds: rollDur,
                        incomingInitialRate: 1.0,
                        outgoingTargetRate: 1.10,
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart,
                        echoDelayTimeSeconds: eighthDelay,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: false,
                        preserveIncomingFadeIn: keepInFade,
                        aggression: a,
                        reason: reason
                    )

                case .basslineTeaseBlend:
                    let hasLongMixIn = incomingStart >= 8.0
                    let teaseBars: Double = if hasLongMixIn && a >= 0.95 && barPeriod * 12.0 <= 24.0 {
                        12.0
                    } else if hasLongMixIn && a >= 0.88 && barPeriod * 10.0 <= 22.0 {
                        10.0
                    } else {
                        8.0
                    }
                    let upperCap: TimeInterval = hasLongMixIn ? (a >= 0.95 ? 24.0 : 22.0) : 15.5
                    let rawTease = a > 0.75
                        ? min(max(barPeriod * teaseBars, 12.0), upperCap)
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
                        aggression: a,
                        reason: reason
                    )

                case .harmonicBeatBlend:
                    let baseDur: TimeInterval
                    let immediateExposedIncomingVocals = incoming.introVocalPresence >= 0.65 && incomingStart < 1.0
                    if vocalClash {
                        baseDur = min(baseCrossfadeDuration, 4.0)
                    } else if isDriftingBand {
                        baseDur = min(baseCrossfadeDuration, 5.5)
                    } else if immediateExposedIncomingVocals {
                        // Cold-open lead vocals at mixIn=0 shouldn't override an iconic outro for 15-22s; lock a tight 4-bar blend.
                        baseDur = min(max(barPeriod * 4.0, 5.5), 8.5)
                    } else if allowCreativeEffects {
                        // Quantize blend length to even bars (4, 6, 8) so p=0.50 snap bass swap lands on beat 1.
                        let upperCap = a >= 0.95 ? 22.0 : (a > 0.75 ? 18.0 : 12.0)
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
                        aggression: a,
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
                        aggression: a,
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
                        allowIntroSkip: allowIntroSkip,
                        aggression: a
                    )
                    if let vocalSegue = buildExposedVocalSeguePlan(
                        candidateStart: sweepStart,
                        keysCompatible: rawHarmonicallyCompatible
                    ) {
                        return vocalSegue
                    }
                    let keepInFade = preserveIn(sweepStart)
                    let baseDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : (a >= 0.95 ? min(max(baseCrossfadeDuration, 6.0), 8.0) : min(baseCrossfadeDuration, 5.5))
                    let duration = effectiveDuration(baseDur, preserveIn: keepInFade)
                    let quarterNote = outgoing.bpm > 0 ? octaveFoldDelay(60.0 / outgoing.bpm, min: 0.24, max: 0.52) : 0.35
                    let reason = "BPM delta \(deltaPct)% -> \(a >= 0.95 ? "wild" : "conservative") filter sweep\(introNote(sweepStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
                    return DJTransitionPlan(
                        mode: .filterSweep,
                        durationSeconds: duration,
                        incomingInitialRate: 1.0,
                        useBassSwap: a >= 0.95,
                        beatAlignmentDelaySeconds: 0,
                        incomingStartSeconds: sweepStart,
                        echoDelayTimeSeconds: a >= 0.65 ? quarterNote : 0,
                        vocalClashDetected: vocalClash,
                        preserveOutgoingFadeOut: allowOutgoingFadeHold,
                        preserveIncomingFadeIn: keepInFade,
                        aggression: a,
                        reason: reason
                    )
                } else if outgoing.beatConfidence >= 0.35 {
                    let echoStart = resolveIncomingStartSeconds(
                        mode: .echoOut,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip,
                        aggression: a
                    )
                    if let vocalSegue = buildExposedVocalSeguePlan(
                        candidateStart: echoStart,
                        keysCompatible: rawHarmonicallyCompatible
                    ) {
                        return vocalSegue
                    }
                    let keepInFade = preserveIn(echoStart)
                    if !vocalClash,
                       !isOutgoingEndingSilent,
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
                            aggression: a,
                            reason: reason
                        )
                    }

                    if a >= 0.95,
                       !vocalClash,
                       !isOutgoingEndingSilent,
                       !isDriftingBand,
                       outgoingVocalPresence < 0.25,
                       incoming.introVocalPresence < 0.25,
                       outgoing.beatConfidence >= 0.65,
                       incoming.beatConfidence >= 0.65,
                       incoming.energy >= 0.78,
                       ((incoming.energy - outgoing.energy) >= 0.08 || delta > 0.25),
                       echoStart == 0,
                       incoming.leadingSilenceSeconds < 0.35 {
                        let rollStart = resolveIncomingStartSeconds(
                            mode: .loopRollDrop,
                            outgoing: outgoing,
                            incoming: incoming,
                            allowIntroSkip: allowIntroSkip,
                            aggression: a
                        )
                        let beatPeriod = 60.0 / outgoing.bpm
                        let rollDur = effectiveDuration(min(max(beatPeriod * 6.5, 2.8), 4.6), preserveIn: keepInFade)
                        let eighthDelay = octaveFoldDelay(beatPeriod * 0.5, min: 0.18, max: 0.45)
                        let (rollDelay, alignLabel, _) = resolveBeatAlignment(
                            outgoing: outgoing,
                            incoming: incoming,
                            outgoingPosition: outgoingPosition,
                            activeTargetBPM: outgoing.bpm,
                            incomingStart: rollStart,
                            liveOutgoingBeatOffsetSeconds: liveOutgoingBeatOffsetSeconds,
                            maxBarDelaySeconds: 2.2
                        )
                        return DJTransitionPlan(
                            mode: .loopRollDrop,
                            durationSeconds: rollDur,
                            incomingInitialRate: 1.0,
                            outgoingTargetRate: 1.10,
                            useBassSwap: true,
                            beatAlignmentDelaySeconds: rollDelay,
                            incomingStartSeconds: rollStart,
                            echoDelayTimeSeconds: eighthDelay,
                            vocalClashDetected: vocalClash,
                            preserveOutgoingFadeOut: false,
                            preserveIncomingFadeIn: keepInFade,
                            aggression: a,
                            reason: "BPM delta \(deltaPct)% (>16%) -> wild loop-roll drop (\(alignLabel))\(introNote(rollStart))"
                        )
                    }

                    if !vocalClash,
                       !isOutgoingEndingSilent,
                       !isDriftingBand,
                       outgoing.beatConfidence >= 0.55,
                       incoming.beatConfidence >= 0.50,
                       incoming.energy >= 0.65,
                       incoming.introVocalPresence < 0.45,
                       !preserveIn(0),
                       echoStart == 0,
                       incoming.leadingSilenceSeconds < 0.35 {
                        let beatPeriod = 60.0 / outgoing.bpm
                        let submergeBeats: Double = (beatPeriod * 8.0) <= 5.2 ? 8.0 : 4.0
                        let duration = beatPeriod * submergeBeats
                        let eighthNote = beatPeriod * 0.5
                        let tailDelay = octaveFoldDelay(eighthNote, min: 0.21, max: 0.44)
                        let (submergeAlign, alignLabel, _) = resolveBeatAlignment(
                            outgoing: outgoing,
                            incoming: incoming,
                            outgoingPosition: outgoingPosition,
                            activeTargetBPM: outgoing.bpm,
                            incomingStart: 0,
                            liveOutgoingBeatOffsetSeconds: liveOutgoingBeatOffsetSeconds,
                            maxBarDelaySeconds: 1.6
                        )
                        let reason = "BPM delta \(deltaPct)% (>16%) -> \(Int(submergeBeats))-beat submerge drop (\(alignLabel))"
                        return DJTransitionPlan(
                            mode: .submergeDrop,
                            durationSeconds: duration,
                            incomingInitialRate: 1.0,
                            useBassSwap: true,
                            beatAlignmentDelaySeconds: submergeAlign,
                            incomingStartSeconds: 0,
                            echoDelayTimeSeconds: tailDelay,
                            vocalClashDetected: vocalClash,
                            preserveOutgoingFadeOut: false,
                            preserveIncomingFadeIn: false,
                            aggression: a,
                            reason: reason
                        )
                    }

                    let smashStart = resolveIncomingStartSeconds(
                        mode: .smashCutOnTheOne,
                        outgoing: outgoing,
                        incoming: incoming,
                        allowIntroSkip: allowIntroSkip,
                        aggression: a
                    )
                    if !vocalClash,
                       !isOutgoingEndingSilent,
                       !hasSevereTempoDrift,
                       outgoingOutroKind != .boring,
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
                            aggression: a,
                            reason: reason
                        )
                    }

                    let rawEchoDur: TimeInterval = if vocalClash {
                        min(max(baseCrossfadeDuration * 0.65, 3.8), 4.5)
                    } else if a >= 0.95 {
                        min(max(baseCrossfadeDuration, 5.5), 6.5)
                    } else if a >= 0.85 {
                        min(max(baseCrossfadeDuration, 5.0), 6.0)
                    } else {
                        min(max(baseCrossfadeDuration, 4.8), 5.6)
                    }
                    let trimmedEchoDur = (outgoingOutroKind == .quiet && !effectiveFadeOut) ? min(rawEchoDur, 2.0) : rawEchoDur
                    let duration = effectiveDuration(trimmedEchoDur, preserveIn: keepInFade)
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
                        aggression: a,
                        reason: reason
                    )
                }
            } else {
                cleanFallbackReason = "BPM delta \(deltaPct)% (>6%, creative effects off)"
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
               !isOutgoingEndingSilent,
               !hasSevereTempoDrift,
               outgoingOutroKind != .boring,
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
                    aggression: a,
                    reason: "\(cleanFallbackReason) -> smash cut on 1 (\(alignLabel))\(introNote(smashStart))"
                )
            }

            let outBPM = outgoing.bpm > 0 ? outgoing.bpm : 120.0
            let eighthNote = octaveFoldDelay((60.0 / outBPM) * 0.5, min: 0.21, max: 0.46)
            let rawEchoDur = a >= 0.95
                ? min(max(baseCrossfadeDuration, 5.5), 6.5)
                : (a >= 0.85 ? min(max(baseCrossfadeDuration, 5.0), 6.0) : min(max(baseCrossfadeDuration, 4.8), 5.6))
            let echoDur = effectiveDuration((outgoingOutroKind == .quiet && !effectiveFadeOut) ? min(rawEchoDur, 2.0) : rawEchoDur, preserveIn: false)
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
                aggression: a,
                reason: "\(cleanFallbackReason) -> bold echo-out\(introNote(cleanIncomingStart))\(fadeOutNote)\(clashNote)"
            )
        }

        let rawCleanDur = vocalClash ? min(baseCrossfadeDuration, 3.5) : min(baseCrossfadeDuration, 4.5)
        let baseCleanDur = (outgoingOutroKind == .quiet && !effectiveFadeOut) ? min(rawCleanDur, 2.0) : rawCleanDur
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
            reason: "\(cleanFallbackReason) -> clean crossfade\(introNote(cleanIncomingStart))\(fadeOutNote)\(fadeInNote(keepInFade))\(clashNote)"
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
        if outgoing.tempoDriftBPM > 6.0 || incoming.tempoDriftBPM > 6.0 {
            return (0, "drifting-tempo unaligned", "")
        }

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
        allowIntroSkip: Bool,
        aggression: Double = 0.70
    ) -> TimeInterval {
        guard let incoming else { return 0 }
        let deadAirSkip = incoming.leadingSilenceSeconds >= 0.35 ? min(incoming.leadingSilenceSeconds, 10.0) : 0
        if mode == .smashCutOnTheOne {
            return incoming.leadingSilenceSeconds >= 0.25 ? min(incoming.leadingSilenceSeconds, 10.0) : 0
        }
        guard allowIntroSkip, incoming.mixInSeconds >= 6.0 else {
            return deadAirSkip
        }
        // Less conservative when both decks have confident beat-matched grooves, or in Wild mode.
        if ((mode == .harmonicBeatBlend || mode == .basslineTeaseBlend || mode == .tempoCutBlend || mode == .loopRollDrop) || aggression >= 0.95),
           (outgoing?.beatConfidence ?? 0) >= 0.35,
           incoming.beatConfidence >= 0.35 {
            return min(incoming.mixInSeconds, 55.0)
        }
        // Moderately conservative for clean blends into a strong groove after a longer mismatched intro.
        if incoming.beatConfidence >= 0.45, incoming.mixInSeconds >= 10.0 {
            return min(incoming.mixInSeconds, 45.0)
        }
        // Conservative on ambient / free-time / low-beat-confidence transitions so organic intros stay intact while dead silence still skips.
        return deadAirSkip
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
