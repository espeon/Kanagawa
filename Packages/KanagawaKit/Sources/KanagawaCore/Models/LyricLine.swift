import Foundation

public struct LyricWord: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String

    public init(
        id: String = UUID().uuidString,
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
    }
}

public enum LyricAlignment: String, Hashable, Codable, Sendable {
    case leading
    case trailing
}

public struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String
    public let words: [LyricWord]
    public let alignment: LyricAlignment
    public let isBackground: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case startTime
        case endTime
        case text
        case words
        case alignment
        case isBackground
    }

    public init(
        id: String = UUID().uuidString,
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        words: [LyricWord] = [],
        alignment: LyricAlignment = .leading,
        isBackground: Bool = false
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
        self.words = words
        self.alignment = alignment
        self.isBackground = isBackground
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let startTime = try container.decode(TimeInterval.self, forKey: .startTime)
        let endTime = try container.decode(TimeInterval.self, forKey: .endTime)
        let text = try container.decode(String.self, forKey: .text)
        let words = try container.decodeIfPresent([LyricWord].self, forKey: .words) ?? []
        let alignment = try container.decodeIfPresent(LyricAlignment.self, forKey: .alignment) ?? .leading
        let isBackground = try container.decodeIfPresent(Bool.self, forKey: .isBackground) ?? false

        self.init(
            id: id,
            startTime: startTime,
            endTime: endTime,
            text: text,
            words: words,
            alignment: alignment,
            isBackground: isBackground
        )
    }

    public func progress(at time: TimeInterval) -> Double {
        let duration = endTime - startTime
        guard duration > 0 else {
            return time >= startTime ? 1.0 : 0.0
        }
        return min(max((time - startTime) / duration, 0.0), 1.0)
    }
}
