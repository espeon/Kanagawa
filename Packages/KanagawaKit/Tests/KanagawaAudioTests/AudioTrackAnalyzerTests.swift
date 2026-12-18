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
    #expect(loaded?.analysisVersion == TrackAudioFeatures.currentAnalysisVersion)

    // Stale v1 cached entries are invalidated automatically so updated analysis rules re-run.
    let staleURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("kanagawa-features-stale-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: staleURL) }
    let stalePayload = """
    {"stale_track":{"trackID":"stale_track","bpm":117.4,"beatConfidence":0.78,"beatOffsetSeconds":0.1,"leadingSilenceSeconds":0,"mixInSeconds":30.8,"analyzedAt":0}}
    """.data(using: .utf8)!
    try? stalePayload.write(to: staleURL, options: .atomic)
    let staleReader = TrackAudioFeaturesCache(fileURL: staleURL, maxEntries: 10)
    #expect(await staleReader.features(for: "stale_track") == nil)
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
    #expect(swapStart.incomingLowDb == -20)

    let swapMid = DJTransitionPlanner.bassSwapGains(progress: 0.50, mode: .harmonicBeatBlend)
    #expect(abs(swapMid.outgoingLowDb - (-10.0)) < 0.05)
    #expect(abs(swapMid.incomingLowDb - (-10.0)) < 0.05)

    let swapEnd = DJTransitionPlanner.bassSwapGains(progress: 1.0, mode: .harmonicBeatBlend)
    #expect(swapEnd.outgoingLowDb == -20)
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

    // 2. Adventurous tempo bridge (~9% delta, 120 -> 132) stays beat-matched; wider gap (~13%, 120 -> 138) picks filterSweep.
    let in132 = TrackAudioFeatures(
        trackID: "in132",
        bpm: 132,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let bridgedPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in132,
        outgoingPosition: 120,
        baseCrossfadeDuration: 8,
        allowCreativeEffects: true
    )
    #expect(bridgedPlan.mode == .harmonicBeatBlend)
    #expect(bridgedPlan.outgoingTargetRate >= 1.02 && bridgedPlan.outgoingTargetRate <= 1.04)
    #expect(bridgedPlan.incomingInitialRate >= 0.92 && bridgedPlan.incomingInitialRate < 0.96)

    let in138 = TrackAudioFeatures(
        trackID: "in138",
        bpm: 138,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0
    )
    let sweepPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in138,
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
    #expect(echoPlan.durationSeconds >= 4.8 && echoPlan.durationSeconds <= 5.8)
    #expect(echoPlan.echoDelayTimeSeconds >= 0.22 && echoPlan.echoDelayTimeSeconds <= 0.45)
    let echoMid = DJTransitionPlanner.mixFrame(progress: 0.48, plan: echoPlan)
    #expect(echoMid.outgoingGain == 0.0)
    #expect(echoMid.outgoingDelayWetMix >= 35.0 && echoMid.outgoingDelayWetMix <= 42.0)
    #expect((echoMid.outgoingHighPassHz ?? 0) > 25 && (echoMid.outgoingHighPassHz ?? 9999) <= 900)
    // FX tail decays gradually across p=0.55->1.0 instead of holding peak and chopping at EOF.
    let echoTail = DJTransitionPlanner.mixFrame(progress: 0.85, plan: echoPlan)
    #expect(echoTail.outgoingGain == 0.0)
    #expect(echoTail.outgoingDelayWetMix > 5.0 && echoTail.outgoingDelayWetMix < echoMid.outgoingDelayWetMix)
    let echoEnd = DJTransitionPlanner.mixFrame(progress: 1.0, plan: echoPlan)
    #expect(echoEnd.outgoingDelayWetMix == 0.0)
    #expect(echoEnd.outgoingReverbWetMix == 0.0)
    let wildEchoPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in90,
        outgoingPosition: 120,
        baseCrossfadeDuration: 8,
        allowCreativeEffects: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(wildEchoPlan.durationSeconds >= 5.5 && wildEchoPlan.durationSeconds <= 6.5)
    #expect(DJTransitionPlanner.mixFrame(progress: 0.48, plan: wildEchoPlan).outgoingDelayWetMix >= 48.0)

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
    #expect(decoded.bodyRMSDB == -18.0)
    #expect(decoded.bodyLowFlux == 0)
    #expect(decoded.mixOutSeconds == 0)
    #expect(decoded.naturalFadeOutSeconds == 0)
    #expect(decoded.outroKind == .none)
    #expect(decoded.beatsPerBar == 4)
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

@Test func outroDetectorHandlesGradualFadePreOutroDipAndLeakyHysteresis() {
    let dur: TimeInterval = 180.0
    let step: TimeInterval = 0.02

    // 1. Gradual ~0.42 dB/s studio fade-out at 20ms packet cadence survives a T-35s..T-32s bridge dip.
    var fadeDetector = OutroSilenceDetector()
    var t = 15.0
    while t < dur - 35.0 {
        fadeDetector.observe(ptsSeconds: t, bufferDuration: step, rmsDB: -12.0, trackDuration: dur, lowBandPulse: 0.12)
        t += step
    }
    // 3-second quiet breakdown right before T-32s must not overwrite body baseline at 50 Hz.
    while t < dur - 32.0 {
        fadeDetector.observe(ptsSeconds: t, bufferDuration: step, rmsDB: -26.0, trackDuration: dur, lowBandPulse: 0.01)
        t += step
    }
    // Silence gap also ignored.
    fadeDetector.observe(ptsSeconds: dur - 33.0, bufferDuration: 0.5, rmsDB: -70.0, trackDuration: dur, lowBandPulse: 0.0)

    // Gradual studio fade from -12.8 dB down at ~0.45 dB/s starting at T-18s (sec 162..176).
    t = 162.0
    while t <= 176.0 {
        let elapsed = t - 162.0
        let ripple = sin(elapsed * 5.0) * 0.15
        let db = Float(-12.8 - 0.45 * elapsed + ripple)
        fadeDetector.observe(ptsSeconds: t, bufferDuration: step, rmsDB: db, trackDuration: dur, lowBandPulse: 0.08)
        t += step
    }
    #expect(fadeDetector.detectedOutroKind == .naturalFadeOut)
    if let start = fadeDetector.detectedOutroStart {
        #expect(start >= 162.0 && start <= 166.0)
    }

    // 2. Same pre-outro dip does not starve beatless outro detection, and a single transient doesn't wipe run duration.
    var beatlessDetector = OutroSilenceDetector()
    t = 15.0
    while t < dur - 35.0 {
        beatlessDetector.observe(ptsSeconds: t, bufferDuration: step, rmsDB: -12.0, trackDuration: dur, lowBandPulse: 0.12)
        t += step
    }
    while t < dur - 32.0 {
        beatlessDetector.observe(ptsSeconds: t, bufferDuration: step, rmsDB: -24.0, trackDuration: dur, lowBandPulse: 0.01)
        t += step
    }

    // Accumulate 2.0s beatless -> 1 transient noisy packet (0.04) -> resume beatless: still triggers cleanly!
    t = 155.0
    while t < 157.0 {
        beatlessDetector.observe(ptsSeconds: t, bufferDuration: 0.25, rmsDB: -15.0, trackDuration: dur, lowBandPulse: 0.01)
        t += 0.25
    }
    #expect(beatlessDetector.detectedOutroStart == nil)
    beatlessDetector.observe(ptsSeconds: 157.0, bufferDuration: 0.05, rmsDB: -15.0, trackDuration: dur, lowBandPulse: 0.04)
    beatlessDetector.observe(ptsSeconds: 157.05, bufferDuration: 0.35, rmsDB: -15.0, trackDuration: dur, lowBandPulse: 0.01)
    beatlessDetector.observe(ptsSeconds: 157.4, bufferDuration: 0.35, rmsDB: -15.0, trackDuration: dur, lowBandPulse: 0.01)
    #expect(beatlessDetector.detectedOutroKind == .beatless)
    #expect(beatlessDetector.detectedOutroStart == 155.0)

    // Sustained strong kick pulse returns -> resets.
    beatlessDetector.observe(ptsSeconds: 158.0, bufferDuration: 0.5, rmsDB: -13.0, trackDuration: dur, lowBandPulse: 0.10)
    #expect(beatlessDetector.detectedOutroStart == nil)
    #expect(beatlessDetector.detectedOutroKind == .none)
}

@Test func audioTrackAnalyzerAnalyzeTailDetectsGradualFadeBeatlessAndHeadAnchoredBaseline() {
    let sampleRate = 24_000.0
    let totalTrackDuration = 180.0
    let tailDuration = 64.0
    let tailStart = totalTrackDuration - tailDuration // 116s

    // Analyze a steady 32s head segment using the same synth parameters so head.bodyRMSDB & head.bodyLowFlux are real.
    func makeSamples(
        duration: Double,
        bodyAmp: Double,
        anchorQuietUntil: Double = 0,
        beatlessAfter: Double? = nil,
        fadeStart: Double? = nil,
        fadeRateDBPerSec: Double = 0.55
    ) -> [Float] {
        let count = Int(sampleRate * duration)
        var samples = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            let inAnchorDip = t < anchorQuietUntil
            let rawAmp = inAnchorDip ? bodyAmp * 0.15 : bodyAmp
            let envDB: Double = if let fs = fadeStart, t >= fs {
                -(fadeRateDBPerSec * (t - fs))
            } else {
                0
            }
            let gain = rawAmp * pow(10.0, envDB / 20.0)
            let pad = sin(2.0 * Double.pi * 261.63 * t) * 0.35 * gain
            samples[i] = Float(pad)
        }

        // Inject 120 BPM low-band kicks where not quiet and not beatless.
        var beatTime = 0.0
        let burstCount = Int(0.06 * sampleRate)
        while beatTime < duration - 0.1 {
            let keepKick = beatTime >= anchorQuietUntil && (beatlessAfter == nil || beatTime < beatlessAfter!)
            if keepKick {
                let startIdx = Int(beatTime * sampleRate)
                let envDB: Double = if let fs = fadeStart, beatTime >= fs {
                    -(fadeRateDBPerSec * (beatTime - fs))
                } else {
                    0
                }
                let kickGain = bodyAmp * pow(10.0, envDB / 20.0) * 0.9
                for k in 0..<burstCount where startIdx + k < count {
                    let dt = Double(k) / sampleRate
                    let decay = exp(-dt * 40.0)
                    let freq = 60.0 + 70.0 * exp(-dt * 50.0)
                    samples[startIdx + k] += Float(kickGain * decay * sin(2.0 * Double.pi * freq * dt))
                }
            }
            beatTime += 0.5
        }
        return samples
    }

    let headSamples = makeSamples(duration: 32.0, bodyAmp: 0.5)
    let head = AudioTrackAnalyzer.analyze(
        monoSamples: headSamples,
        sampleRate: sampleRate,
        trackID: "tail-test"
    )
    #expect(head.bodyRMSDB > -30.0)
    #expect(head.bodyLowFlux > 1.0)

    // 1. Gradual ~0.55 dB/s studio fade-out over the last 18s (rel 46s -> abs 162s).
    let fadeSamples = makeSamples(duration: tailDuration, bodyAmp: 0.5, fadeStart: 46.0, fadeRateDBPerSec: 0.55)
    let fadeTail = AudioTrackAnalyzer.analyzeTail(
        tailMonoSamples: fadeSamples,
        sampleRate: sampleRate,
        tailStartTimeSeconds: tailStart,
        totalTrackDurationSeconds: totalTrackDuration,
        headFeatures: head
    )
    #expect(fadeTail.outroKind == .naturalFadeOut)
    #expect(fadeTail.naturalFadeOutSeconds >= 12.0)
    #expect(fadeTail.mixOutSeconds >= 158.0 && fadeTail.mixOutSeconds <= 166.0)

    // 2. Beatless outro (drums drop at rel 44s -> abs 160s), rescued by head.bodyRMSDB/bodyLowFlux
    //    even though the tail anchor (rel 0..22s) has a quiet bridge!
    let bridgeBeatlessSamples = makeSamples(
        duration: tailDuration,
        bodyAmp: 0.5,
        anchorQuietUntil: 22.0,
        beatlessAfter: 44.0
    )
    let beatlessTail = AudioTrackAnalyzer.analyzeTail(
        tailMonoSamples: bridgeBeatlessSamples,
        sampleRate: sampleRate,
        tailStartTimeSeconds: tailStart,
        totalTrackDurationSeconds: totalTrackDuration,
        headFeatures: head
    )
    #expect(beatlessTail.outroKind == .beatless)
    #expect(beatlessTail.mixOutSeconds >= 158.0 && beatlessTail.mixOutSeconds <= 163.0)

    // 3. Rejects non-tail slice (e.g., 60s head window ending at 60s of a 180s track).
    let nonTail = AudioTrackAnalyzer.analyzeTail(
        tailMonoSamples: fadeSamples,
        sampleRate: sampleRate,
        tailStartTimeSeconds: 12.0,
        totalTrackDurationSeconds: totalTrackDuration,
        headFeatures: head
    )
    #expect(nonTail == .none)
}

@Test func liveBeatPhaseRelockSnapBassSwapAndCreativeTransitionsWork() {
    // 1. LiveBeatPhaseTracker locks onto a drifted kick phase (~0.25s mod 0.5s @ 120 BPM) and ignores beatless tails.
    var tracker = LiveBeatPhaseTracker()
    var t = 180.0
    while t < 186.0 {
        let phase = (t - 0.25).truncatingRemainder(dividingBy: 0.5)
        let norm = phase < 0 ? phase + 0.5 : phase
        let pulse: Float = norm < 0.06 ? 0.14 : 0.02
        tracker.observe(ptsSeconds: t, lowBandPulse: pulse)
        t += 0.02
    }
    let lockedOffset = tracker.estimatedBeatOffsetSeconds(bpm: 120.0)
    #expect(lockedOffset != nil)
    if let lockedOffset {
        #expect(abs(lockedOffset - 0.25) < 0.05)
    }

    var beatlessTracker = LiveBeatPhaseTracker()
    t = 180.0
    while t < 186.0 {
        beatlessTracker.observe(ptsSeconds: t, lowBandPulse: 0.02)
        t += 0.02
    }
    #expect(beatlessTracker.estimatedBeatOffsetSeconds(bpm: 120.0) == nil)

    // 2. DJTransitionPlanner honors liveOutgoingBeatOffsetSeconds to re-lock barAlignmentDelaySeconds.
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)  // 8A
    let cMaj = MusicalKey(pitchClass: 0, isMinor: false) // 8B (relative major -> same Camelot 8)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)  // 9A
    let out120 = TrackAudioFeatures(
        trackID: "out_locked",
        bpm: 120,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.65,
        downbeatOffsetSeconds: 0.0
    )
    let in121Adj = TrackAudioFeatures(
        trackID: "in_adj",
        bpm: 120,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.0,
        key: eMin,
        leadingSilenceSeconds: 0,
        energy: 0.50,
        downbeatOffsetSeconds: 0.0
    )
    let unshiftedPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in121Adj,
        outgoingPosition: 180.25, // downbeat at 182.0 -> 1.75s (> 1.6s bar limit, beat at 180.5 -> 0.25s)
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        liveOutgoingBeatOffsetSeconds: 0.25
    )
    // Shifted live offset 0.25 means 180.25 IS on the live downbeat -> barDelay = 0.0!
    #expect(abs(unshiftedPlan.beatAlignmentDelaySeconds) < 0.05)
    #expect(unshiftedPlan.reason.contains("tail-locked"))

    // 3. Bassline tease blend activates on ultra-compatible <3% same-Camelot bangers without vocal clash.
    let inSameKeyBanger = TrackAudioFeatures(
        trackID: "in_tease",
        bpm: 122,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.0,
        key: cMaj,
        leadingSilenceSeconds: 0,
        mixInSeconds: 16.0,
        analyzedDurationSeconds: 60.0,
        energy: 0.72,
        downbeatOffsetSeconds: 0.0,
        introVocalPresence: 0.1
    )
    let teasePlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inSameKeyBanger,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowIntroSkip: true,
        allowCreativeEffects: true
    )
    #expect(teasePlan.mode == .basslineTeaseBlend)
    #expect(teasePlan.durationSeconds >= 12.0 && teasePlan.durationSeconds <= 15.0)
    #expect(teasePlan.reason.contains("bassline tease"))
    let teaseEarly = DJTransitionPlanner.mixFrame(progress: 0.30, plan: teasePlan)
    #expect(teaseEarly.incomingGain > 0.70)
    #expect(teaseEarly.incomingLowDb <= -20.0)
    let teaseLate = DJTransitionPlanner.mixFrame(progress: 0.80, plan: teasePlan)
    #expect(teaseLate.outgoingLowDb <= -20.0)
    #expect(teaseLate.incomingLowDb == 0.0)

    // 4. Dub drop cut activates across >14% BPM jumps when incoming track has a verified high-energy mix-in drop.
    let inDnBDrop = TrackAudioFeatures(
        trackID: "in_dnb",
        bpm: 170,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.0,
        key: eMin,
        leadingSilenceSeconds: 0,
        mixInSeconds: 18.0,
        analyzedDurationSeconds: 60.0,
        energy: 0.78
    )
    let dubPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inDnBDrop,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 5.0,
        allowIntroSkip: true,
        allowCreativeEffects: true
    )
    #expect(dubPlan.mode == .dubDropCut)
    #expect(dubPlan.incomingStartSeconds == 18.0)
    #expect(dubPlan.reason.contains("dub drop cut"))
    let dubPre = DJTransitionPlanner.mixFrame(progress: 0.35, plan: dubPlan)
    #expect(dubPre.outgoingDelayWetMix > 15.0)
    #expect(dubPre.incomingLowDb <= -20.0)
    let dubSlam = DJTransitionPlanner.mixFrame(progress: 0.65, plan: dubPlan)
    #expect(dubSlam.outgoingGain <= 0.01)
    #expect(dubSlam.incomingGain >= 0.99)
    #expect(dubSlam.incomingLowDb == 0.0)

    // 5. Tension lift triggers from low-confidence/beatless outro into an energetic drop, and unsynced modes shield lows.
    let ambientOut = TrackAudioFeatures(
        trackID: "ambient",
        bpm: 110,
        beatConfidence: 0.12,
        beatOffsetSeconds: 0,
        key: nil,
        leadingSilenceSeconds: 0,
        energy: 0.30
    )
    let liftPlan = DJTransitionPlanner.plan(
        outgoing: ambientOut,
        incoming: inDnBDrop,
        outgoingPosition: 140.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingOutroKind: .beatless
    )
    #expect(liftPlan.mode == .tensionLift)
    #expect(liftPlan.reason.contains("tension lift"))
    let liftPre = DJTransitionPlanner.mixFrame(progress: 0.30, plan: liftPlan)
    #expect(liftPre.incomingLowDb <= -15.0)
    #expect((liftPre.incomingLowPassHz ?? 20_000) < 10_000)

    let cleanShield = DJTransitionPlanner.bassSwapGains(progress: 0.05, mode: .cleanCrossfade)
    #expect(cleanShield.incomingLowDb < -10.0)
    let sweepShield = DJTransitionPlanner.bassSwapGains(progress: 0.10, mode: .filterSweep)
    #expect(sweepShield.incomingLowDb <= -14.0)

    // 6. Boring-outro early cut detection in live OutroSilenceDetector & offline analyzeTail, plus submergeDrop.
    var boringDetector = OutroSilenceDetector()
    let longDur: TimeInterval = 210.0
    for sec in stride(from: 20.0, to: 165.0, by: 1.0) {
        boringDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -10.5, trackDuration: longDur, lowBandPulse: 0.10, vocalPresence: 0.6)
    }
    // At T-36s..T-28s, track drops to flat -15.0 dB with low vocals -> triggers .boring at T-36s.
    for offset in 0..<8 {
        boringDetector.observe(
            ptsSeconds: 174.0 + Double(offset),
            bufferDuration: 1.0,
            rmsDB: -15.0,
            trackDuration: longDur,
            lowBandPulse: 0.06,
            vocalPresence: 0.10
        )
    }
    #expect(boringDetector.detectedOutroKind == .boring)
    #expect(boringDetector.detectedOutroStart == 174.0)

    // Offline analyzeTail detects flat winding-down non-vocal outro plateau as .boring.
    let sampleRate = 24_000.0
    let tailDuration = 64.0
    let totalCount = Int(sampleRate * tailDuration)
    var boringTailSamples = [Float](repeating: 0, count: totalCount)
    for i in 0..<totalCount {
        let sec = Double(i) / sampleRate
        let amp: Double = sec < 30.0 ? 0.45 : 0.25 // ~5 dB drop for last 34s
        let tone = sin(2.0 * Double.pi * 110.0 * sec) * amp
        let vocalHarmonic = sec < 30.0 ? sin(2.0 * Double.pi * 700.0 * sec) * 0.25 : 0.0
        boringTailSamples[i] = Float(tone + vocalHarmonic)
    }
    let boringHead = TrackAudioFeatures(
        trackID: "boring_head",
        bpm: 124,
        beatConfidence: 0.7,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.65,
        bodyRMSDB: -10.0,
        bodyLowFlux: 0.1
    )
    let boringTail = AudioTrackAnalyzer.analyzeTail(
        tailMonoSamples: boringTailSamples,
        sampleRate: sampleRate,
        tailStartTimeSeconds: 150.0,
        totalTrackDurationSeconds: 214.0,
        headFeatures: boringHead
    )
    #expect(boringTail.outroKind == .boring)
    #expect(boringTail.mixOutSeconds >= 175.0 && boringTail.mixOutSeconds <= 185.0)

    // Adjacent compatible key + 5% delta also unlocks basslineTeaseBlend.
    let in5PctAdj = TrackAudioFeatures(
        trackID: "in_5pct",
        bpm: 126,
        beatConfidence: 0.65,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0,
        energy: 0.68,
        introVocalPresence: 0.1
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out120,
            incoming: in5PctAdj,
            outgoingPosition: 180,
            baseCrossfadeDuration: 8,
            allowCreativeEffects: true
        ).mode == .basslineTeaseBlend
    )

    // Wide BPM jump (>16%) into cold beat-1 instrumental drop triggers 8-beat bar-aligned submergeDrop (underwater LPF pull-back into Beat 5 drop).
    let inColdBanger = TrackAudioFeatures(
        trackID: "in_cold",
        bpm: 170,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0.05,
        mixInSeconds: 0,
        energy: 0.78
    )
    let submergePlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inColdBanger,
        outgoingPosition: 180,
        baseCrossfadeDuration: 5,
        allowIntroSkip: true,
        allowCreativeEffects: true
    )
    #expect(submergePlan.mode == .submergeDrop)
    #expect(abs(submergePlan.durationSeconds - 4.0) < 0.01) // 8 beats @ 120 BPM = 4.0s (drop lands on beat 5 @ p=0.50)
    #expect(submergePlan.reason.contains("submerge drop"))
    let submergeMid = DJTransitionPlanner.mixFrame(progress: 0.46, plan: submergePlan)
    #expect((submergeMid.outgoingLowPassHz ?? 20_000) < 550)
    #expect(submergeMid.outgoingRate == 1.0)
    #expect(submergeMid.outgoingPitchCents == 0.0)
    #expect(submergeMid.outgoingDelayWetMix > 15)
    #expect(submergeMid.outgoingReverbWetMix > 15)
    let submergeDrop = DJTransitionPlanner.mixFrame(progress: 0.52, plan: submergePlan)
    #expect(submergeDrop.outgoingGain == 0.0)
    #expect(submergeDrop.incomingGain >= 0.99)
    #expect(submergeDrop.incomingLowDb == 0.0)
    let submergeDone = DJTransitionPlanner.mixFrame(progress: 0.90, plan: submergePlan)
    #expect(submergeDone.outgoingGain == 0.0)
    #expect(submergeDone.incomingGain == 1.0)
    #expect(submergeDone.outgoingDelayWetMix == 0.0)

    // Vocal-heavy opener should not trigger submergeDrop (routes to smashCutOnTheOne instead).
    let inVocalOpener = TrackAudioFeatures(
        trackID: "in_vocal_opener",
        bpm: 170,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0.05,
        mixInSeconds: 0,
        energy: 0.78,
        introVocalPresence: 0.85
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out120,
            incoming: inVocalOpener,
            outgoingPosition: 180,
            baseCrossfadeDuration: 5,
            allowIntroSkip: true,
            allowCreativeEffects: true
        ).mode == .smashCutOnTheOne
    )

    // Quiet or fading live tails must suppress deliberate cuts (submergeDrop / dubDropCut / loopRollDrop / smashCutOnTheOne).
    var quietTailDetector = OutroSilenceDetector()
    for sec in stride(from: 20.0, to: 150.0, by: 1.0) {
        quietTailDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -11.0, trackDuration: 180.0, lowBandPulse: 0.12)
    }
    #expect(!quietTailDetector.isTailQuietOrFading)
    for sec in stride(from: 170.0, to: 174.0, by: 1.0) {
        quietTailDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -21.0, trackDuration: 180.0, lowBandPulse: 0.04)
    }
    #expect(quietTailDetector.isTailQuietOrFading)
    let quietTailPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inColdBanger,
        outgoingPosition: 175.0,
        baseCrossfadeDuration: 5.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingIsQuietOrFading: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(quietTailPlan.mode != .submergeDrop && quietTailPlan.mode != .loopRollDrop && quietTailPlan.mode != .dubDropCut && quietTailPlan.mode != .smashCutOnTheOne)

    // 6s leading silence on incoming skips via incomingStartSeconds even outside smashCutOnTheOne/allowIntroSkip, and quiet outro shortens fade-in.
    let inSixSecSilence = TrackAudioFeatures(trackID: "in_6s_silence", bpm: 100.0, beatConfidence: 0.75, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 6.0, energy: 0.65)
    let skipSilencePlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inSixSecSilence,
        outgoingPosition: 175.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: false,
        allowCreativeEffects: true,
        outgoingOutroKind: .quiet,
        outgoingIsQuietOrFading: true
    )
    #expect(skipSilencePlan.incomingStartSeconds == 6.0)
    #expect(skipSilencePlan.durationSeconds <= 2.0)
}

@Test func beatLoopRecorderBuildsSeamlessOneBarLoopAndRejectsSilence() throws {
    let format = try #require(
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)
    )
    var recorder = BeatLoopRecorder()

    // Feed 4.0s of 120 BPM harmonic tone followed by 0.3s trailing silence.
    let totalFrames = 48_000 * 4 + Int(0.3 * 48_000)
    let chunkSize = 4_800
    var cursor = 0
    while cursor < totalFrames {
        let count = min(chunkSize, totalFrames - cursor)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buf.frameLength = AVAudioFrameCount(count)
        let left = try #require(buf.floatChannelData?[0])
        let right = try #require(buf.floatChannelData?[1])
        for i in 0..<count {
            let sampleIdx = cursor + i
            let t = Double(sampleIdx) / 48_000.0
            let amp: Float = sampleIdx < 48_000 * 4 ? 0.35 : 0.0
            let val = amp * sin(Float(2.0 * Double.pi * 110.0 * t))
            left[i] = val
            right[i] = val * 0.9
        }
        recorder.append(buf, ptsSeconds: 180.0 + Double(cursor) / 48_000.0)
        cursor += count
    }

    let loopBuffer = try #require(recorder.buildLoopBuffer(bpm: 120.0, beatOffsetSeconds: 0.0))
    #expect(loopBuffer.frameLength == 96_000) // 1 bar (4 beats) @ 120 BPM = 2.0s
    #expect(loopBuffer.format.channelCount == 2)

    let outLeft = try #require(loopBuffer.floatChannelData?[0])
    let seamJump = abs(outLeft[Int(loopBuffer.frameLength) - 1] - outLeft[0])
    #expect(seamJump < 0.02)

    // Pure silence must never return a loop buffer.
    var silentRecorder = BeatLoopRecorder()
    let silentBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000))
    silentBuf.frameLength = 96_000
    silentRecorder.append(silentBuf, ptsSeconds: 10.0)
    silentRecorder.append(silentBuf, ptsSeconds: 12.0)
    #expect(silentRecorder.buildLoopBuffer(bpm: 120.0, beatOffsetSeconds: 0.0) == nil)
}

@Test func coreMLBeatTrackerMelExtractionCombScoringThreeQuarterBarAlignmentAndInferenceWork() async {
    // 1. Accelerate mel spectrogram extraction resamples 24kHz -> 22.05kHz cleanly with finite non-zero values.
    let rate24k = 24_000.0
    var toneSamples = [Float](repeating: 0, count: Int(rate24k * 32.0))
    for i in 0..<toneSamples.count {
        let t = Double(i) / rate24k
        toneSamples[i] = 0.4 * sin(Float(2.0 * Double.pi * 220.0 * t))
    }
    let mel = CoreMLBeatTracker.extractLogMelFrames(monoSamples: toneSamples, sampleRate: rate24k, startSeconds: 0)
    #expect(mel.count == 1500 * 128)
    #expect(mel.allSatisfy { $0.isFinite && $0 >= 0 })
    #expect((mel.max() ?? 0) > 1.0)

    // 2. Comb-filter activation scorer detects 128 BPM 4/4 beat & downbeat phase cleanly.
    var beats4 = [Float](repeating: 0.02, count: 1500)
    var downbeats4 = [Float](repeating: 0.02, count: 1500)
    let period128 = 60.0 / 128.0
    for k in 0..<64 {
        let time = 0.1 + Double(k) * period128
        let frame = Int((time * 50.0).rounded())
        guard frame >= 1 && frame < 1499 else { break }
        beats4[frame] = 0.95
        beats4[frame - 1] = 0.45
        beats4[frame + 1] = 0.45
        if k % 4 == 1 {
            downbeats4[frame] = 0.92
        }
    }
    let grid4 = CoreMLBeatTracker.scoreActivations(beatProbs: beats4, downbeatProbs: downbeats4, offsetSeconds: 0)
    #expect(grid4 != nil)
    if let grid4 {
        #expect(abs(grid4.bpm - 128.0) < 0.5)
        #expect(grid4.beatsPerBar == 4)
        #expect(abs(grid4.beatOffsetSeconds - 0.1) < 0.04)
        #expect(abs(grid4.downbeatOffsetSeconds - (0.1 + period128)) < 0.05)
    }

    // 3. Detects 3/4 compound meter cleanly when downbeats land every 3 beats, and planner respects beatsPerBar == 3.
    var beats3 = [Float](repeating: 0.02, count: 1500)
    var downbeats3 = [Float](repeating: 0.02, count: 1500)
    let period150 = 60.0 / 150.0 // 0.4s -> 3 beats/bar = 1.2s bar period
    for k in 1..<74 {
        let frame = Int((Double(k) * period150 * 50.0).rounded())
        guard frame >= 1 && frame < 1499 else { continue }
        beats3[frame] = 0.95
        if k % 3 == 0 {
            downbeats3[frame] = 0.95
        }
    }
    let grid3 = CoreMLBeatTracker.scoreActivations(beatProbs: beats3, downbeatProbs: downbeats3, offsetSeconds: 0)
    #expect(grid3?.beatsPerBar == 3)
    #expect(abs((grid3?.bpm ?? 0) - 150.0) < 0.5)

    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let out34 = TrackAudioFeatures(
        trackID: "out34",
        bpm: 150,
        beatConfidence: 0.85,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        downbeatOffsetSeconds: 0,
        beatsPerBar: 3
    )
    let in34 = TrackAudioFeatures(
        trackID: "in34",
        bpm: 150,
        beatConfidence: 0.85,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        downbeatOffsetSeconds: 0,
        beatsPerBar: 3
    )
    // With 3-beat bars (1.2s), at outgoingPosition = 120.2 -> next downbeat is 121.2 -> delay = 1.0s (within 1.6s).
    let plan34 = DJTransitionPlanner.plan(
        outgoing: out34,
        incoming: in34,
        outgoingPosition: 120.2,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true
    )
    #expect(abs(plan34.beatAlignmentDelaySeconds - 1.0) < 0.05)

    // 4. Flat noise returns nil confidence.
    let flatNoise = [Float](repeating: 0.15, count: 1500)
    #expect(CoreMLBeatTracker.scoreActivations(beatProbs: flatNoise, downbeatProbs: flatNoise) == nil)

    // 5. Real end-to-end CoreML inference + analyzeWithNeuralGrid when BeatThis_small0 is installed locally.
    let tracker = CoreMLBeatTracker.shared
    if await tracker.isModelInstalledLocally() {
        let total = Int(rate24k * 34.0)
        var drumSamples = [Float](repeating: 0, count: total)
        let step124 = 60.0 / 124.0
        let burst = Int(0.08 * rate24k)
        var beatIdx = 0
        var bt = 0.0
        while bt < 33.5 {
            let start = Int(bt * rate24k)
            let isDownbeat = (beatIdx % 4 == 0)
            let gain: Double = isDownbeat ? 0.9 : 0.65
            for k in 0..<burst where start + k < total {
                let dt = Double(k) / rate24k
                let env = exp(-dt * 32.0)
                let freq = isDownbeat ? 70.0 : 120.0
                drumSamples[start + k] += Float(gain * env * sin(2.0 * Double.pi * freq * dt))
            }
            if beatIdx % 4 == 1 || beatIdx % 4 == 3 {
                // Crisp backbeat snare burst
                for k in 0..<Int(0.05 * rate24k) where start + k < total {
                    let dt = Double(k) / rate24k
                    let env = exp(-dt * 45.0)
                    drumSamples[start + k] += Float(0.35 * env * sin(2.0 * Double.pi * 1_800.0 * dt))
                }
            }
            beatIdx += 1
            bt += step124
        }
        let result = await AudioTrackAnalyzer.analyzeWithNeuralGrid(
            monoSamples: drumSamples,
            sampleRate: rate24k,
            trackID: "coreml-124",
            beatTracker: tracker
        )
        #expect(result.features.bpm > 120.0 && result.features.bpm < 128.0)
        #expect(result.features.beatConfidence > 0.25)
    }
}

@Test func indieBandGuardrailsProtectRiffsNaturalFadesAndDriftingTempo() {
    let sampleRate = 24_000.0
    let introDuration = 10.0
    let totalDuration = 34.0
    let totalSamples = Int(sampleRate * totalDuration)
    var riffIntroTrack = [Float](repeating: 0, count: totalSamples)

    // Mid-band melodic riff intro (~440 Hz + 880 Hz at ~-9 dB) followed by 120 BPM drums + bass.
    for i in 0..<totalSamples {
        let t = Double(i) / sampleRate
        riffIntroTrack[i] = Float(0.32 * sin(2.0 * Double.pi * 440.0 * t) + 0.16 * sin(2.0 * Double.pi * 880.0 * t))
    }
    var beatTime = introDuration
    while beatTime < totalDuration - 0.1 {
        let start = Int(beatTime * sampleRate)
        let burst = Int(0.06 * sampleRate)
        for i in 0..<burst where start + i < totalSamples {
            let t = Double(i) / sampleRate
            riffIntroTrack[start + i] += Float(0.75 * exp(-t * 36.0) * sin(2.0 * Double.pi * 85.0 * t))
        }
        beatTime += 0.5
    }
    let riffFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: riffIntroTrack,
        sampleRate: sampleRate,
        trackID: "indie-riff"
    )
    #expect(riffFeatures.mixInSeconds == 0)

    // Quiet Verse 1 vocals (~-25 dB in 0..14s) followed by loud -10 dB drum body must NOT skip Verse 1 via isQuietIntro.
    let verseTotalSamples = Int(sampleRate * 38.0)
    var quietVerseTrack = [Float](repeating: 0, count: verseTotalSamples)
    let verseDropSample = Int(14.0 * sampleRate)
    for i in 0..<verseDropSample {
        let t = Double(i) / sampleRate
        quietVerseTrack[i] = Float(0.065 * sin(2.0 * Double.pi * 620.0 * t) + 0.04 * sin(2.0 * Double.pi * 1_240.0 * t))
    }
    var vt = 14.0
    while vt < 37.9 {
        let start = Int(vt * sampleRate)
        for k in 0..<Int(0.08 * sampleRate) where start + k < verseTotalSamples {
            let dt = Double(k) / sampleRate
            quietVerseTrack[start + k] += Float(0.80 * exp(-dt * 28.0) * sin(2.0 * Double.pi * 90.0 * dt))
        }
        vt += 0.5
    }
    for i in verseDropSample..<verseTotalSamples {
        let t = Double(i) / sampleRate
        quietVerseTrack[i] += Float(0.28 * sin(2.0 * Double.pi * 620.0 * t))
    }
    let quietVerseFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: quietVerseTrack,
        sampleRate: sampleRate,
        trackID: "quiet-verse-1"
    )
    #expect(quietVerseFeatures.mixInSeconds == 0)

    // Ultra-quiet preamble (0..11s at ~-38 dB) -> quiet Verse 1 vocals (11..25s) -> drums (25..45s): cues ahead of Verse 1 (~8..10s), NOT 0s or 25s!
    let preVerseTotal = Int(sampleRate * 45.0)
    var preVerseTrack = [Float](repeating: 0, count: preVerseTotal)
    let verseOnset = Int(11.0 * sampleRate)
    let drumOnset = Int(25.0 * sampleRate)
    for i in 0..<verseOnset {
        let t = Double(i) / sampleRate
        preVerseTrack[i] = Float(0.015 * sin(2.0 * Double.pi * 220.0 * t))
    }
    for i in verseOnset..<preVerseTotal {
        let t = Double(i) / sampleRate
        let amp: Double = i < drumOnset ? 0.08 : 0.28
        preVerseTrack[i] = Float(amp * sin(2.0 * Double.pi * 620.0 * t) + (amp * 0.5) * sin(2.0 * Double.pi * 1_240.0 * t))
    }
    var pvt = 25.0
    while pvt < 44.9 {
        let start = Int(pvt * sampleRate)
        for k in 0..<Int(0.08 * sampleRate) where start + k < preVerseTotal {
            let dt = Double(k) / sampleRate
            preVerseTrack[start + k] += Float(0.80 * exp(-dt * 28.0) * sin(2.0 * Double.pi * 90.0 * dt))
        }
        pvt += 0.5
    }
    let preVerseFeatures = AudioTrackAnalyzer.analyze(
        monoSamples: preVerseTrack,
        sampleRate: sampleRate,
        trackID: "pre-verse-cue"
    )
    #expect(preVerseFeatures.mixInSeconds >= 7.0 && preVerseFeatures.mixInSeconds <= 11.0)

    // Brief 0.2s transient near bodyRMS - 2.5 does not wipe an active .naturalFadeOut, while sustained >=0.8s recovery does.
    var detector = OutroSilenceDetector()
    let dur: TimeInterval = 180.0
    for sec in 20..<148 {
        detector.observe(ptsSeconds: Double(sec), bufferDuration: 1.0, rmsDB: -12.0, trackDuration: dur, lowBandPulse: 0.10)
    }
    for offset in 0..<12 {
        detector.observe(
            ptsSeconds: 162.0 + Double(offset),
            bufferDuration: 1.0,
            rmsDB: Float(-13.0 - Double(offset) * 0.65),
            trackDuration: dur,
            lowBandPulse: 0.04
        )
    }
    #expect(detector.detectedOutroKind == .naturalFadeOut)
    detector.observe(ptsSeconds: 174.1, bufferDuration: 0.2, rmsDB: -13.5, trackDuration: dur, lowBandPulse: 0.05)
    #expect(detector.detectedOutroKind == .naturalFadeOut)
    detector.observe(ptsSeconds: 174.4, bufferDuration: 0.8, rmsDB: -12.5, trackDuration: dur, lowBandPulse: 0.09)
    #expect(detector.detectedOutroKind == .none)

    // Octave-folded drift and planner guardrails for drifting live drummers and natural fade-outs.
    #expect(abs(TrackAudioFeatures.octaveFoldedBPMDrift(from: 140.0, to: 71.0) - 2.0) < 0.01)

    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)
    let driftingOut = TrackAudioFeatures(
        trackID: "drifting-band",
        bpm: 120.0,
        beatConfidence: 0.72,
        beatOffsetSeconds: 0.0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.70,
        downbeatOffsetSeconds: 0.0,
        tempoDriftBPM: 1.8
    )
    let harmonicIn = TrackAudioFeatures(
        trackID: "harmonic-in",
        bpm: 122.0,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0.0,
        key: eMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0.0,
        introVocalPresence: 0.1
    )
    let driftBlend = DJTransitionPlanner.plan(
        outgoing: driftingOut,
        incoming: harmonicIn,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true
    )
    #expect(driftBlend.mode == .harmonicBeatBlend)
    #expect(driftBlend.durationSeconds <= 5.5)

    // Natural fade-out or drifting live drummer suppresses dubDropCut / submergeDrop -> smooth echoOut.
    let steadyFadeOut = TrackAudioFeatures(
        trackID: "steady-fade-out",
        bpm: 97.4,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0.1,
        key: aMin,
        leadingSilenceSeconds: 0.2,
        energy: 0.69
    )
    let bigJumpDropIn = TrackAudioFeatures(
        trackID: "jump-in",
        bpm: 147.0,
        beatConfidence: 0.85,
        beatOffsetSeconds: 0.0,
        key: eMin,
        leadingSilenceSeconds: 0.1,
        mixInSeconds: 20.0,
        energy: 0.75
    )
    let naturalFadeJumpPlan = DJTransitionPlanner.plan(
        outgoing: steadyFadeOut,
        incoming: bigJumpDropIn,
        outgoingPosition: 230.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingHasNaturalFadeOut: true,
        outgoingOutroKind: .naturalFadeOut
    )
    #expect(naturalFadeJumpPlan.mode == .echoOut)
    #expect(naturalFadeJumpPlan.preserveOutgoingFadeOut)

    let driftingJumpPlan = DJTransitionPlanner.plan(
        outgoing: driftingOut,
        incoming: bigJumpDropIn,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true
    )
    #expect(driftingJumpPlan.mode == .echoOut)
}

@Test func boldAutoMixUnlocksBarDelayKeyBendAggressionSmashCutAndChorusCliff() {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)     // 8A
    let bFlatMin = MusicalKey(pitchClass: 10, isMinor: true) // 3A (1 semitone above aMin -> key clash without bend)
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)     // 9A

    // 1. Sub-150 BPM track waits full barDelay (> 1.6s) to hit downbeat 1 instead of falling back to beat-align.
    let out110 = TrackAudioFeatures(
        trackID: "out110",
        bpm: 110.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0.0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0.0
    )
    let in110 = TrackAudioFeatures(
        trackID: "in110",
        bpm: 110.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0.0,
        key: eMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0.0
    )
    let barPeriod110 = (60.0 / 110.0) * 4.0 // ~2.1818s; position 0.28s -> 1.9018s to next bar
    let longWaitPlan = DJTransitionPlanner.plan(
        outgoing: out110,
        incoming: in110,
        outgoingPosition: 120.28,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(longWaitPlan.reason.contains("bar-aligned"))
    #expect(longWaitPlan.beatAlignmentDelaySeconds > 1.6)
    #expect(longWaitPlan.beatAlignmentDelaySeconds <= barPeriod110 + 0.05)

    // 2. Aggression scaling: 11.5% delta (120 -> 135 BPM) locks in Bold (0.90) with extended bar blend, stays FilterSweep in Chill (0.25).
    let out120 = TrackAudioFeatures(
        trackID: "out120",
        bpm: 120.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.70,
        downbeatOffsetSeconds: 0
    )
    let in135 = TrackAudioFeatures(
        trackID: "in135",
        bpm: 135.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0,
        energy: 0.75,
        downbeatOffsetSeconds: 0
    )
    let chillPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in135,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.chill.aggression
    )
    #expect(chillPlan.mode == .filterSweep)

    let boldTempoPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in135,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(boldTempoPlan.mode == .harmonicBeatBlend)
    let splitTargetBPM = 135.0 * Double(boldTempoPlan.incomingInitialRate)
    let expectedEightBars = 8.0 * (60.0 / splitTargetBPM) * 4.0
    #expect(abs(boldTempoPlan.durationSeconds - expectedEightBars) < 0.05)

    // 3. ±1 semitone key-bending resolves a semitone clash; naked vocals (>=0.60) split ±50c across both decks.
    let inSemitoneClash = TrackAudioFeatures(
        trackID: "in_semitone",
        bpm: 122.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0,
        key: bFlatMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0
    )
    let keyBentPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inSemitoneClash,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(keyBentPlan.mode == .harmonicBeatBlend)
    #expect(keyBentPlan.incomingInitialPitchCents == -100.0 || keyBentPlan.incomingInitialPitchCents == 100.0)
    #expect(keyBentPlan.outgoingTargetPitchCents == 0.0)
    #expect(keyBentPlan.reason.contains("key-bend"))
    #expect(DJTransitionPlanner.mixFrame(progress: 0.5, plan: keyBentPlan).incomingPitchCents == keyBentPlan.incomingInitialPitchCents)

    let inNakedVocalSemitone = TrackAudioFeatures(
        trackID: "in_vocal_semitone",
        bpm: 122.0,
        beatConfidence: 0.80,
        beatOffsetSeconds: 0,
        key: bFlatMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0,
        introVocalPresence: 0.72
    )
    let splitBendPlan = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: inNakedVocalSemitone,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(splitBendPlan.mode == .harmonicBeatBlend)
    #expect(abs(splitBendPlan.incomingInitialPitchCents) == 50.0)
    #expect(splitBendPlan.outgoingTargetPitchCents == -splitBendPlan.incomingInitialPitchCents)
    #expect(splitBendPlan.reason.contains("±0.5st"))
    let splitLateFrame = DJTransitionPlanner.mixFrame(progress: 0.8, plan: splitBendPlan)
    #expect(splitLateFrame.outgoingPitchCents == splitBendPlan.outgoingTargetPitchCents)

    // 4. Punchy drifting-band / low-conf wide jump selects smashCutOnTheOne preserving lead-in hooks and 2.2s bar cap.
    let driftingBand = TrackAudioFeatures(
        trackID: "out_drift",
        bpm: 118.0,
        beatConfidence: 0.70,
        beatOffsetSeconds: 0,
        key: aMin,
        leadingSilenceSeconds: 0,
        energy: 0.72,
        downbeatOffsetSeconds: 0,
        tempoDriftBPM: 1.9
    )
    let coldPunchyIndie = TrackAudioFeatures(
        trackID: "in_cold_indie",
        bpm: 146.0,
        beatConfidence: 0.75,
        beatOffsetSeconds: 0,
        key: eMin,
        leadingSilenceSeconds: 0.30,
        mixInSeconds: 0,
        energy: 0.68,
        downbeatOffsetSeconds: 0
    )
    let smashPlan = DJTransitionPlanner.plan(
        outgoing: driftingBand,
        incoming: coldPunchyIndie,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(smashPlan.mode == .smashCutOnTheOne)
    #expect(abs(smashPlan.incomingStartSeconds - 0.30) < 0.01)
    #expect(smashPlan.reason.contains("smash cut on 1"))
    let preSmash = DJTransitionPlanner.mixFrame(progress: 0.35, plan: smashPlan)
    #expect(preSmash.outgoingGain == 1.0)
    #expect(preSmash.incomingGain == 0.0)
    #expect(preSmash.outgoingDelayWetMix > 10.0)
    let atSmash = DJTransitionPlanner.mixFrame(progress: 0.52, plan: smashPlan)
    #expect(atSmash.incomingGain >= 0.99)
    #expect(atSmash.incomingLowDb == 0.0)

    let lowConfSmashWait = DJTransitionPlanner.plan(
        outgoing: TrackAudioFeatures(trackID: "out_95", bpm: 95.0, beatConfidence: 0.70, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.70, tempoDriftBPM: 1.8),
        incoming: TrackAudioFeatures(trackID: "in_145", bpm: 145.0, beatConfidence: 0.70, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 0.05, energy: 0.68),
        outgoingPosition: 101.2,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(lowConfSmashWait.mode == .smashCutOnTheOne)
    #expect(lowConfSmashWait.beatAlignmentDelaySeconds <= 0.75)

    // 5. Post-chorus energy cliff ignores brief 1s drum fills & Verse 2 windows, triggering only on sustained >=6s chorus + >=30% flux drop.
    var briefFillDetector = OutroSilenceDetector()
    let shortTrackDur: TimeInterval = 90.0
    for sec in stride(from: 15.0, to: 42.0, by: 1.0) {
        briefFillDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -12.0, trackDuration: shortTrackDur, lowBandPulse: 0.10, vocalPresence: 0.5)
    }
    // Single 1s drum fill inside Verse 2 window (< 0.68 * 90 = 61.2s) must NOT arm a chorus cliff.
    briefFillDetector.observe(ptsSeconds: 45.0, bufferDuration: 1.0, rmsDB: -7.5, trackDuration: shortTrackDur, lowBandPulse: 0.14, vocalPresence: 0.5)
    for sec in stride(from: 46.0, to: 54.0, by: 1.0) {
        briefFillDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -12.0, trackDuration: shortTrackDur, lowBandPulse: 0.10, vocalPresence: 0.15)
    }
    #expect(briefFillDetector.detectedOutroKind == .none)

    var cliffDetector = OutroSilenceDetector()
    let cliffDur: TimeInterval = 210.0
    for sec in stride(from: 20.0, to: 164.0, by: 1.0) {
        cliffDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -11.5, trackDuration: cliffDur, lowBandPulse: 0.10, vocalPresence: 0.6)
    }
    // Final chorus peaks at -9.5 dB for 12s before stepping down >=3 dB RMS & >=30% pulse at 176s.
    for sec in stride(from: 164.0, to: 176.0, by: 1.0) {
        cliffDetector.observe(ptsSeconds: sec, bufferDuration: 1.0, rmsDB: -9.5, trackDuration: cliffDur, lowBandPulse: 0.12, vocalPresence: 0.65)
    }
    for offset in 0..<4 {
        cliffDetector.observe(ptsSeconds: 176.0 + Double(offset), bufferDuration: 1.0, rmsDB: -13.2, trackDuration: cliffDur, lowBandPulse: 0.07, vocalPresence: 0.15)
    }
    #expect(cliffDetector.detectedOutroKind == .boring)
    #expect(cliffDetector.detectedOutroStart == 176.0)

    // 6. Tight-BPM key-clashed pair in Bold mode extends tempoCutBlend to 4 bars with brighter, faster incoming presence.
    let abMin = MusicalKey(pitchClass: 8, isMinor: true) // 1A
    let bMin = MusicalKey(pitchClass: 11, isMinor: true) // 10A (3 semitones away -> tempoCutBlend)
    let out117 = TrackAudioFeatures(trackID: "out117", bpm: 117.0, beatConfidence: 0.81, beatOffsetSeconds: 0, key: abMin, leadingSilenceSeconds: 0, energy: 0.74, downbeatOffsetSeconds: 0)
    let in117 = TrackAudioFeatures(trackID: "in117", bpm: 117.0, beatConfidence: 0.89, beatOffsetSeconds: 0, key: bMin, leadingSilenceSeconds: 0, energy: 0.78, downbeatOffsetSeconds: 0)
    let boldCut = DJTransitionPlanner.plan(
        outgoing: out117,
        incoming: in117,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(boldCut.mode == .tempoCutBlend)
    #expect(boldCut.durationSeconds >= 7.5)
    let boldCutEarly = DJTransitionPlanner.mixFrame(progress: 0.25, plan: boldCut)
    #expect(boldCutEarly.outgoingGain == 1.0)
    #expect(boldCutEarly.incomingGain > 0.70)
    #expect((boldCutEarly.incomingLowPassHz ?? 0) >= 6_000)

    // 7. 180 BPM octave-folds 1/8th delay cleanly from 0.167s -> 0.333s (not off-beat 0.22s clamp).
    let out180 = TrackAudioFeatures(trackID: "out180", bpm: 180.0, beatConfidence: 0.78, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.70)
    let in120LowEnergy = TrackAudioFeatures(trackID: "in120_low", bpm: 120.0, beatConfidence: 0.75, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 0, energy: 0.45)
    let octaveEchoPlan = DJTransitionPlanner.plan(
        outgoing: out180,
        incoming: in120LowEnergy,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(octaveEchoPlan.mode == .echoOut)
    #expect(abs(octaveEchoPlan.echoDelayTimeSeconds - (1.0 / 3.0)) < 0.005)

    // 8. Quiet -48 dB tape swells are preserved (not trimmed at -45 dB), while -60 dB silence still trims.
    let fmt = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    let swellBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 2400)!
    swellBuf.frameLength = 2400
    let swellAmp = Float(pow(10.0, -48.0 / 20.0) * sqrt(2.0))
    for i in 0..<2400 {
        swellBuf.floatChannelData![0][i] = swellAmp * sin(2.0 * Float.pi * 220.0 * Float(i) / 24_000.0)
    }
    #expect(!AudioTrackAnalyzer.isSilentBuffer(swellBuf))
    let deadBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 2400)!
    deadBuf.frameLength = 2400
    #expect(AudioTrackAnalyzer.isSilentBuffer(deadBuf))

    // 9. Wide BPM jump into high-energy incoming live band (drift >= 1.2) selects smashCutOnTheOne over echoOut.
    let out95Steady = TrackAudioFeatures(trackID: "out95_steady", bpm: 95.0, beatConfidence: 0.75, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.72)
    let inArchieDrift = TrackAudioFeatures(trackID: "in_archie", bpm: 117.0, beatConfidence: 0.89, beatOffsetSeconds: 0, key: bMin, leadingSilenceSeconds: 0.05, mixInSeconds: 0, energy: 0.78, tempoDriftBPM: 1.6)
    let indieSmashJump = DJTransitionPlanner.plan(
        outgoing: out95Steady,
        incoming: inArchieDrift,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(indieSmashJump.mode == .smashCutOnTheOne)

    // 10. Wild preset unlocks ±2st key-bending & basslineTeaseBlend on instrumental pairs; rejects ±2st when exposed vocals present.
    let fMin = MusicalKey(pitchClass: 5, isMinor: true)     // 4A
    let eFlatMin = MusicalKey(pitchClass: 3, isMinor: true) // 2A (2 semitones apart -> 12A/10A-style ±200c bend)
    let outWildInst = TrackAudioFeatures(trackID: "out_wild_inst", bpm: 120.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: fMin, leadingSilenceSeconds: 0, energy: 0.74, introVocalPresence: 0.90)
    let inWildInst = TrackAudioFeatures(trackID: "in_wild_inst", bpm: 124.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: eFlatMin, leadingSilenceSeconds: 0, energy: 0.76, introVocalPresence: 0.10)
    let wildBentPlan = DJTransitionPlanner.plan(
        outgoing: outWildInst,
        incoming: inWildInst,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.0, // live tail has no vocals -> vocalClash must be false despite introVocalPresence=0.90!
        aggression: DJMixStyle.wild.aggression
    )
    #expect(!wildBentPlan.vocalClashDetected)
    #expect(wildBentPlan.mode == .basslineTeaseBlend)
    #expect(abs(wildBentPlan.incomingInitialPitchCents) == 200.0)

    // 11. True steep energy drops (>= 0.32) trigger cleanTailSegue in bold/wild, while moderate drops (e.g. 0.23) & flat key clashes stay FX/beat-blended.
    let inExposedVocalDrop = TrackAudioFeatures(trackID: "in_exposed_voc_drop", bpm: 120.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0.1, energy: 0.40, introVocalPresence: 0.85)
    let exposedSegue = DJTransitionPlanner.plan(
        outgoing: outWildInst,
        incoming: inExposedVocalDrop,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        outgoingHasNaturalFadeOut: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(exposedSegue.mode == .cleanTailSegue)
    #expect(exposedSegue.incomingInitialRate == 1.0)
    #expect(!exposedSegue.preserveOutgoingFadeOut)
    let segueMid = DJTransitionPlanner.mixFrame(progress: 0.35, plan: exposedSegue)
    #expect(segueMid.incomingLowPassHz == nil)
    #expect(segueMid.incomingLowDb == 0)
    #expect(segueMid.outgoingGain < 0.75)

    // Moderate drop (0.81 -> 0.58 = 0.23 < 0.32) in same key (3B -> 3B) keeps harmonicBeatBlend in bold/wild.
    let out130Loud = TrackAudioFeatures(trackID: "out130_loud", bpm: 130.0, beatConfidence: 0.70, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.81, introVocalPresence: 1.0)
    let in140ModDrop = TrackAudioFeatures(trackID: "in140_mod_drop", bpm: 140.0, beatConfidence: 0.79, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0.05, energy: 0.58, introVocalPresence: 1.0)
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out130Loud,
            incoming: in140ModDrop,
            outgoingPosition: 180.0,
            baseCrossfadeDuration: 6.0,
            allowCreativeEffects: true,
            outgoingVocalPresence: 0.0,
            aggression: DJMixStyle.bold.aggression
        ).mode == .harmonicBeatBlend
    )

    // Without a true energy drop (>= 0.32), bold/wild do NOT override key-clashing tracks into cleanTailSegue (keeps tempoCutBlend), while balanced still does.
    let inExposedSameEnergyClash = TrackAudioFeatures(trackID: "in_exposed_same_e", bpm: 124.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: eFlatMin, leadingSilenceSeconds: 0.1, energy: 0.76, introVocalPresence: 0.85)
    #expect(
        DJTransitionPlanner.plan(
            outgoing: outWildInst,
            incoming: inExposedSameEnergyClash,
            outgoingPosition: 180.0,
            baseCrossfadeDuration: 6.0,
            allowCreativeEffects: true,
            outgoingVocalPresence: 0.0,
            aggression: DJMixStyle.bold.aggression
        ).mode == .tempoCutBlend
    )
    #expect(
        DJTransitionPlanner.plan(
            outgoing: outWildInst,
            incoming: inExposedSameEnergyClash,
            outgoingPosition: 180.0,
            baseCrossfadeDuration: 6.0,
            allowCreativeEffects: true,
            outgoingVocalPresence: 0.0,
            aggression: DJMixStyle.balanced.aggression
        ).mode == .cleanTailSegue
    )

    // Compatible harmonic blend with vocalClash also disables p < 0.70 unity hold on outgoing.
    let harmonicVocClash = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: TrackAudioFeatures(trackID: "in_v_clash", bpm: 120.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.65, introVocalPresence: 0.70),
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.70,
        outgoingHasNaturalFadeOut: true,
        aggression: DJMixStyle.bold.aggression
    )
    #expect(harmonicVocClash.vocalClashDetected)
    #expect(!harmonicVocClash.preserveOutgoingFadeOut)
    #expect(DJTransitionPlanner.mixFrame(progress: 0.40, plan: harmonicVocClash).outgoingGain < 0.90)
}

@Test func wildModeUnlocksLoopRollDropWideTempoSyncAndAggressiveFilterSweeps() throws {
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)      // 8A
    let eMin = MusicalKey(pitchClass: 4, isMinor: true)      // 9A
    let fMaj = MusicalKey(pitchClass: 5, isMinor: false)     // 7B (unbendable from 8A within ±2st)

    // 1. BeatLoopRecorder.buildStutterRollBuffer emits an accelerating ~4.5-beat buffer.
    var recorder = BeatLoopRecorder()
    let sampleRate = 48_000.0
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false))
    for chunk in 0..<8 {
        let frames = Int(0.5 * sampleRate)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buf.frameLength = AVAudioFrameCount(frames)
        for ch in 0..<2 {
            let ptr = buf.floatChannelData![ch]
            for i in 0..<frames {
                let t = Double(i) / sampleRate + Double(chunk) * 0.5
                ptr[i] = Float(0.35 * sin(2.0 * Double.pi * 110.0 * t))
            }
        }
        recorder.append(buf, ptsSeconds: 100.0 + Double(chunk) * 0.5)
    }
    let rollBuf = try #require(recorder.buildStutterRollBuffer(bpm: 120.0, beatOffsetSeconds: 0.0))
    let rollSeconds = Double(rollBuf.frameLength) / sampleRate
    #expect(rollSeconds >= 2.0 && rollSeconds <= 2.5)
    #expect(AudioTrackAnalyzer.rmsDB(of: rollBuf) > -18.0)

    // Quiet trailing fade-out tails (~-32 dB) must be skipped in favor of earlier loud groove, and fast BPM extends via minimumDurationSeconds.
    var tailFadedRecorder = BeatLoopRecorder()
    for chunk in 0..<12 {
        let frames = Int(0.5 * sampleRate)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buf.frameLength = AVAudioFrameCount(frames)
        let amp: Float = chunk < 6 ? 0.35 : 0.028
        for ch in 0..<2 {
            let ptr = buf.floatChannelData![ch]
            for i in 0..<frames {
                let t = Double(i) / sampleRate + Double(chunk) * 0.5
                ptr[i] = amp * Float(sin(2.0 * Double.pi * 110.0 * t))
            }
        }
        tailFadedRecorder.append(buf, ptsSeconds: 150.0 + Double(chunk) * 0.5)
    }
    let fastExtendedRoll = try #require(
        tailFadedRecorder.buildStutterRollBuffer(bpm: 170.0, beatOffsetSeconds: 0.0, minimumDurationSeconds: 2.8)
    )
    #expect(Double(fastExtendedRoll.frameLength) / sampleRate >= 2.8)
    #expect(AudioTrackAnalyzer.rmsDB(of: fastExtendedRoll) > -18.0)

    var allWhisperRecorder = BeatLoopRecorder()
    let whisperBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleRate * 3)))
    whisperBuf.frameLength = AVAudioFrameCount(sampleRate * 3)
    for ch in 0..<2 {
        let ptr = whisperBuf.floatChannelData![ch]
        for i in 0..<Int(sampleRate * 3) {
            ptr[i] = 0.028 * Float(sin(2.0 * Double.pi * 110.0 * Double(i) / sampleRate))
        }
    }
    allWhisperRecorder.append(whisperBuf, ptsSeconds: 180.0)
    #expect(allWhisperRecorder.buildStutterRollBuffer(bpm: 120.0, beatOffsetSeconds: 0.0) == nil)

    // 2. Wild unlocks ±18% two-deck tempo sync (120 -> 140 BPM locks in Wild, falls back to FilterSweep in Bold).
    let out120 = TrackAudioFeatures(trackID: "out120", bpm: 120.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.72)
    let in140 = TrackAudioFeatures(trackID: "in140", bpm: 140.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 0, energy: 0.78)
    #expect(
        DJTransitionPlanner.plan(
            outgoing: out120,
            incoming: in140,
            outgoingPosition: 180.0,
            baseCrossfadeDuration: 8.0,
            allowCreativeEffects: true,
            aggression: DJMixStyle.bold.aggression
        ).mode == .filterSweep
    )
    let wildSynced = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: in140,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(wildSynced.mode == .harmonicBeatBlend)
    #expect(wildSynced.outgoingTargetRate > 1.04)
    #expect(wildSynced.incomingInitialRate < 0.92)

    // 3. Wild triggers loopRollDrop on energetic drop climaxes with unbendable key clash or >25% BPM jump,
    // without over-triggering on flat-energy clashing tracks (like 97 -> 175 E=0.75 -> E=0.76).
    let flat97 = TrackAudioFeatures(trackID: "out97", bpm: 97.0, beatConfidence: 0.94, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.75)
    let flat175 = TrackAudioFeatures(trackID: "in175", bpm: 175.0, beatConfidence: 0.92, beatOffsetSeconds: 0, key: fMaj, leadingSilenceSeconds: 0, energy: 0.76, introVocalPresence: 0.17)
    #expect(
        DJTransitionPlanner.plan(
            outgoing: flat97,
            incoming: flat175,
            outgoingPosition: 180.0,
            baseCrossfadeDuration: 8.0,
            allowCreativeEffects: true,
            aggression: DJMixStyle.wild.aggression
        ).mode == .tempoCutBlend
    )

    let buildVerse = TrackAudioFeatures(trackID: "out_build", bpm: 120.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: aMin, leadingSilenceSeconds: 0, energy: 0.66)
    let dropBanger = TrackAudioFeatures(trackID: "in_drop", bpm: 132.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: fMaj, leadingSilenceSeconds: 0, energy: 0.80, introVocalPresence: 0.1)
    let wildRollClash = DJTransitionPlanner.plan(
        outgoing: buildVerse,
        incoming: dropBanger,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 8.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(wildRollClash.mode == .loopRollDrop)
    let rollBuild = DJTransitionPlanner.mixFrame(progress: 0.62, plan: wildRollClash)
    #expect(rollBuild.outgoingRate > 1.08)
    #expect((rollBuild.outgoingHighPassHz ?? 0) > 1_800)
    #expect(rollBuild.outgoingDelayWetMix >= 40.0)
    let rollDrop = DJTransitionPlanner.mixFrame(progress: 0.75, plan: wildRollClash)
    #expect(rollDrop.incomingGain >= 0.99)
    #expect(rollDrop.incomingLowDb == 0.0)

    let wideClubDrop = TrackAudioFeatures(trackID: "in_172", bpm: 172.0, beatConfidence: 0.80, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 0.05, energy: 0.80, introVocalPresence: 0.1)
    let wildWideRoll = DJTransitionPlanner.plan(
        outgoing: buildVerse,
        incoming: wideClubDrop,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(wildWideRoll.mode == .loopRollDrop)

    // 4. Wild FilterSweep boosts HPF ceiling, bass swap, and echo wash.
    let lowConfIn140 = TrackAudioFeatures(trackID: "in_lowconf_140", bpm: 140.0, beatConfidence: 0.40, beatOffsetSeconds: 0, key: eMin, leadingSilenceSeconds: 0, energy: 0.55)
    let wildSweep = DJTransitionPlanner.plan(
        outgoing: out120,
        incoming: lowConfIn140,
        outgoingPosition: 180.0,
        baseCrossfadeDuration: 6.0,
        allowCreativeEffects: true,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(wildSweep.mode == .filterSweep)
    #expect(wildSweep.reason.contains("wild filter sweep"))
    let sweepLate = DJTransitionPlanner.mixFrame(progress: 0.85, plan: wildSweep)
    #expect((sweepLate.outgoingHighPassHz ?? 0) > 2_000)
    #expect(sweepLate.outgoingReverbWetMix > 10.0)

    // 5. EchoOut tail reverb smoothly decays toward 0 at p=0.85 while incoming 1-bar intro-loop builder checks levels & vocals.
    let wildEchoReverb = DJTransitionPlanner.mixFrame(
        progress: 0.48,
        plan: DJTransitionPlan(
            mode: .echoOut,
            durationSeconds: 6.0,
            incomingInitialRate: 1.0,
            useBassSwap: false,
            beatAlignmentDelaySeconds: 0,
            echoDelayTimeSeconds: 0.30,
            aggression: DJMixStyle.wild.aggression
        )
    )
    #expect(wildEchoReverb.outgoingReverbWetMix >= 18.0)
    let openerFmt = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false))
    let barFrames = Int(2.5 * 48_000)
    let bassIntroBuf = try #require(AVAudioPCMBuffer(pcmFormat: openerFmt, frameCapacity: AVAudioFrameCount(barFrames)))
    bassIntroBuf.frameLength = AVAudioFrameCount(barFrames)
    for ch in 0..<2 {
        let ptr = try #require(bassIntroBuf.floatChannelData?[ch])
        for i in 0..<barFrames {
            let t = Double(i) / 48_000.0
            ptr[i] = 0.30 * sin(2.0 * Float.pi * 80.0 * Float(t))
        }
    }
    let builtIntro = try #require(AudioTrackAnalyzer.buildIncomingIntroLoopBuffer(from: [bassIntroBuf], bpm: 120.0, beatsPerBar: 4))
    #expect(builtIntro.frameLength == 96_000) // 1 bar @ 120 BPM = 2.0s
    #expect(AudioTrackAnalyzer.rmsDB(of: builtIntro) > -18.0)

    // Quiet opener must be rejected instead of looping near-silence into the incoming track.
    let quietIntroBuf = try #require(AVAudioPCMBuffer(pcmFormat: openerFmt, frameCapacity: AVAudioFrameCount(barFrames)))
    quietIntroBuf.frameLength = AVAudioFrameCount(barFrames)
    for ch in 0..<2 {
        let ptr = try #require(quietIntroBuf.floatChannelData?[ch])
        for i in 0..<barFrames {
            ptr[i] = 0.01 * sin(2.0 * Float.pi * 110.0 * Float(i) / 48_000.0)
        }
    }
    #expect(AudioTrackAnalyzer.buildIncomingIntroLoopBuffer(from: [quietIntroBuf], bpm: 120.0, beatsPerBar: 4) == nil)
}

@Test func severeTempoDriftAndBoringOutrosBlockSmashCutOnTheOneAndBarAlignment() {
    let eFlatMaj = MusicalKey(pitchClass: 3, isMinor: false) // 3B? 5B; use eFlat min or bMin cleanly
    let aMin = MusicalKey(pitchClass: 9, isMinor: true)
    let fSharpMin = MusicalKey(pitchClass: 6, isMinor: true)

    // Reproduce 157 BPM (drift=52.1) -> 97 BPM (drift=21.6) pair: non-octave drift must block smashCutOnTheOne and bar-alignment waits.
    let severeDriftOut = TrackAudioFeatures(
        trackID: "out_severe_157",
        bpm: 157.0,
        beatConfidence: 0.91,
        beatOffsetSeconds: 0.1,
        key: aMin,
        leadingSilenceSeconds: 0.0,
        energy: 0.83,
        downbeatOffsetSeconds: 0.1,
        tempoDriftBPM: 52.1
    )
    let severeDriftIn = TrackAudioFeatures(
        trackID: "in_severe_97",
        bpm: 97.0,
        beatConfidence: 0.52,
        beatOffsetSeconds: 0.0,
        key: fSharpMin,
        leadingSilenceSeconds: 0.0,
        energy: 0.83,
        downbeatOffsetSeconds: 0.0,
        tempoDriftBPM: 21.6
    )

    let plan = DJTransitionPlanner.plan(
        outgoing: severeDriftOut,
        incoming: severeDriftIn,
        outgoingPosition: 185.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.41,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(plan.mode == .echoOut)
    #expect(plan.beatAlignmentDelaySeconds == 0.0)
    #expect(!plan.reason.contains("smash cut"))
    #expect(!plan.reason.contains("bar-aligned"))

    // Boring early-outro detection must never emit an abrupt 2s smashCutOnTheOne.
    let steadyOut = TrackAudioFeatures(
        trackID: "out_steady_140",
        bpm: 140.0,
        beatConfidence: 0.88,
        beatOffsetSeconds: 0.0,
        key: aMin,
        leadingSilenceSeconds: 0.0,
        energy: 0.82
    )
    let steadyIn = TrackAudioFeatures(
        trackID: "in_steady_96",
        bpm: 96.0,
        beatConfidence: 0.85,
        beatOffsetSeconds: 0.0,
        key: eFlatMaj,
        leadingSilenceSeconds: 0.0,
        energy: 0.83
    )
    let boringOutPlan = DJTransitionPlanner.plan(
        outgoing: steadyOut,
        incoming: steadyIn,
        outgoingPosition: 170.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingOutroKind: .boring,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(boringOutPlan.mode != .smashCutOnTheOne)

    // Neural grid overwrite replaces noisy vDSP head drift when two windows agree cleanly.
    let clearedNeural = severeDriftOut.withBeatGrid(
        bpm: 157.0,
        beatConfidence: 0.91,
        beatOffsetSeconds: 0.1,
        downbeatOffsetSeconds: 0.1,
        beatsPerBar: 4,
        tempoDriftBPM: 0.0
    )
    #expect(clearedNeural.tempoDriftBPM == 0.0)
}

@Test func coldExposedIncomingVocalsSkipLongBasslineTeaseForTightHarmonicBlend() {
    let fSharpMaj = MusicalKey(pitchClass: 6, isMinor: false) // 2B
    let iconicOutro = TrackAudioFeatures(
        trackID: "out_ywiygi",
        bpm: 129.0,
        beatConfidence: 0.95,
        beatOffsetSeconds: 0.0,
        key: fSharpMaj,
        leadingSilenceSeconds: 0.0,
        mixInSeconds: 0.0,
        energy: 0.81,
        downbeatOffsetSeconds: 0.0,
        introVocalPresence: 0.05
    )
    let coldVocalOpener = TrackAudioFeatures(
        trackID: "in_vocal_opener",
        bpm: 125.0,
        beatConfidence: 0.94,
        beatOffsetSeconds: 0.0,
        key: fSharpMaj,
        leadingSilenceSeconds: 0.0,
        mixInSeconds: 0.0,
        energy: 0.60,
        downbeatOffsetSeconds: 0.0,
        introVocalPresence: 1.00
    )

    let plan = DJTransitionPlanner.plan(
        outgoing: iconicOutro,
        incoming: coldVocalOpener,
        outgoingPosition: 185.0,
        baseCrossfadeDuration: 8.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.08,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(plan.mode == .harmonicBeatBlend)
    #expect(plan.durationSeconds >= 5.5 && plan.durationSeconds <= 8.5)
    #expect(plan.useBassSwap)
}

@Test func vocalClashEchoOutTrimsOverlapAndDelaysIncomingVocals() {
    let dFlatMin = MusicalKey(pitchClass: 1, isMinor: true) // 12A
    let aMaj = MusicalKey(pitchClass: 9, isMinor: false)    // 11B
    let outVocalEnd = TrackAudioFeatures(
        trackID: "out_vocal_end",
        bpm: 118.0,
        beatConfidence: 0.91,
        beatOffsetSeconds: 0.0,
        key: dFlatMin,
        leadingSilenceSeconds: 0.0,
        energy: 0.63,
        introVocalPresence: 0.19
    )
    let inVocalStart = TrackAudioFeatures(
        trackID: "in_vocal_start",
        bpm: 99.0,
        beatConfidence: 0.70,
        beatOffsetSeconds: 0.0,
        key: aMaj,
        leadingSilenceSeconds: 0.0,
        energy: 0.56,
        introVocalPresence: 1.00,
        tempoDriftBPM: 2.3
    )

    let plan = DJTransitionPlanner.plan(
        outgoing: outVocalEnd,
        incoming: inVocalStart,
        outgoingPosition: 185.0,
        baseCrossfadeDuration: 6.0,
        allowIntroSkip: true,
        allowCreativeEffects: true,
        outgoingVocalPresence: 0.65,
        aggression: DJMixStyle.wild.aggression
    )
    #expect(plan.mode == .echoOut)
    #expect(plan.vocalClashDetected)
    #expect(plan.durationSeconds >= 3.8 && plan.durationSeconds <= 4.5)

    let early = DJTransitionPlanner.mixFrame(progress: 0.25, plan: plan)
    #expect(early.incomingGain == 0.0)
    let late = DJTransitionPlanner.mixFrame(progress: 0.65, plan: plan)
    #expect(late.incomingGain > 0.75)
}


