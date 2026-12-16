import Foundation

public enum CrossfadeMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case timed
    case auto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "No"
        case .timed: "Timed"
        case .auto: "Auto"
        }
    }
}

public enum DJMixStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case chill
    case balanced
    case bold
    case wild

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chill: "Chill"
        case .balanced: "Balanced"
        case .bold: "Bold"
        case .wild: "Wild"
        }
    }

    public var aggression: Double {
        switch self {
        case .chill: 0.25
        case .balanced: 0.65
        case .bold: 0.90
        case .wild: 1.00
        }
    }
}

/// Musical key detected from audio chromagram profiles, with Camelot wheel mapping.
public struct MusicalKey: Codable, Equatable, Hashable, Sendable {
    /// Pitch class in `0..<12` where `0 = C, 1 = C#, ..., 9 = A, 11 = B`.
    public let pitchClass: Int
    public let isMinor: Bool

    private static let pitchNames = [
        "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
    ]

    private static let majorCamelotNumbers = [
        8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1
    ]

    private static let minorCamelotNumbers = [
        5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10
    ]

    public init(pitchClass: Int, isMinor: Bool) {
        self.pitchClass = ((pitchClass % 12) + 12) % 12
        self.isMinor = isMinor
    }

    public var displayName: String {
        "\(Self.pitchNames[pitchClass]) \(isMinor ? "minor" : "major")"
    }

    public var camelotNumber: Int {
        isMinor ? Self.minorCamelotNumbers[pitchClass] : Self.majorCamelotNumbers[pitchClass]
    }

    public var camelotCode: String {
        "\(camelotNumber)\(isMinor ? "A" : "B")"
    }

    public static func areHarmonicallyCompatible(_ lhs: MusicalKey, _ rhs: MusicalKey) -> Bool {
        if lhs == rhs { return true }
        if lhs.camelotNumber == rhs.camelotNumber { return true }
        guard lhs.isMinor == rhs.isMinor else { return false }
        let diff = abs(lhs.camelotNumber - rhs.camelotNumber)
        return diff == 1 || diff == 11
    }
}

public enum DetectedOutroKind: String, Codable, Equatable, Sendable {
    case none
    case quiet
    case beatless
    case naturalFadeOut
    case boring
}

public struct TrackTailFeatures: Equatable, Sendable {
    public let mixOutSeconds: Double
    public let naturalFadeOutSeconds: Double
    public let outroKind: DetectedOutroKind
    public let tailBPM: Double

    public init(
        mixOutSeconds: Double,
        naturalFadeOutSeconds: Double,
        outroKind: DetectedOutroKind,
        tailBPM: Double = 0
    ) {
        self.mixOutSeconds = mixOutSeconds
        self.naturalFadeOutSeconds = naturalFadeOutSeconds
        self.outroKind = outroKind
        self.tailBPM = tailBPM
    }

    public static let none = TrackTailFeatures(
        mixOutSeconds: 0,
        naturalFadeOutSeconds: 0,
        outroKind: .none,
        tailBPM: 0
    )
}

/// Cached tempo, beat phase, key, and silence metadata analyzed from decoded track PCM.
public struct TrackAudioFeatures: Codable, Equatable, Sendable {
    public static let currentAnalysisVersion = 4

    public let analysisVersion: Int
    public let trackID: String
    public let bpm: Double
    public let beatConfidence: Double
    public let beatOffsetSeconds: Double
    public let key: MusicalKey?
    public let leadingSilenceSeconds: Double
    public let mixInSeconds: Double
    public let analyzedDurationSeconds: Double
    public let energy: Double
    public let downbeatOffsetSeconds: Double
    public let beatsPerBar: Int
    public let introVocalPresence: Double
    public let naturalFadeInSeconds: Double
    public let bodyRMSDB: Double
    public let bodyLowFlux: Double
    public let tempoDriftBPM: Double
    public let tailBPM: Double
    public let mixOutSeconds: Double
    public let naturalFadeOutSeconds: Double
    public let outroKind: DetectedOutroKind
    public let analyzedAt: Date

    public init(
        analysisVersion: Int = TrackAudioFeatures.currentAnalysisVersion,
        trackID: String,
        bpm: Double,
        beatConfidence: Double,
        beatOffsetSeconds: Double,
        key: MusicalKey?,
        leadingSilenceSeconds: Double,
        mixInSeconds: Double = 0,
        analyzedDurationSeconds: Double = 0,
        energy: Double = 0.5,
        downbeatOffsetSeconds: Double = 0,
        beatsPerBar: Int = 4,
        introVocalPresence: Double = 0,
        naturalFadeInSeconds: Double = 0,
        bodyRMSDB: Double = -18.0,
        bodyLowFlux: Double = 0,
        tempoDriftBPM: Double = 0,
        tailBPM: Double = 0,
        mixOutSeconds: Double = 0,
        naturalFadeOutSeconds: Double = 0,
        outroKind: DetectedOutroKind = .none,
        analyzedAt: Date = Date()
    ) {
        self.analysisVersion = analysisVersion
        self.trackID = trackID
        self.bpm = bpm
        self.beatConfidence = beatConfidence
        self.beatOffsetSeconds = beatOffsetSeconds
        self.key = key
        self.leadingSilenceSeconds = leadingSilenceSeconds
        self.mixInSeconds = mixInSeconds
        self.analyzedDurationSeconds = analyzedDurationSeconds
        self.energy = energy
        self.downbeatOffsetSeconds = downbeatOffsetSeconds
        self.beatsPerBar = max(2, beatsPerBar)
        self.introVocalPresence = introVocalPresence
        self.naturalFadeInSeconds = naturalFadeInSeconds
        self.bodyRMSDB = bodyRMSDB
        self.bodyLowFlux = bodyLowFlux
        self.tempoDriftBPM = max(0, tempoDriftBPM)
        self.tailBPM = max(0, tailBPM)
        self.mixOutSeconds = mixOutSeconds
        self.naturalFadeOutSeconds = naturalFadeOutSeconds
        self.outroKind = outroKind
        self.analyzedAt = analyzedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.analysisVersion = try container.decodeIfPresent(Int.self, forKey: .analysisVersion) ?? 1
        self.trackID = try container.decode(String.self, forKey: .trackID)
        self.bpm = try container.decode(Double.self, forKey: .bpm)
        self.beatConfidence = try container.decode(Double.self, forKey: .beatConfidence)
        self.beatOffsetSeconds = try container.decode(Double.self, forKey: .beatOffsetSeconds)
        self.key = try container.decodeIfPresent(MusicalKey.self, forKey: .key)
        self.leadingSilenceSeconds = try container.decode(Double.self, forKey: .leadingSilenceSeconds)
        self.mixInSeconds = try container.decodeIfPresent(Double.self, forKey: .mixInSeconds) ?? 0
        self.analyzedDurationSeconds = try container.decodeIfPresent(Double.self, forKey: .analyzedDurationSeconds) ?? 0
        self.energy = try container.decodeIfPresent(Double.self, forKey: .energy) ?? 0.5
        self.downbeatOffsetSeconds = try container.decodeIfPresent(Double.self, forKey: .downbeatOffsetSeconds) ?? 0
        self.beatsPerBar = max(2, try container.decodeIfPresent(Int.self, forKey: .beatsPerBar) ?? 4)
        self.introVocalPresence = try container.decodeIfPresent(Double.self, forKey: .introVocalPresence) ?? 0
        self.naturalFadeInSeconds = try container.decodeIfPresent(Double.self, forKey: .naturalFadeInSeconds) ?? 0
        self.bodyRMSDB = try container.decodeIfPresent(Double.self, forKey: .bodyRMSDB) ?? -18.0
        self.bodyLowFlux = try container.decodeIfPresent(Double.self, forKey: .bodyLowFlux) ?? 0
        self.tempoDriftBPM = max(0, try container.decodeIfPresent(Double.self, forKey: .tempoDriftBPM) ?? 0)
        self.tailBPM = max(0, try container.decodeIfPresent(Double.self, forKey: .tailBPM) ?? 0)
        self.mixOutSeconds = try container.decodeIfPresent(Double.self, forKey: .mixOutSeconds) ?? 0
        self.naturalFadeOutSeconds = try container.decodeIfPresent(Double.self, forKey: .naturalFadeOutSeconds) ?? 0
        self.outroKind = try container.decodeIfPresent(DetectedOutroKind.self, forKey: .outroKind) ?? .none
        self.analyzedAt = try container.decode(Date.self, forKey: .analyzedAt)
    }

    /// Computes absolute BPM difference after folding half-time/double-time octave candidates against `referenceBPM`.
    public static func octaveFoldedBPMDrift(from referenceBPM: Double, to candidateBPM: Double) -> Double {
        guard referenceBPM > 0, candidateBPM > 0 else { return 0 }
        let octaves = [candidateBPM, candidateBPM * 2.0, candidateBPM * 0.5]
        let nearest = octaves.min { abs($0 - referenceBPM) < abs($1 - referenceBPM) } ?? candidateBPM
        return abs(nearest - referenceBPM)
    }

    public func withBeatGrid(
        bpm: Double,
        beatConfidence: Double,
        beatOffsetSeconds: Double,
        downbeatOffsetSeconds: Double,
        beatsPerBar: Int,
        tempoDriftBPM: Double? = nil
    ) -> TrackAudioFeatures {
        let baseDrift = tempoDriftBPM ?? self.tempoDriftBPM
        let updatedDrift = tailBPM > 0
            ? max(baseDrift, Self.octaveFoldedBPMDrift(from: bpm, to: tailBPM))
            : baseDrift
        return TrackAudioFeatures(
            analysisVersion: analysisVersion,
            trackID: trackID,
            bpm: bpm,
            beatConfidence: beatConfidence,
            beatOffsetSeconds: beatOffsetSeconds,
            key: key,
            leadingSilenceSeconds: leadingSilenceSeconds,
            mixInSeconds: mixInSeconds,
            analyzedDurationSeconds: analyzedDurationSeconds,
            energy: energy,
            downbeatOffsetSeconds: downbeatOffsetSeconds,
            beatsPerBar: beatsPerBar,
            introVocalPresence: introVocalPresence,
            naturalFadeInSeconds: naturalFadeInSeconds,
            bodyRMSDB: bodyRMSDB,
            bodyLowFlux: bodyLowFlux,
            tempoDriftBPM: updatedDrift,
            tailBPM: tailBPM,
            mixOutSeconds: mixOutSeconds,
            naturalFadeOutSeconds: naturalFadeOutSeconds,
            outroKind: outroKind,
            analyzedAt: analyzedAt
        )
    }

    public func withTail(_ tail: TrackTailFeatures) -> TrackAudioFeatures {
        let resolvedTailBPM = tail.tailBPM > 0 ? tail.tailBPM : tailBPM
        let resolvedDrift = resolvedTailBPM > 0
            ? max(tempoDriftBPM, Self.octaveFoldedBPMDrift(from: bpm, to: resolvedTailBPM))
            : tempoDriftBPM
        return TrackAudioFeatures(
            analysisVersion: analysisVersion,
            trackID: trackID,
            bpm: bpm,
            beatConfidence: beatConfidence,
            beatOffsetSeconds: beatOffsetSeconds,
            key: key,
            leadingSilenceSeconds: leadingSilenceSeconds,
            mixInSeconds: mixInSeconds,
            analyzedDurationSeconds: analyzedDurationSeconds,
            energy: energy,
            downbeatOffsetSeconds: downbeatOffsetSeconds,
            beatsPerBar: beatsPerBar,
            introVocalPresence: introVocalPresence,
            naturalFadeInSeconds: naturalFadeInSeconds,
            bodyRMSDB: bodyRMSDB,
            bodyLowFlux: bodyLowFlux,
            tempoDriftBPM: resolvedDrift,
            tailBPM: resolvedTailBPM,
            mixOutSeconds: tail.mixOutSeconds,
            naturalFadeOutSeconds: tail.naturalFadeOutSeconds,
            outroKind: tail.outroKind,
            analyzedAt: analyzedAt
        )
    }
}

/// Persistent JSON cache for analyzed `TrackAudioFeatures`, bounded by LRU/oldest eviction.
public actor TrackAudioFeaturesCache {
    public static let shared = TrackAudioFeaturesCache()

    private let fileURL: URL
    private let maxEntries: Int
    private var entries: [String: TrackAudioFeatures] = [:]
    private var didLoad = false

    public init(fileURL: URL? = nil, maxEntries: Int = 500) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = appSupport
                .appendingPathComponent("Kanagawa", isDirectory: true)
                .appendingPathComponent("audio-features.json")
        }
        self.maxEntries = max(1, maxEntries)
    }

    public func features(for trackID: String) -> TrackAudioFeatures? {
        loadIfNeeded()
        guard let cached = entries[trackID],
              cached.analysisVersion >= TrackAudioFeatures.currentAnalysisVersion else {
            return nil
        }
        return cached
    }

    public func store(_ features: TrackAudioFeatures) {
        loadIfNeeded()
        entries[features.trackID] = features
        if entries.count > maxEntries {
            let sorted = entries.values.sorted { $0.analyzedAt > $1.analyzedAt }
            entries = Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.trackID, $0) })
        }
        saveToDisk()
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: TrackAudioFeatures].self, from: data) else {
            return
        }
        entries = decoded.filter { $0.value.analysisVersion >= TrackAudioFeatures.currentAnalysisVersion }
    }

    private func saveToDisk() {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
