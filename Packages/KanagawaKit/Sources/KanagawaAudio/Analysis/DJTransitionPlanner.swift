import Foundation
import KanagawaCore

public enum DJTransitionMode: String, Equatable, Sendable {
    case harmonicBeatBlend
    case tempoCutBlend
    case cleanCrossfade
}

public struct DJTransitionPlan: Equatable, Sendable {
    public let mode: DJTransitionMode
    public let durationSeconds: TimeInterval
    public let incomingInitialRate: Float
    public let useBassSwap: Bool
    public let beatAlignmentDelaySeconds: TimeInterval
    public let incomingStartSeconds: TimeInterval

    public init(
        mode: DJTransitionMode,
        durationSeconds: TimeInterval,
        incomingInitialRate: Float,
        useBassSwap: Bool,
        beatAlignmentDelaySeconds: TimeInterval,
        incomingStartSeconds: TimeInterval = 0
    ) {
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.incomingInitialRate = incomingInitialRate
        self.useBassSwap = useBassSwap
        self.beatAlignmentDelaySeconds = beatAlignmentDelaySeconds
        self.incomingStartSeconds = incomingStartSeconds
    }
}

/// Deterministic DJ mix planner selecting blend duration, tempo rate match, beat alignment, and bass swap curve.
public enum DJTransitionPlanner {
    public static let minBeatConfidence: Double = 0.25
    public static let maxTempoRatioDelta: Double = 0.06

    public static func bassSwapGains(
        progress: Float,
        mode: DJTransitionMode
    ) -> (outgoingLowDb: Float, incomingLowDb: Float) {
        let p = min(max(progress, 0), 1)
        switch mode {
        case .cleanCrossfade:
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

    public static func plan(
        outgoing: TrackAudioFeatures?,
        incoming: TrackAudioFeatures?,
        outgoingPosition: TimeInterval,
        baseCrossfadeDuration: TimeInterval,
        allowIntroSkip: Bool = false
    ) -> DJTransitionPlan {
        guard baseCrossfadeDuration > 0 else {
            return DJTransitionPlan(
                mode: .cleanCrossfade,
                durationSeconds: 0,
                incomingInitialRate: 1.0,
                useBassSwap: false,
                beatAlignmentDelaySeconds: 0,
                incomingStartSeconds: 0
            )
        }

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

            if abs(ratio - 1.0) <= maxTempoRatioDelta {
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

                let period = 60.0 / targetBPM
                let rawPhase = (outgoingPosition - outgoing.beatOffsetSeconds)
                    .truncatingRemainder(dividingBy: period)
                let normPhase = rawPhase < 0 ? rawPhase + period : rawPhase
                let timeToNextOutBeat = (period - normPhase)
                    .truncatingRemainder(dividingBy: period)

                let effectiveInStart = incomingStart > 0 ? incomingStart : incoming.leadingSilenceSeconds
                let inPhase = ((incoming.beatOffsetSeconds - effectiveInStart)
                    .truncatingRemainder(dividingBy: period) + period)
                    .truncatingRemainder(dividingBy: period)
                var delay = (timeToNextOutBeat - inPhase).truncatingRemainder(dividingBy: period)
                if delay < 0 {
                    delay += period
                }
                delay = min(min(delay, period), 0.65)

                if resolvedMode == .harmonicBeatBlend {
                    return DJTransitionPlan(
                        mode: .harmonicBeatBlend,
                        durationSeconds: min(max(baseCrossfadeDuration, 8.0), 10.0),
                        incomingInitialRate: Float(ratio),
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart
                    )
                } else {
                    return DJTransitionPlan(
                        mode: .tempoCutBlend,
                        durationSeconds: min(baseCrossfadeDuration, 4.5),
                        incomingInitialRate: Float(ratio),
                        useBassSwap: true,
                        beatAlignmentDelaySeconds: delay,
                        incomingStartSeconds: incomingStart
                    )
                }
            }
        }

        let cleanIncomingStart = resolveIncomingStartSeconds(
            mode: .cleanCrossfade,
            outgoing: outgoing,
            incoming: incoming,
            allowIntroSkip: allowIntroSkip
        )
        return DJTransitionPlan(
            mode: .cleanCrossfade,
            durationSeconds: min(baseCrossfadeDuration, 4.5),
            incomingInitialRate: 1.0,
            useBassSwap: false,
            beatAlignmentDelaySeconds: 0,
            incomingStartSeconds: cleanIncomingStart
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
        crossfadeEnabled: Bool,
        configuredDuration: TimeInterval,
        skipSameAlbum: Bool,
        isDJModeActive: Bool,
        currentTrack: Track?,
        nextTrack: Track?
    ) -> TimeInterval {
        if !isDJModeActive && !crossfadeEnabled {
            return 0
        }
        if !isDJModeActive && skipSameAlbum && Track.isSameAlbum(currentTrack, nextTrack) {
            return 0
        }
        return min(max(configuredDuration, 1.0), 12.0)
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
