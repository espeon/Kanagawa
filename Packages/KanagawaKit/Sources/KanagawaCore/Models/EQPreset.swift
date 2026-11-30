import Foundation

public enum EQPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat
    case bassBoost
    case vocal
    case bright
    case lateNight
    case electronic
    case acoustic
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flat: "Flat"
        case .bassBoost: "Bass Boost"
        case .vocal: "Vocal"
        case .bright: "Treble Boost"
        case .lateNight: "Late Night"
        case .electronic: "Electronic"
        case .acoustic: "Acoustic"
        case .custom: "Custom"
        }
    }

    /// Gain in dB (-12...12) across 32, 64, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz.
    public var defaultBands: [Float] {
        switch self {
        case .flat:       [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost:  [5.5, 4.5, 3.0, 1.5, 0, 0, 0, 0.5, 1.0, 1.0]
        case .vocal:      [-2.0, -1.5, -0.5, 1.0, 3.0, 4.0, 3.5, 2.0, 0.5, 0]
        case .bright:     [0, 0, 0, 0, 0.5, 1.5, 2.5, 3.5, 4.5, 5.0]
        case .lateNight:  [-1.5, 1.0, 2.0, 1.5, 0.5, 0.5, 1.0, 1.5, 0, -1.5]
        case .electronic: [4.5, 3.5, 1.5, 0, -1.5, 0.5, 1.5, 3.0, 4.0, 4.5]
        case .acoustic:   [3.0, 2.5, 1.5, 0.5, 1.5, 1.5, 2.5, 3.0, 2.5, 1.5]
        case .custom:     [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }
    }
}

public struct EQConfiguration: Codable, Equatable, Sendable {
    public static let frequencies: [String] = [
        "32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"
    ]

    public var isEnabled: Bool
    public var preset: EQPreset
    public var bands: [Float]

    public static let `default` = EQConfiguration(
        isEnabled: false,
        preset: .flat,
        bands: EQPreset.flat.defaultBands
    )

    public init(isEnabled: Bool = false, preset: EQPreset = .flat, bands: [Float] = EQPreset.flat.defaultBands) {
        self.isEnabled = isEnabled
        self.preset = preset
        self.bands = Self.normalizedBands(bands)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        self.preset = try container.decode(EQPreset.self, forKey: .preset)
        let decodedBands = try container.decode([Float].self, forKey: .bands)
        self.bands = Self.normalizedBands(decodedBands)
    }

    public static func normalizedBands(_ input: [Float]) -> [Float] {
        var result = Array(input.prefix(frequencies.count)).map { min(max($0, -12), 12) }
        if result.count < frequencies.count {
            result.append(contentsOf: repeatElement(Float(0), count: frequencies.count - result.count))
        }
        return result
    }
}
