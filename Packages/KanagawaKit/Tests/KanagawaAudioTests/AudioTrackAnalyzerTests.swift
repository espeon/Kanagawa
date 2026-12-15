import AVFAudio
import Foundation
import Testing
@testable import KanagawaAudio
@testable import KanagawaCore

@Test func equalPowerGainsPreserveConstantPowerAcrossFade() {
    for progress in [Float(0.0), 0.25, 0.5, 0.75, 1.0] {
        let gains = AudioEngineController.equalPowerGains(progress: progress)
        let power = gains.outgoing * gains.outgoing + gains.incoming * gains.incoming
        #expect(abs(power - 1.0) < 0.001)
    }
    let start = AudioEngineController.equalPowerGains(progress: 0)
    #expect(abs(start.outgoing - 1.0) < 0.001)
    #expect(abs(start.incoming) < 0.001)
    let end = AudioEngineController.equalPowerGains(progress: 1)
    #expect(abs(end.outgoing) < 0.001)
    #expect(abs(end.incoming - 1.0) < 0.001)
}

@Test func musicalKeyCamelotCodesAndCompatibilityWork() {
    let aMinor = MusicalKey(pitchClass: 9, isMinor: true)
    let cMajor = MusicalKey(pitchClass: 0, isMinor: false)
    let eMinor = MusicalKey(pitchClass: 4, isMinor: true)
    let dMinor = MusicalKey(pitchClass: 2, isMinor: true)
    let gSharpMinor = MusicalKey(pitchClass: 8, isMinor: true)
    let bMajor = MusicalKey(pitchClass: 11, isMinor: false)
    let fSharpMinor = MusicalKey(pitchClass: 6, isMinor: true)

    #expect(aMinor.camelotCode == "8A")
    #expect(cMajor.camelotCode == "8B")
    #expect(eMinor.camelotCode == "9A")
    #expect(dMinor.camelotCode == "7A")
    #expect(gSharpMinor.camelotCode == "1A")
    #expect(bMajor.camelotCode == "1B")

    // Relative major/minor, adjacent keys, and 12<->1 wrap.
    #expect(MusicalKey.areHarmonicallyCompatible(aMinor, cMajor))
    #expect(MusicalKey.areHarmonicallyCompatible(aMinor, eMinor))
    #expect(MusicalKey.areHarmonicallyCompatible(aMinor, dMinor))
    #expect(MusicalKey.areHarmonicallyCompatible(gSharpMinor, MusicalKey(pitchClass: 1, isMinor: true))) // 1A <-> 12A
    #expect(!MusicalKey.areHarmonicallyCompatible(aMinor, fSharpMinor)) // 8A vs 11A
    #expect(!MusicalKey.areHarmonicallyCompatible(cMajor, eMinor)) // 8B vs 9A
}

@Test func audioTrackAnalyzerDetects120BPMAndLeadingSilence() {
    let sampleRate = 24_000.0
    let durationSeconds = 12.0
    let totalSamples = Int(sampleRate * durationSeconds)
    var samples = [Float](repeating: 0, count: totalSamples)

    // First click at 0.5s, then every 0.5s (120 BPM) with 45ms percussive tone burst.
    var beatTime = 0.5
    while beatTime < durationSeconds - 0.1 {
        let startIndex = Int(beatTime * sampleRate)
        let burstCount = Int(0.045 * sampleRate)
        for i in 0..<burstCount where startIndex + i < totalSamples {
            let t = Double(i) / sampleRate
            let env = Float(exp(-t * 45.0))
            let tone = sin(2.0 * Float.pi * 140.0 * Float(t)) + 0.5 * sin(2.0 * Float.pi * 880.0 * Float(t))
            samples[startIndex + i] += 0.6 * env * tone
        }
        beatTime += 0.5
    }

    let features = AudioTrackAnalyzer.analyze(monoSamples: samples, sampleRate: sampleRate, trackID: "click-120")
    #expect(abs(features.bpm - 120.0) < 2.5)
    #expect(features.beatConfidence > 0.25)
    #expect(abs(features.leadingSilenceSeconds - 0.5) < 0.15)
}

@Test func audioTrackAnalyzerDetectsCMajorAndAMinorChords() {
    func chordSamples(frequencies: [Double], durationSeconds: Double = 4.0, sampleRate: Double = 24_000) -> [Float] {
        let count = Int(durationSeconds * sampleRate)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            var val = 0.0
            for f in frequencies {
                val += sin(2.0 * Double.pi * f * t)
            }
            out[i] = Float(val / Double(frequencies.count) * 0.5)
        }
        return out
    }

    // C4 (261.63), E4 (329.63), G4 (392.00)
    let cMajSamples = chordSamples(frequencies: [261.63, 329.63, 392.00])
    let cMajFeatures = AudioTrackAnalyzer.analyze(monoSamples: cMajSamples, sampleRate: 24_000, trackID: "c-maj")
    #expect(cMajFeatures.key == MusicalKey(pitchClass: 0, isMinor: false))
    #expect(cMajFeatures.key?.camelotCode == "8B")

    // A3 (220.00), C4 (261.63), E4 (329.63)
    let aMinSamples = chordSamples(frequencies: [220.00, 261.63, 329.63])
    let aMinFeatures = AudioTrackAnalyzer.analyze(monoSamples: aMinSamples, sampleRate: 24_000, trackID: "a-min")
    #expect(aMinFeatures.key == MusicalKey(pitchClass: 9, isMinor: true))
    #expect(aMinFeatures.key?.camelotCode == "8A")
}

@Test func trackAudioFeaturesCacheRoundTripsToDisk() async {
    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("kanagawa-features-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let features = TrackAudioFeatures(
        trackID: "t123",
        bpm: 132.4,
        beatConfidence: 0.72,
        beatOffsetSeconds: 0.14,
        key: MusicalKey(pitchClass: 9, isMinor: true),
        leadingSilenceSeconds: 0.25
    )

    let writer = TrackAudioFeaturesCache(fileURL: tempURL, maxEntries: 10)
    await writer.store(features)

    let reader = TrackAudioFeaturesCache(fileURL: tempURL, maxEntries: 10)
    let loaded = await reader.features(for: "t123")
    #expect(loaded?.trackID == "t123")
    #expect(loaded?.bpm == 132.4)
    #expect(loaded?.key == MusicalKey(pitchClass: 9, isMinor: true))
}

@Test func djTransitionPlannerSelectsBlendModeAndBassSwapGains() {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)   // 8A
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)   // 9A
    let fSharpMin = MusicalKey(pitchClass: 6, isMinor: true) // 11A

    let outTrack = TrackAudioFeatures(
        trackID: "out",
        bpm: 124,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0.1,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let inHarmonic = TrackAudioFeatures(
        trackID: "in1",
        bpm: 128,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0.05,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let harmonicPlan = DJTransitionPlanner.plan(
        outgoing: outTrack,
        incoming: inHarmonic,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0
    )
    #expect(harmonicPlan.mode == .harmonicBeatBlend)
    #expect(harmonicPlan.useBassSwap)
    #expect(abs(harmonicPlan.incomingInitialRate - Float(124.0 / 128.0)) < 0.005)
    #expect(harmonicPlan.durationSeconds >= 8.0)

    let outHalfTime = TrackAudioFeatures(
        trackID: "out_ht",
        bpm: 70,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let inDoubleTime = TrackAudioFeatures(
        trackID: "in_dt",
        bpm: 140,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let doubleTimePlan = DJTransitionPlanner.plan(
        outgoing: outHalfTime,
        incoming: inDoubleTime,
        outgoingPosition: 120.0,
        baseCrossfadeDuration: 6.0
    )
    #expect(doubleTimePlan.mode == .harmonicBeatBlend)
    #expect(abs(doubleTimePlan.incomingInitialRate - 1.0) < 0.01)

    let inClash = TrackAudioFeatures(
        trackID: "in_clash",
        bpm: 126,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0,
        key: fSharpMin,
        leadingSilenceSeconds: 0
    )
    let clashPlan = DJTransitionPlanner.plan(
        outgoing: outTrack,
        incoming: inClash,
        outgoingPosition: 150.0,
        baseCrossfadeDuration: 6.0
    )
    #expect(clashPlan.mode == .tempoCutBlend)
    #expect(clashPlan.useBassSwap)
    #expect(clashPlan.durationSeconds <= 4.5)

    let inFarBPM = TrackAudioFeatures(
        trackID: "in_far",
        bpm: 90,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let farPlan = DJTransitionPlanner.plan(
        outgoing: outTrack,
        incoming: inFarBPM,
        outgoingPosition: 150.0,
        baseCrossfadeDuration: 6.0
    )
    #expect(farPlan.mode == .cleanCrossfade)
    #expect(farPlan.incomingInitialRate == 1.0)
    #expect(!farPlan.useBassSwap)

    let inLowConf = TrackAudioFeatures(
        trackID: "in_low",
        bpm: 125,
        beatConfidence: 0.1,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let lowConfPlan = DJTransitionPlanner.plan(
        outgoing: outTrack,
        incoming: inLowConf,
        outgoingPosition: 150.0,
        baseCrossfadeDuration: 6.0
    )
    #expect(lowConfPlan.mode == .cleanCrossfade)
    #expect(lowConfPlan.incomingInitialRate == 1.0)
    #expect(!lowConfPlan.useBassSwap)

    let swapStart = DJTransitionPlanner.bassSwapGains(progress: 0.0, mode: .harmonicBeatBlend)
    #expect(swapStart.outgoingLowDb == 0)
    #expect(swapStart.incomingLowDb == -18)

    let swapMid = DJTransitionPlanner.bassSwapGains(progress: 0.525, mode: .harmonicBeatBlend)
    #expect(abs(swapMid.outgoingLowDb - (-9.0)) < 0.05)
    #expect(abs(swapMid.incomingLowDb - (-9.0)) < 0.05)

    let swapEnd = DJTransitionPlanner.bassSwapGains(progress: 1.0, mode: .harmonicBeatBlend)
    #expect(swapEnd.outgoingLowDb == -18)
    #expect(swapEnd.incomingLowDb == 0)
}

@Test func outroSilenceDetectorTriggersInClosingWindowAndResetsOnLoudHit() {
    var detector = OutroSilenceDetector()
    let duration: TimeInterval = 180.0

    // Quiet intro / mid-track dip must be ignored outside closing 20s window.
    detector.observe(ptsSeconds: 5.0, bufferDuration: 2.0, rmsDB: -40.0, trackDuration: duration)
    detector.observe(ptsSeconds: 120.0, bufferDuration: 2.0, rmsDB: -36.0, trackDuration: duration)
    #expect(detector.detectedOutroStart == nil)

    // Brief quiet dip followed by loud hit inside last 20s resets cleanly (false ending).
    detector.observe(ptsSeconds: 162.0, bufferDuration: 1.0, rmsDB: -32.0, trackDuration: duration)
    detector.observe(ptsSeconds: 163.0, bufferDuration: 1.0, rmsDB: -32.0, trackDuration: duration)
    #expect(detector.detectedOutroStart == 162.0)

    detector.observe(ptsSeconds: 164.0, bufferDuration: 0.5, rmsDB: -14.0, trackDuration: duration)
    #expect(detector.detectedOutroStart == nil)

    // Sustained quiet outro triggers at exact onset PTS.
    detector.observe(ptsSeconds: 168.0, bufferDuration: 0.7, rmsDB: -30.0, trackDuration: duration)
    #expect(detector.detectedOutroStart == nil)
    detector.observe(ptsSeconds: 168.7, bufferDuration: 0.7, rmsDB: -31.0, trackDuration: duration)
    #expect(detector.detectedOutroStart == 168.0)
}

@Test func djTransitionPlannerOrdersHarmonicallyAndPreservesUnanalyzed() {
    func track(_ id: String) -> Track {
        Track(id: id, title: "Song \(id)", artist: "Artist \(id)", duration: 200)
    }

    let anchor = TrackAudioFeatures(
        trackID: "anchor",
        bpm: 124,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: MusicalKey(pitchClass: 9, isMinor: true), // 8A
        leadingSilenceSeconds: 0
    )
    let featuresByID: [String: TrackAudioFeatures] = [
        "opener": anchor,
        "clash": TrackAudioFeatures(
            trackID: "clash",
            bpm: 92,
            beatConfidence: 0.8,
            beatOffsetSeconds: 0,
            key: MusicalKey(pitchClass: 6, isMinor: true), // 11A
            leadingSilenceSeconds: 0
        ),
        "smooth1": TrackAudioFeatures(
            trackID: "smooth1",
            bpm: 125,
            beatConfidence: 0.8,
            beatOffsetSeconds: 0,
            key: MusicalKey(pitchClass: 4, isMinor: true), // 9A (adjacent to 8A)
            leadingSilenceSeconds: 0
        ),
        "smooth2": TrackAudioFeatures(
            trackID: "smooth2",
            bpm: 126,
            beatConfidence: 0.8,
            beatOffsetSeconds: 0,
            key: MusicalKey(pitchClass: 11, isMinor: true), // 10A (adjacent to 9A)
            leadingSilenceSeconds: 0
        )
    ]

    // With explicit anchor (next 3 upcoming window): smooth1 -> smooth2 -> clash -> unknown.
    let window = [track("clash"), track("unknown"), track("smooth2"), track("smooth1")]
    let orderedWindow = DJTransitionPlanner.orderHarmonically(
        tracks: window,
        anchor: anchor,
        featuresByID: featuresByID
    )
    #expect(orderedWindow.map(\.id) == ["smooth1", "smooth2", "clash", "unknown"])

    // With anchor == nil: opener stays at index 0, rest reordered relative to opener.
    let fullSet = [track("opener"), track("clash"), track("smooth2"), track("smooth1")]
    let orderedSet = DJTransitionPlanner.orderHarmonically(
        tracks: fullSet,
        anchor: nil,
        featuresByID: featuresByID
    )
    #expect(orderedSet.map(\.id) == ["opener", "smooth1", "smooth2", "clash"])
}

@Test func effectiveCrossfadeDurationHonorsSameAlbumBypassAndDJMode() {
    let albumA1 = Track(id: "t1", title: "One", artist: "Daft Punk", album: "Discovery", albumID: "alb1")
    let albumA2 = Track(id: "t2", title: "Two", artist: "Daft Punk", album: "Discovery", albumID: "alb1")
    let albumB1 = Track(id: "t3", title: "Three", artist: "Justice", album: "Cross", albumID: "alb2")

    #expect(
        DJTransitionPlanner.effectiveCrossfadeDuration(
            crossfadeEnabled: false,
            configuredDuration: 6.0,
            skipSameAlbum: true,
            isDJModeActive: false,
            currentTrack: albumA1,
            nextTrack: albumB1
        ) == 0
    )
    #expect(
        DJTransitionPlanner.effectiveCrossfadeDuration(
            crossfadeEnabled: true,
            configuredDuration: 6.0,
            skipSameAlbum: true,
            isDJModeActive: false,
            currentTrack: albumA1,
            nextTrack: albumA2
        ) == 0
    )
    #expect(
        DJTransitionPlanner.effectiveCrossfadeDuration(
            crossfadeEnabled: true,
            configuredDuration: 6.0,
            skipSameAlbum: false,
            isDJModeActive: false,
            currentTrack: albumA1,
            nextTrack: albumA2
        ) == 6.0
    )
    #expect(
        DJTransitionPlanner.effectiveCrossfadeDuration(
            crossfadeEnabled: true,
            configuredDuration: 7.0,
            skipSameAlbum: true,
            isDJModeActive: false,
            currentTrack: albumA1,
            nextTrack: albumB1
        ) == 7.0
    )
    #expect(
        DJTransitionPlanner.effectiveCrossfadeDuration(
            crossfadeEnabled: false,
            configuredDuration: 6.0,
            skipSameAlbum: true,
            isDJModeActive: true,
            currentTrack: albumA1,
            nextTrack: albumA2
        ) == 6.0
    )
}

@Test func audioTrackAnalyzerDetectsQuietBeatlessIntroAndSteadyTrackNeedsNoSkip() {
    let sampleRate = 24_000.0
    let introDuration = 20.0
    let totalDuration = 45.0
    let totalSamples = Int(sampleRate * totalDuration)
    var introThenDrop = [Float](repeating: 0, count: totalSamples)

    // Quiet beatless pad from 0s..20s (~-32 dBFS).
    let introSamples = Int(introDuration * sampleRate)
    for i in 0..<introSamples {
        let t = Double(i) / sampleRate
        introThenDrop[i] = Float(0.025 * sin(2.0 * Double.pi * 220.0 * t))
    }

    // Punchy 124 BPM beat body from 20s..45s.
    let beatPeriod = 60.0 / 124.0
    var beatTime = introDuration
    while beatTime < totalDuration - 0.1 {
        let startIndex = Int(beatTime * sampleRate)
        let burstCount = Int(0.055 * sampleRate)
        for i in 0..<burstCount where startIndex + i < totalSamples {
            let t = Double(i) / sampleRate
            let env = Float(exp(-t * 38.0))
            let tone = sin(2.0 * Float.pi * 95.0 * Float(t)) + 0.5 * sin(2.0 * Float.pi * 780.0 * Float(t))
            introThenDrop[startIndex + i] += 0.75 * env * tone
        }
        beatTime += beatPeriod
    }

    let dropFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: introThenDrop,
        sampleRate: sampleRate,
        trackID: "intro-then-drop"
    )
    #expect(dropFeatures.analyzedDurationSeconds >= 44.0)
    #expect(dropFeatures.mixInSeconds >= 18.0 && dropFeatures.mixInSeconds <= 22.0)
    #expect(abs(dropFeatures.bpm - 124.0) < 3.0)
    #expect(dropFeatures.beatConfidence > 0.25)

    // Steady 24s 120 BPM groove from 0s should NOT mark an intro skip.
    let steadyDuration = 24.0
    let steadySamplesCount = Int(steadyDuration * sampleRate)
    var steady = [Float](repeating: 0, count: steadySamplesCount)
    var steadyBeat = 0.0
    while steadyBeat < steadyDuration - 0.1 {
        let startIndex = Int(steadyBeat * sampleRate)
        let burstCount = Int(0.05 * sampleRate)
        for i in 0..<burstCount where startIndex + i < steadySamplesCount {
            let t = Double(i) / sampleRate
            let env = Float(exp(-t * 40.0))
            steady[startIndex + i] += 0.7 * env * sin(2.0 * Float.pi * 100.0 * Float(t))
        }
        steadyBeat += 0.5
    }
    let steadyFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: steady,
        sampleRate: sampleRate,
        trackID: "steady-groove"
    )
    #expect(steadyFeatures.mixInSeconds == 0)
}

@Test func djTransitionPlannerAppliesAdaptiveIntroSkipPolicyAndLegacyDecode() throws {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)

    let outgoingGroove = TrackAudioFeatures(
        trackID: "out",
        bpm: 124,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.1,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let incomingLongIntro = TrackAudioFeatures(
        trackID: "in_long",
        bpm: 126,
        beatConfidence: 0.70,
        beatOffsetSeconds: 0.2,
        key: eMin,
        leadingSilenceSeconds: 0,
        mixInSeconds: 22.0,
        analyzedDurationSeconds: 60.0
    )

    // Outside DJ mode (allowIntroSkip == false), intro stays untouched.
    let nonDJPlan = DJTransitionPlanner.plan(
        outgoing: outgoingGroove,
        incoming: incomingLongIntro,
        outgoingPosition: 160,
        baseCrossfadeDuration: 6,
        allowIntroSkip: false
    )
    #expect(nonDJPlan.incomingStartSeconds == 0)

    // Beat-matched DJ mode (less conservative): skips 22s intro.
    let beatMatchPlan = DJTransitionPlanner.plan(
        outgoing: outgoingGroove,
        incoming: incomingLongIntro,
        outgoingPosition: 160,
        baseCrossfadeDuration: 6,
        allowIntroSkip: true
    )
    #expect(beatMatchPlan.mode == .harmonicBeatBlend)
    #expect(beatMatchPlan.incomingStartSeconds == 22.0)

    // Clean crossfade into short 8s intro is skipped conservatively (requires >= 10s), while 18s skips.
    let outgoingFarBPM = TrackAudioFeatures(
        trackID: "out_far",
        bpm: 90,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let incomingShortIntro = TrackAudioFeatures(
        trackID: "in_short",
        bpm: 126,
        beatConfidence: 0.70,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0,
        mixInSeconds: 8.0,
        analyzedDurationSeconds: 60.0
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: outgoingFarBPM,
            incoming: incomingShortIntro,
            outgoingPosition: 160,
            baseCrossfadeDuration: 6,
            allowIntroSkip: true
        ).incomingStartSeconds == 0
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: outgoingFarBPM,
            incoming: incomingLongIntro,
            outgoingPosition: 160,
            baseCrossfadeDuration: 6,
            allowIntroSkip: true
        ).incomingStartSeconds == 22.0
    )

    // Low-confidence ambient incoming track is preserved conservatively.
    let incomingAmbient = TrackAudioFeatures(
        trackID: "in_ambient",
        bpm: 124,
        beatConfidence: 0.15,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0,
        mixInSeconds: 20.0,
        analyzedDurationSeconds: 60.0
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: outgoingGroove,
            incoming: incomingAmbient,
            outgoingPosition: 160,
            baseCrossfadeDuration: 6,
            allowIntroSkip: true
        ).incomingStartSeconds == 0
    )

    // Legacy JSON without mixInSeconds / analyzedDurationSeconds decodes cleanly.
    let legacyJSON = """
    {"trackID":"legacy","bpm":120,"beatConfidence":0.8,"beatOffsetSeconds":0.25,"leadingSilenceSeconds":0.1,"analyzedAt":0}
    """.data(using: .utf8)!
    let decoded = try JSONDecoder().decode(TrackAudioFeatures.self, from: legacyJSON)
    #expect(decoded.trackID == "legacy")
    #expect(decoded.mixInSeconds == 0)
    #expect(decoded.analyzedDurationSeconds == 0)
}

@Test func djTransitionPlannerRespectsCrossfadeModes() {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)

    let outgoing = TrackAudioFeatures(
        trackID: "out",
        bpm: 124,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0.1,
        key: aMin,
        leadingSilenceSeconds: 0.05
    )
    let incoming = TrackAudioFeatures(
        trackID: "in",
        bpm: 126,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0.2,
        key: eMin,
        leadingSilenceSeconds: 0.05,
        mixInSeconds: 14.0,
        analyzedDurationSeconds: 60.0
    )

    let offPlan = DJTransitionPlanner.plan(
        outgoing: outgoing,
        incoming: incoming,
        outgoingPosition: 180,
        baseCrossfadeDuration: 7.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        crossfadeMode: .off
    )
    #expect(offPlan.durationSeconds == 0)

    let timedPlan = DJTransitionPlanner.plan(
        outgoing: outgoing,
        incoming: incoming,
        outgoingPosition: 180,
        baseCrossfadeDuration: 7.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        crossfadeMode: .timed
    )
    #expect(timedPlan.mode == .cleanCrossfade)
    #expect(timedPlan.durationSeconds == 7.0)
    #expect(timedPlan.incomingInitialRate == 1.0)
    #expect(!timedPlan.useBassSwap)
    #expect(timedPlan.beatAlignmentDelaySeconds == 0)
    #expect(timedPlan.incomingStartSeconds == 0)

    let autoPlan = DJTransitionPlanner.plan(
        outgoing: outgoing,
        incoming: incoming,
        outgoingPosition: 180,
        baseCrossfadeDuration: 7.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        crossfadeMode: .auto
    )
    #expect(autoPlan.mode == .harmonicBeatBlend)
    #expect(autoPlan.useBassSwap)
    #expect(autoPlan.incomingStartSeconds == 14.0)
    #expect(abs(autoPlan.incomingInitialRate - 1.0) > 0.001)
}

@Test func djTransitionPlannerConservativeCreativeModesAndMixFramesWork() {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)

    // 1. Harmonic blend with creative mode splits the difference between decks.
    let out120 = TrackAudioFeatures(
        trackID: "out120",
        bpm: 120,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let in126 = TrackAudioFeatures(
        trackID: "in126",
        bpm: 126,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let splitPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in126,
        outgoingPosition: 120,
        baseCrossfadeDuration: 8,
        allowCreativeEffects: true
    )
    #expect(splitPlan.mode == .harmonicBeatBlend)
    #expect(!splitPlan.reason.isEmpty)
    #expect(splitPlan.outgoingTargetRate > 1.0 && splitPlan.outgoingTargetRate <= 1.03)
    #expect(splitPlan.incomingInitialRate < 1.0 && splitPlan.incomingInitialRate > Float(120.0 / 126.0))
    let lockedOutBPM = 120.0 * Double(splitPlan.outgoingTargetRate)
    let lockedInBPM = 126.0 * Double(splitPlan.incomingInitialRate)
    #expect(abs(lockedOutBPM - lockedInBPM) < 0.25)

    let midBlendFrame = DJTransitionPlanner.mixFrame(progress: 0.65, plan: splitPlan)
    #expect(midBlendFrame.outgoingMidDb < 0 && midBlendFrame.outgoingMidDb >= -3.5)
    #expect(midBlendFrame.outgoingDelayWetMix == 0)
    #expect(midBlendFrame.outgoingHighPassHz == nil)

    // 2. Moderate BPM delta (~10%) picks conservative filterSweep when creative effects enabled.
    let in132 = TrackAudioFeatures(
        trackID: "in132",
        bpm: 132,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let sweepPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in132,
        outgoingPosition: 120,
        baseCrossfadeDuration: 8,
        allowCreativeEffects: true
    )
    #expect(sweepPlan.mode == .filterSweep)
    #expect(sweepPlan.reason.contains("filter sweep"))
    let sweepMid = DJTransitionPlanner.mixFrame(progress: 0.6, plan: sweepPlan)
    #expect((sweepMid.outgoingHighPassHz ?? 0) > 100 && (sweepMid.outgoingHighPassHz ?? 9999) <= 1400)
    #expect((sweepMid.incomingLowPassHz ?? 0) >= 1600 && (sweepMid.incomingLowPassHz ?? 0) <= 18000)

    // 3. Large BPM jump (>14%) with confident outgoing beat picks conservative echoOut.
    let in90 = TrackAudioFeatures(
        trackID: "in90",
        bpm: 90,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let echoPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in90,
        outgoingPosition: 120,
        baseCrossfadeDuration: 8,
        allowCreativeEffects: true
    )
    #expect(echoPlan.mode == .echoOut)
    #expect(echoPlan.reason.contains("echo-out"))
    #expect(echoPlan.echoDelayTimeSeconds >= 0.22 && echoPlan.echoDelayTimeSeconds <= 0.45)
    let echoMid = DJTransitionPlanner.mixFrame(progress: 0.55, plan: echoPlan)
    #expect(echoMid.outgoingDelayWetMix > 0 && echoMid.outgoingDelayWetMix <= 26.0)
    #expect((echoMid.outgoingHighPassHz ?? 0) > 25 && (echoMid.outgoingHighPassHz ?? 9999) <= 900)

    // 4. Creative effects disabled leaves both as plain cleanCrossfade.
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out120,
            incoming: in132,
            outgoingPosition: 120,
            baseCrossfadeDuration: 8,
            allowCreativeEffects: false
        ).mode == .cleanCrossfade
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out120,
            incoming: in90,
            outgoingPosition: 120,
            baseCrossfadeDuration: 8,
            allowCreativeEffects: false
        ).mode == .cleanCrossfade
    )
}

@Test func outroDetectorBeatlessDropVocalClashDownbeatAndEnergyArcWork() throws {
    // 1. Beatless outro detector triggers when kick pulse drops in last 28s, resets if drums return.
    var detector = OutroSilenceDetector()
    let dur: TimeInterval = 180
    for sec in stride(from: 20.0, through: 100.0, by: 5.0) {
        detector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -14.0, trackDuration: dur, lowBandPulse: 0.12)
    }
    #expect(detector.detectedOutroStart == nil)

    detector.observe(ptsSeconds: 156.0, bufferDuration: 1.5, rmsDB: -16.0, trackDuration: dur, lowBandPulse: 0.01)
    #expect(detector.detectedOutroStart == nil)
    detector.observe(ptsSeconds: 157.5, bufferDuration: 1.5, rmsDB: -16.0, trackDuration: dur, lowBandPulse: 0.01)
    #expect(detector.detectedOutroStart == 156.0)

    // False break: drums return strong -> resets.
    detector.observe(ptsSeconds: 159.0, bufferDuration: 1.0, rmsDB: -14.0, trackDuration: dur, lowBandPulse: 0.10)
    #expect(detector.detectedOutroStart == nil)

    // 2. Vocal-clash avoidance shortens harmonic blend & deepens outgoing mid pocket to -5.5 dB.
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let out120 = TrackAudioFeatures(
        trackID: "out_vocal",
        bpm: 120,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        downbeatOffsetSeconds: 0.2
    )
    let inVocal = TrackAudioFeatures(
        trackID: "in_vocal",
        bpm: 120,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        downbeatOffsetSeconds: 0,
        introVocalPresence: 0.72
    )
    let clashPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inVocal,
        outgoingPosition: 101.2, // bar downbeats at 100.2, 102.2 -> delay = 1.0s
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.65
    )
    #expect(clashPlan.mode == .harmonicBeatBlend)
    #expect(clashPlan.vocalClashDetected)
    #expect(clashPlan.durationSeconds <= 4.0)
    #expect(abs(clashPlan.beatAlignmentDelaySeconds - 1.0) < 0.05)
    #expect(!clashPlan.reason.isEmpty)
    #expect(clashPlan.reason.contains("vocal clash avoided"))

    let clashEndFrame = DJTransitionPlanner.mixFrame(progress: 1.0, plan: clashPlan)
    #expect(abs(clashEndFrame.outgoingMidDb - (-5.5)) < 0.05)

    // 3. Energy arc breaks ties smoothly when BPM and key are identical.
    let anchor = TrackAudioFeatures(
        trackID: "anchor",
        bpm: 124,
        beatConfidence: 0.8,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.35
    )
    let chillLift = Track(id: "lift", title: "Lift", artist: "A")
    let bangerJump = Track(id: "jump", title: "Jump", artist: "B")
    let ordered = DJTransitionPlanner.orderHarmonically(
        tracks: [bangerJump, chillLift],
        anchor: anchor,
        featuresByID: [
            "lift": TrackAudioFeatures(
                trackID: "lift",
                bpm: 124,
                beatConfidence: 0.8,
                beatOffsetSeconds: 0,
                key: aMin,
                leadingSilenceSeconds: 0,
                energy: 0.45
            ),
            "jump": TrackAudioFeatures(
                trackID: "jump",
                bpm: 124,
                beatConfidence: 0.8,
                beatOffsetSeconds: 0,
                key: aMin,
                leadingSilenceSeconds: 0,
                energy: 0.92
            )
        ]
    )
    #expect(ordered.map(\.id) == ["lift", "jump"])

    // 4. Legacy JSON without new fields decodes with sensible defaults.
    let legacyJSON = """
    {"trackID":"legacy2","bpm":120,"beatConfidence":0.8,"beatOffsetSeconds":0,"leadingSilenceSeconds":0,"analyzedAt":0}
    """.data(using: .utf8)!
    let decoded = try JSONDecoder().decode(TrackAudioFeatures.self, from: legacyJSON)
    #expect(decoded.energy == 0.5)
    #expect(decoded.downbeatOffsetSeconds == 0)
    #expect(decoded.introVocalPresence == 0)
    #expect(decoded.naturalFadeInSeconds == 0)
}

@Test func naturalFadeInAndFadeOutDetectionAvoidsDoubleFading() {
    // 1. Smooth 6s natural fade-in (-30 dB -> -8 dB) is preserved (mixInSeconds == 0).
    let sampleRate = 24_000.0
    let totalDuration = 24.0
    let totalSamples = Int(sampleRate * totalDuration)
    var fadeInTrack = [Float](repeating: 0, count: totalSamples)
    for i in 0..<totalSamples {
        let t = Double(i) / sampleRate
        let db = t < 6.0 ? (-30.0 + 22.0 * (t / 6.0)) : -8.0
        let amp = pow(10.0, db / 20.0)
        fadeInTrack[i] = Float(amp * sin(2.0 * Double.pi * 220.0 * t))
    }
    let fadeInFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: fadeInTrack,
        sampleRate: sampleRate,
        trackID: "natural-fade-in"
    )
    #expect(fadeInFeatures.naturalFadeInSeconds >= 4.0 && fadeInFeatures.naturalFadeInSeconds <= 8.0)
    #expect(fadeInFeatures.mixInSeconds == 0)

    // 2. Slope-based natural fade-out triggers well before -28 dB and resets on loud chorus return.
    var outroDetector = OutroSilenceDetector()
    let dur: TimeInterval = 180.0
    for sec in stride(from: 20.0, through: 100.0, by: 5.0) {
        outroDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -12.0, trackDuration: dur)
    }
    #expect(outroDetector.detectedOutroKind == .none)

    outroDetector.observe(ptsSeconds: 160.0, bufferDuration: 1.0, rmsDB: -16.0, trackDuration: dur)
    outroDetector.observe(ptsSeconds: 161.0, bufferDuration: 1.0, rmsDB: -18.5, trackDuration: dur)
    outroDetector.observe(ptsSeconds: 162.0, bufferDuration: 1.0, rmsDB: -21.0, trackDuration: dur)
    outroDetector.observe(ptsSeconds: 163.0, bufferDuration: 1.0, rmsDB: -23.5, trackDuration: dur)
    #expect(outroDetector.detectedOutroKind == .naturalFadeOut)
    #expect(outroDetector.detectedOutroStart == 160.0)

    outroDetector.observe(ptsSeconds: 164.0, bufferDuration: 1.0, rmsDB: -12.0, trackDuration: dur)
    #expect(outroDetector.detectedOutroStart == nil)
    #expect(outroDetector.detectedOutroKind == .none)

    // 3. Planner preserves both fades without double-dipping gain.
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let outFeatures = TrackAudioFeatures(
        trackID: "out_fade",
        bpm: 120,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0
    )
    let inFeatures = TrackAudioFeatures(
        trackID: "in_fade",
        bpm: 120,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        naturalFadeInSeconds: 6.0
    )
    let plan = DJTransitionPlanner.plan(
        outgoing: outFeatures,
        incoming: inFeatures,
        outgoingPosition: 160,
        baseCrossfadeDuration: 6,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingHasNaturalFadeOut: true
    )
    #expect(plan.preserveOutgoingFadeOut)
    #expect(plan.preserveIncomingFadeIn)
    #expect(plan.reason.contains("fadeOut=natural"))
    #expect(plan.reason.contains("fadeIn=6s"))

    let frameAt15 = DJTransitionPlanner.mixFrame(progress: 0.15, plan: plan)
    #expect(frameAt15.incomingGain == 1.0)
    #expect(frameAt15.outgoingGain == 1.0)

    let frameAtMid = DJTransitionPlanner.mixFrame(progress: 0.5, plan: plan)
    #expect(frameAtMid.outgoingGain == 1.0)
    #expect(frameAtMid.incomingGain == 1.0)

    let frameAtEnd = DJTransitionPlanner.mixFrame(progress: 1.0, plan: plan)
    #expect(frameAtEnd.outgoingGain == 0.0)
    #expect(frameAtEnd.incomingGain == 1.0)
}
