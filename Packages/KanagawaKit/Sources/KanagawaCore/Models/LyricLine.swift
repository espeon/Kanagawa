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

public struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String
    public let words: [LyricWord]

    public init(
        id: String = UUID().uuidString,
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        words: [LyricWord] = []
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
        self.words = words
    }

    public func progress(at time: TimeInterval) -> Double {
        let duration = endTime - startTime
        guard duration > 0 else {
            return time >= startTime ? 1.0 : 0.0
        }
        return min(max((time - startTime) / duration, 0.0), 1.0)
    }
}
