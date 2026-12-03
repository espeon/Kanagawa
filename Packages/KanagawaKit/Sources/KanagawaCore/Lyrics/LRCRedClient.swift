import Foundation

public struct LRCRedPayload: Equatable, Sendable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String
    public let isrc: String?

    public init(lines: [LyricLine], isSynced: Bool, plainText: String, isrc: String? = nil) {
        self.lines = lines
        self.isSynced = isSynced
        self.plainText = plainText
        self.isrc = isrc
    }
}

public enum TTMLParser {
    public static func parse(_ data: Data) -> LRCRedPayload? {
        guard !data.isEmpty else { return nil }
        let delegate = TTMLXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.buildPayload()
    }

    public static func parseTimestamp(_ raw: String?) -> TimeInterval? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return TimeInterval(parts[0])
        case 2:
            guard let mins = TimeInterval(parts[0]),
                  let secs = TimeInterval(parts[1]) else {
                return nil
            }
            return mins * 60.0 + secs
        case 3:
            guard let hours = TimeInterval(parts[0]),
                  let mins = TimeInterval(parts[1]),
                  let secs = TimeInterval(parts[2]) else {
                return nil
            }
            return hours * 3600.0 + mins * 60.0 + secs
        default:
            return nil
        }
    }
}

private final class TTMLXMLDelegate: NSObject, XMLParserDelegate {
    private struct SpanFrame {
        let isBg: Bool
        let begin: TimeInterval?
        let end: TimeInterval?
        var text: String = ""
        var hasChildSpan: Bool = false
    }

    private struct RawLine {
        let id: String
        let startTime: TimeInterval
        let endTime: TimeInterval
        let text: String
        let words: [LyricWord]
        let agent: String?
        let isBackground: Bool
    }

    private var timingMode: String?
    private var agentTypes: [String: String] = [:]
    private var rawLines: [RawLine] = []

    private var inBody = false
    private var inParagraph = false
    private var pKey: String?
    private var pBegin: TimeInterval = 0
    private var pEnd: TimeInterval = 0
    private var pAgent: String?
    private var pHasChildSpan = false
    private var pLastClosedBg = false
    private var pPlainText = ""
    private var leadWords: [LyricWord] = []

    private var spanStack: [SpanFrame] = []
    private var bgDepth = 0
    private var bgBegin: TimeInterval?
    private var bgEnd: TimeInterval?
    private var bgPlainText = ""
    private var bgWords: [LyricWord] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)
        switch local {
        case "tt":
            if let timing = attributeValue(named: "timing", in: attributeDict) {
                timingMode = timing
            }
        case "agent":
            if let id = attributeValue(named: "id", in: attributeDict), !id.isEmpty {
                let type = (attributeValue(named: "type", in: attributeDict) ?? "person").lowercased()
                agentTypes[id] = type
            }
        case "body":
            inBody = true
        case "p" where inBody:
            inParagraph = true
            pKey = attributeValue(named: "key", in: attributeDict)
            pBegin = TTMLParser.parseTimestamp(attributeValue(named: "begin", in: attributeDict)) ?? 0
            pEnd = max(pBegin, TTMLParser.parseTimestamp(attributeValue(named: "end", in: attributeDict)) ?? pBegin)
            pAgent = attributeValue(named: "agent", in: attributeDict)
            pHasChildSpan = false
            pLastClosedBg = false
            pPlainText = ""
            leadWords = []
            spanStack = []
            bgDepth = 0
            bgBegin = nil
            bgEnd = nil
            bgPlainText = ""
            bgWords = []
        case "span" where inParagraph:
            pHasChildSpan = true
            pLastClosedBg = false
            if !spanStack.isEmpty {
                spanStack[spanStack.count - 1].hasChildSpan = true
            }
            let role = attributeValue(named: "role", in: attributeDict)?.lowercased()
            let isBg = (role == "x-bg")
            let begin = TTMLParser.parseTimestamp(attributeValue(named: "begin", in: attributeDict))
            let end = TTMLParser.parseTimestamp(attributeValue(named: "end", in: attributeDict))
            if isBg {
                bgDepth += 1
                bgBegin = bgBegin ?? begin
                bgEnd = bgEnd ?? end
            }
            spanStack.append(SpanFrame(isBg: isBg, begin: begin, end: end))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inParagraph else { return }

        if let lastIndex = spanStack.indices.last {
            if spanStack[lastIndex].hasChildSpan {
                if string.contains(where: \.isWhitespace) {
                    appendTrailingSpace(toBackground: bgDepth > 0)
                }
            } else {
                spanStack[lastIndex].text.append(string)
            }
            return
        }

        if pHasChildSpan {
            if !pLastClosedBg, string.contains(where: \.isWhitespace) {
                appendTrailingSpace(toBackground: false)
            }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                pPlainText.append(string)
            }
        } else {
            pPlainText.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(elementName)
        switch local {
        case "body":
            inBody = false
        case "span" where inParagraph:
            guard let frame = spanStack.popLast() else { return }
            if frame.isBg {
                bgDepth = max(0, bgDepth - 1)
                pLastClosedBg = true
                if !frame.hasChildSpan {
                    let trimmed = frame.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        bgPlainText.append(trimmed)
                    }
                }
                return
            }

            guard !frame.hasChildSpan else { return }
            let rawText = frame.text
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }

            let wordText = rawText.last?.isWhitespace == true ? "\(trimmed) " : trimmed
            let inBg = bgDepth > 0
            let fallbackStart = inBg ? (bgBegin ?? pBegin) : pBegin
            let fallbackEnd = inBg ? (bgEnd ?? pEnd) : pEnd
            let start = frame.begin ?? fallbackStart
            let end = max(start, frame.end ?? fallbackEnd)

            if inBg {
                let id = "\(pKey ?? "p_\(rawLines.count)")_bg_w\(bgWords.count)"
                bgWords.append(LyricWord(id: id, startTime: start, endTime: end, text: wordText))
            } else {
                let id = "\(pKey ?? "p_\(rawLines.count)")_w\(leadWords.count)"
                leadWords.append(LyricWord(id: id, startTime: start, endTime: end, text: wordText))
            }
        case "p" where inParagraph:
            finalizeParagraph()
            inParagraph = false
        default:
            break
        }
    }

    private func appendTrailingSpace(toBackground: Bool) {
        if toBackground {
            guard let last = bgWords.popLast() else { return }
            let updated = last.text.hasSuffix(" ") ? last.text : "\(last.text) "
            bgWords.append(LyricWord(id: last.id, startTime: last.startTime, endTime: last.endTime, text: updated))
        } else {
            guard let last = leadWords.popLast() else { return }
            let updated = last.text.hasSuffix(" ") ? last.text : "\(last.text) "
            leadWords.append(LyricWord(id: last.id, startTime: last.startTime, endTime: last.endTime, text: updated))
        }
    }

    private func finalizeParagraph() {
        let baseID = (pKey?.isEmpty == false ? pKey! : "line_\(rawLines.count)")

        let leadText: String = if !leadWords.isEmpty {
            leadWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            pPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if !leadText.isEmpty {
            let lineStart = leadWords.first?.startTime ?? pBegin
            let lineEnd = max(lineStart, leadWords.map(\.endTime).max() ?? pEnd)
            rawLines.append(
                RawLine(
                    id: baseID,
                    startTime: lineStart,
                    endTime: lineEnd,
                    text: leadText,
                    words: leadWords,
                    agent: pAgent,
                    isBackground: false
                )
            )
        }

        let rawBgText: String = if !bgWords.isEmpty {
            bgWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            bgPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if !rawBgText.isEmpty {
            let parenthesizedBg = (rawBgText.hasPrefix("(") && rawBgText.hasSuffix(")"))
                ? rawBgText
                : "(\(rawBgText))"
            let start = bgWords.first?.startTime ?? bgBegin ?? pBegin
            let end = max(start, bgWords.map(\.endTime).max() ?? bgEnd ?? pEnd)
            rawLines.append(
                RawLine(
                    id: "\(baseID)_bg",
                    startTime: start,
                    endTime: end,
                    text: parenthesizedBg,
                    words: bgWords,
                    agent: pAgent,
                    isBackground: true
                )
            )
        }
    }

    func buildPayload() -> LRCRedPayload? {
        guard !rawLines.isEmpty else { return nil }

        var distinctAgents: [String] = []
        for raw in rawLines {
            if let agent = raw.agent, !distinctAgents.contains(agent) {
                distinctAgents.append(agent)
            }
        }

        let primaryPersonAgent: String? = if distinctAgents.count >= 2 {
            distinctAgents.first { agentTypes[$0] != "group" } ?? distinctAgents.first
        } else {
            nil
        }

        let mapped: [LyricLine] = rawLines.map { raw in
            let alignment: LyricAlignment
            if distinctAgents.count >= 2,
               let agent = raw.agent,
               agent != primaryPersonAgent,
               agentTypes[agent] != "group" {
                alignment = .trailing
            } else {
                alignment = .leading
            }

            return LyricLine(
                id: raw.id,
                startTime: raw.startTime,
                endTime: raw.endTime,
                text: raw.text,
                words: raw.words,
                alignment: alignment,
                isBackground: raw.isBackground
            )
        }

        let sorted = mapped.enumerated().sorted { lhs, rhs in
            if abs(lhs.element.startTime - rhs.element.startTime) > 0.0001 {
                return lhs.element.startTime < rhs.element.startTime
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let plainText = sorted.map(\.text).joined(separator: "\n")
        let isSynced = timingMode?.caseInsensitiveCompare("None") != .orderedSame
            && sorted.contains { $0.endTime > $0.startTime || $0.startTime > 0 }

        return LRCRedPayload(lines: sorted, isSynced: isSynced, plainText: plainText)
    }

    private func localName(_ elementName: String) -> String {
        if let idx = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: idx)...])
        }
        return elementName
    }

    private func attributeValue(named target: String, in attributes: [String: String]) -> String? {
        if let direct = attributes[target] {
            return direct
        }
        for (key, value) in attributes {
            if localName(key) == target {
                return value
            }
        }
        return nil
    }
}

public actor LRCRedClient {
    public struct SearchHit: Decodable, Sendable, Equatable {
        public let isrc: String
        public let title: String
        public let artist: String
        public let album: String?
        public let year: Int?
        public let duration: Double?

        public init(
            isrc: String,
            title: String,
            artist: String,
            album: String? = nil,
            year: Int? = nil,
            duration: Double? = nil
        ) {
            self.isrc = isrc
            self.title = title
            self.artist = artist
            self.album = album
            self.year = year
            self.duration = duration
        }
    }

    private struct SearchResponse: Decodable {
        let hits: [SearchHit]
    }

    private static let baseURL = "https://lrc.red"
    private static let userAgent = "Kanagawa/0.1 (+https://github.com/espeon/Kanagawa)"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(isrc: String) async throws -> LRCRedPayload? {
        let cleaned = isrc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty,
              let url = URL(string: "\(Self.baseURL)/s/\(cleaned).ttml") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        return TTMLParser.parse(data)
    }

    public func fetchLyrics(for track: Track) async throws -> LRCRedPayload? {
        let normalizedTitle = MetadataNormalizer.stripRomanizedTranscription(track.title)
        let normalizedArtist = MetadataNormalizer.stripRomanizedTranscription(track.artist)
        let cleanTitle = Self.stripParentheticals(normalizedTitle)
        let primaryQuery = (!normalizedArtist.isEmpty && normalizedArtist != "Unknown Artist")
            ? "\(cleanTitle) \(normalizedArtist)"
            : cleanTitle

        let primaryHits = try await searchHits(query: primaryQuery)
        if let best = Self.selectBestHit(primaryHits, for: track),
           let payload = try await fetchVerifiedPayload(for: best, track: track) {
            return payload
        }

        if cleanTitle != primaryQuery {
            let fallbackHits = try await searchHits(query: cleanTitle)
            if let best = Self.selectBestHit(fallbackHits, for: track),
               let payload = try await fetchVerifiedPayload(for: best, track: track) {
                return payload
            }
        }

        return nil
    }

    private func fetchVerifiedPayload(for hit: SearchHit, track: Track) async throws -> LRCRedPayload? {
        guard let payload = try await fetchLyrics(isrc: hit.isrc) else {
            return nil
        }
        let verifiedISRC = Self.isHighConfidenceISRC(hit, for: track)
            ? hit.isrc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            : nil
        return LRCRedPayload(
            lines: payload.lines,
            isSynced: payload.isSynced,
            plainText: payload.plainText,
            isrc: verifiedISRC
        )
    }

    public static func isHighConfidenceISRC(_ hit: SearchHit, for track: Track) -> Bool {
        let cleanedISRC = hit.isrc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleanedISRC.range(of: #"^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$"#, options: .regularExpression) != nil else {
            return false
        }

        let canonicalTitle = MetadataNormalizer.stripRomanizedTranscription(track.title)
        let canonicalHitTitle = MetadataNormalizer.stripRomanizedTranscription(hit.title)
        let strippedTargetTitle = normalize(stripParentheticals(canonicalTitle))
        let strippedHitTitle = normalize(stripParentheticals(canonicalHitTitle))
        guard !strippedTargetTitle.isEmpty, strippedTargetTitle == strippedHitTitle else {
            return false
        }

        let canonicalArtist = MetadataNormalizer.stripRomanizedTranscription(track.artist)
        let targetArtist = (canonicalArtist.isEmpty || canonicalArtist == "Unknown Artist")
            ? ""
            : normalize(canonicalArtist)
        guard !targetArtist.isEmpty else {
            return false
        }

        let canonicalHitArtist = MetadataNormalizer.stripRomanizedTranscription(hit.artist)
        let normHitArtist = normalize(canonicalHitArtist)
        let targetArtistTokens = artistTokens(from: canonicalArtist)
        let hitArtistTokens = artistTokens(from: canonicalHitArtist)
        let artistMatches = normHitArtist == targetArtist
            || normHitArtist.contains(targetArtist)
            || targetArtist.contains(normHitArtist)
            || !targetArtistTokens.isDisjoint(with: hitArtistTokens)
        guard artistMatches else {
            return false
        }

        guard let expectedDuration = track.duration, expectedDuration > 0,
              let hitDuration = hit.duration, hitDuration > 0,
              abs(expectedDuration - hitDuration) <= 5.0 else {
            return false
        }

        return true
    }

    private func searchHits(query: String) async throws -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: "\(Self.baseURL)/search.json") else {
            return []
        }
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return []
        }
        return try JSONDecoder().decode(SearchResponse.self, from: data).hits
    }

    public static func selectBestHit(_ hits: [SearchHit], for track: Track) -> SearchHit? {
        let canonicalTitle = MetadataNormalizer.stripRomanizedTranscription(track.title)
        let canonicalArtist = MetadataNormalizer.stripRomanizedTranscription(track.artist)
        let canonicalAlbum = track.album.map(MetadataNormalizer.stripRomanizedTranscription)

        let rawTargetTitle = normalize(canonicalTitle)
        let strippedTargetTitle = normalize(stripParentheticals(canonicalTitle))
        let targetArtist = (canonicalArtist.isEmpty || canonicalArtist == "Unknown Artist")
            ? ""
            : normalize(canonicalArtist)
        let targetArtistTokens = artistTokens(from: canonicalArtist)
        let targetAlbum = canonicalAlbum.map(normalize) ?? ""

        var bestHit: SearchHit?
        var bestScore = -Double.infinity

        for hit in hits {
            let canonicalHitTitle = MetadataNormalizer.stripRomanizedTranscription(hit.title)
            let canonicalHitArtist = MetadataNormalizer.stripRomanizedTranscription(hit.artist)
            let rawHitTitle = normalize(canonicalHitTitle)
            let strippedHitTitle = normalize(stripParentheticals(canonicalHitTitle))
            guard !strippedTargetTitle.isEmpty, !strippedHitTitle.isEmpty else { continue }

            var score = 0.0
            if rawHitTitle == rawTargetTitle {
                score += 60
            } else if strippedHitTitle == strippedTargetTitle {
                score += 50
            } else if strippedHitTitle.contains(strippedTargetTitle) || strippedTargetTitle.contains(strippedHitTitle) {
                score += 25
            } else {
                continue
            }

            if !targetArtist.isEmpty {
                let normHitArtist = normalize(canonicalHitArtist)
                let hitArtistTokens = artistTokens(from: canonicalHitArtist)
                if normHitArtist == targetArtist {
                    score += 40
                } else if normHitArtist.contains(targetArtist) || targetArtist.contains(normHitArtist) {
                    score += 28
                } else if !targetArtistTokens.isDisjoint(with: hitArtistTokens) {
                    score += 20
                } else {
                    continue
                }
            }

            if let expectedDuration = track.duration, expectedDuration > 0,
               let hitDuration = hit.duration, hitDuration > 0 {
                let diff = abs(expectedDuration - hitDuration)
                if diff > 25 {
                    continue
                }
                if diff <= 10 {
                    score += 30 - diff * 2.0
                } else {
                    score -= diff
                }
            }

            if !targetAlbum.isEmpty, let hitAlbum = hit.album {
                let normAlbum = normalize(hitAlbum)
                if !normAlbum.isEmpty && (normAlbum == targetAlbum || normAlbum.contains(targetAlbum) || targetAlbum.contains(normAlbum)) {
                    score += 8
                }
            }

            if score > bestScore {
                bestScore = score
                bestHit = hit
            }
        }

        return bestHit
    }

    private static func stripParentheticals(_ input: String) -> String {
        let patterns = [
            #"\([^)]*\)"#,
            #"\[[^\]]*\]"#,
            #"（[^）]*）"#,
            #"【[^】]*】"#,
            #"『[^』]*』"#
        ]
        var result = input
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        let collapsed = result
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return collapsed.isEmpty ? input : collapsed
    }

    private static func normalize(_ input: String) -> String {
        let folded = input
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func artistTokens(from artist: String) -> Set<String> {
        let ignored: Set<String> = ["feat", "ft", "and", "the", "with", "x"]
        return Set(
            normalize(artist)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count >= 2 && !ignored.contains($0) }
        )
    }
}
