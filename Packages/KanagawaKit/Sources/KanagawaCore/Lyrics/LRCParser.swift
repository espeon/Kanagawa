import Foundation

public enum LRCParser {
    private static let lineTagRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )
    private static let wordTagRegex = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#
    )

    public static func parse(_ lrcText: String) -> [LyricLine] {
        var entries: [(time: TimeInterval, rawBody: String)] = []

        for rawLine in lrcText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let matches = lineTagRegex.matches(in: line, range: fullRange)
            guard !matches.isEmpty else { continue }

            let lastMatchEnd = matches.last!.range.location + matches.last!.range.length
            let body = nsLine.substring(from: lastMatchEnd).trimmingCharacters(in: .whitespaces)

            for match in matches {
                if let time = parseTimestamp(in: nsLine, match: match) {
                    entries.append((time, body))
                }
            }
        }

        entries.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        lines.reserveCapacity(entries.count)

        for (index, entry) in entries.enumerated() {
            let nextTime = entries.indices.contains(index + 1) ? entries[index + 1].time : (entry.time + 5.0)
            let lineEnd = max(entry.time + 0.5, nextTime)
            let (cleanText, words) = parseInlineWords(entry.rawBody, lineStart: entry.time, lineEnd: lineEnd)

            lines.append(
                LyricLine(
                    id: "\(index)_\(Int((entry.time * 1000).rounded()))",
                    startTime: entry.time,
                    endTime: lineEnd,
                    text: cleanText,
                    words: words
                )
            )
        }
        return lines
    }

    private static func parseInlineWords(
        _ body: String,
        lineStart: TimeInterval,
        lineEnd: TimeInterval
    ) -> (text: String, words: [LyricWord]) {
        let nsBody = body as NSString
        let matches = wordTagRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
        guard !matches.isEmpty else {
            return (body, [])
        }

        var segments: [(start: TimeInterval, text: String)] = []
        var clean = ""

        for (index, match) in matches.enumerated() {
            guard let start = parseTimestamp(in: nsBody, match: match) else { continue }
            let textStart = match.range.location + match.range.length
            let textEnd = (index + 1 < matches.count) ? matches[index + 1].range.location : nsBody.length
            let wordText = nsBody.substring(with: NSRange(location: textStart, length: max(0, textEnd - textStart)))
            clean += wordText
            segments.append((start, wordText))
        }

        var words: [LyricWord] = []
        words.reserveCapacity(segments.count)
        for (index, segment) in segments.enumerated() {
            let end = segments.indices.contains(index + 1) ? segments[index + 1].start : lineEnd
            words.append(
                LyricWord(
                    id: "\(index)_\(Int((segment.start * 1000).rounded()))",
                    startTime: max(lineStart, segment.start),
                    endTime: max(segment.start, end),
                    text: segment.text
                )
            )
        }

        return (clean.trimmingCharacters(in: .whitespaces), words)
    }

    private static func parseTimestamp(in text: NSString, match: NSTextCheckingResult) -> TimeInterval? {
        guard match.numberOfRanges >= 3,
              let minVal = Double(text.substring(with: match.range(at: 1))),
              let secVal = Double(text.substring(with: match.range(at: 2))) else {
            return nil
        }

        var fraction = 0.0
        if match.range(at: 3).location != NSNotFound {
            let fracStr = text.substring(with: match.range(at: 3))
            if let rawFrac = Double(fracStr) {
                let divisor = pow(10.0, Double(fracStr.count))
                fraction = rawFrac / divisor
            }
        }
        return minVal * 60.0 + secVal + fraction
    }
}
