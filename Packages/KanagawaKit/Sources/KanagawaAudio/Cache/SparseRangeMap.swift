import Foundation

public struct SparseRangeMap: Equatable, Codable, Sendable {
    public private(set) var ranges: [Range<Int64>] = []

    public init(ranges: [Range<Int64>] = []) {
        for range in ranges {
            insert(range)
        }
    }

    public var totalCachedBytes: Int64 {
        ranges.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
    }

    public mutating func insert(_ newRange: Range<Int64>) {
        guard !newRange.isEmpty else { return }
        var merged = newRange
        var next: [Range<Int64>] = []
        next.reserveCapacity(ranges.count + 1)

        var inserted = false
        for existing in ranges {
            if existing.upperBound < merged.lowerBound {
                next.append(existing)
            } else if merged.upperBound < existing.lowerBound {
                if !inserted {
                    next.append(merged)
                    inserted = true
                }
                next.append(existing)
            } else {
                merged = min(existing.lowerBound, merged.lowerBound)..<max(existing.upperBound, merged.upperBound)
            }
        }
        if !inserted {
            next.append(merged)
        }
        ranges = next
    }

    public func contains(_ requested: Range<Int64>) -> Bool {
        guard !requested.isEmpty else { return true }
        return ranges.contains { $0.lowerBound <= requested.lowerBound && $0.upperBound >= requested.upperBound }
    }

    public func firstMissingRange(in requested: Range<Int64>) -> Range<Int64>? {
        guard !requested.isEmpty else { return nil }
        var cursor = requested.lowerBound

        for existing in ranges {
            if existing.upperBound <= cursor {
                continue
            }
            if existing.lowerBound > cursor {
                return cursor..<min(existing.lowerBound, requested.upperBound)
            }
            cursor = max(cursor, existing.upperBound)
            if cursor >= requested.upperBound {
                return nil
            }
        }
        return cursor < requested.upperBound ? cursor..<requested.upperBound : nil
    }

    public func isComplete(contentLength: Int64) -> Bool {
        contentLength > 0 && contains(0..<contentLength)
    }
}
