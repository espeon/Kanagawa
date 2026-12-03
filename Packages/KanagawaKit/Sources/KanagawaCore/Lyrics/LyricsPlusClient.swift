import Foundation

public struct LyricsPlusPayload: Equatable, Sendable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String
    public let provider: String?

    public init(lines: [LyricLine], isSynced: Bool, plainText: String, provider: String? = nil) {
        self.lines = lines
        self.isSynced = isSynced
        self.plainText = plainText
        self.provider = provider
    }
}

public actor LyricsPlusClient {
    private struct ProcessingTime: Decodable {
        let winnerSource: String?
    }

    private struct ResponseEnvelope: Decodable {
        let type: String?
        let instrumental: Bool?
        let provider: String?
        let metadata: Metadata?
        let processingTime: ProcessingTime?
        let lyrics: [RawLine]?
    }

    private struct Metadata: Decodable {
        let source: String?
        let agents: [String: Agent]?
    }

    private struct Agent: Decodable {
        let type: String?
    }

    private struct ElementMeta: Decodable {
        let key: String?
        let singer: String?
    }

    private struct RawLine: Decodable {
        let time: Double
        let duration: Double?
        let text: String
        let syllabus: [RawSyllable]?
        let element: ElementMeta?
    }

    private struct RawSyllable: Decodable {
        let time: Double
        let duration: Double?
        let text: String
        let isBackground: Bool?
    }

    private struct IntermediateLine {
        let id: String
        let startTime: TimeInterval
        let endTime: TimeInterval
        let text: String
        let words: [LyricWord]
        let singer: String?
        let isBackground: Bool
    }

    private static let endpoints = [
        "https://lyricsplus.binimum.org/v2/lyrics/get",
        "https://lyricsplus.prjktla.my.id/v2/lyrics/get"
    ]
    private static let userAgent = "Kanagawa/0.1 (+https://github.com/espeon/Kanagawa)"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(for track: Track) async throws -> LyricsPlusPayload? {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "title", value: track.title),
            URLQueryItem(name: "artist", value: track.artist),
            URLQueryItem(name: "source", value: "apple")
        ]
        if let album = track.album, !album.isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        if let duration = track.duration, duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }

        for endpoint in Self.endpoints {
            guard var components = URLComponents(string: endpoint) else { continue }
            components.queryItems = items
            guard let url = components.url else { continue }

            var request = URLRequest(url: url)
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 10

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    continue
                }
                if let payload = Self.parseResponseJSON(data) {
                    return payload
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }

        return nil
    }

    public static func parseResponseJSON(_ data: Data) -> LyricsPlusPayload? {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(ResponseEnvelope.self, from: data),
              envelope.instrumental != true,
              let rawLines = envelope.lyrics,
              !rawLines.isEmpty else {
            return nil
        }

        let agentTypes = envelope.metadata?.agents?.mapValues { ($0.type ?? "person").lowercased() } ?? [:]
        var intermediate: [IntermediateLine] = []

        for (index, raw) in rawLines.enumerated() {
            let baseID = (raw.element?.key?.isEmpty == false ? raw.element!.key! : "lp_\(index)")
            let singer = raw.element?.singer
            let lineStart = max(0, raw.time / 1000.0)
            let lineEnd = max(lineStart, lineStart + max(0, (raw.duration ?? 0) / 1000.0))

            let syllables = raw.syllabus ?? []
            var leadWords: [LyricWord] = []
            var bgWords: [LyricWord] = []

            for syl in syllables {
                let trimmed = syl.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let wordText = syl.text.last?.isWhitespace == true ? "\(trimmed) " : trimmed
                let start = max(0, syl.time / 1000.0)
                let end = max(start, start + max(0, (syl.duration ?? 0) / 1000.0))

                if syl.isBackground == true {
                    let wordID = "\(baseID)_bg_w\(bgWords.count)"
                    bgWords.append(LyricWord(id: wordID, startTime: start, endTime: end, text: wordText))
                } else {
                    let wordID = "\(baseID)_w\(leadWords.count)"
                    leadWords.append(LyricWord(id: wordID, startTime: start, endTime: end, text: wordText))
                }
            }

            let leadText: String = if !leadWords.isEmpty {
                leadWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if !leadText.isEmpty {
                let start = leadWords.first?.startTime ?? lineStart
                let end = max(start, leadWords.map(\.endTime).max() ?? lineEnd)
                intermediate.append(
                    IntermediateLine(
                        id: baseID,
                        startTime: start,
                        endTime: end,
                        text: leadText,
                        words: leadWords,
                        singer: singer,
                        isBackground: false
                    )
                )
            }

            if !bgWords.isEmpty {
                let rawBgText = bgWords.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawBgText.isEmpty {
                    let parenthesized = (rawBgText.hasPrefix("(") && rawBgText.hasSuffix(")"))
                        ? rawBgText
                        : "(\(rawBgText))"
                    let start = bgWords.first?.startTime ?? lineStart
                    let end = max(start, bgWords.map(\.endTime).max() ?? lineEnd)
                    intermediate.append(
                        IntermediateLine(
                            id: "\(baseID)_bg",
                            startTime: start,
                            endTime: end,
                            text: parenthesized,
                            words: bgWords,
                            singer: singer,
                            isBackground: true
                        )
                    )
                }
            }
        }

        guard !intermediate.isEmpty else { return nil }

        var distinctSingers: [String] = []
        for entry in intermediate {
            if let singer = entry.singer, !distinctSingers.contains(singer) {
                distinctSingers.append(singer)
            }
        }

        let primaryPersonSinger: String? = if distinctSingers.count >= 2 {
            distinctSingers.first { agentTypes[$0] != "group" } ?? distinctSingers.first
        } else {
            nil
        }

        let mapped: [LyricLine] = intermediate.map { entry in
            let alignment: LyricAlignment
            if distinctSingers.count >= 2,
               let singer = entry.singer,
               singer != primaryPersonSinger,
               agentTypes[singer] != "group" {
                alignment = .trailing
            } else {
                alignment = .leading
            }

            return LyricLine(
                id: entry.id,
                startTime: entry.startTime,
                endTime: entry.endTime,
                text: entry.text,
                words: entry.words,
                alignment: alignment,
                isBackground: entry.isBackground
            )
        }

        let sorted = mapped.enumerated().sorted { lhs, rhs in
            if abs(lhs.element.startTime - rhs.element.startTime) > 0.0001 {
                return lhs.element.startTime < rhs.element.startTime
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let plainText = sorted.map(\.text).joined(separator: "\n")
        let isUnsyncedType = envelope.type?.caseInsensitiveCompare("None") == .orderedSame
            || envelope.type?.caseInsensitiveCompare("UNSYNCED") == .orderedSame
        let isSynced = !isUnsyncedType && sorted.contains { $0.endTime > $0.startTime || $0.startTime > 0 }
        let provider = envelope.processingTime?.winnerSource ?? envelope.metadata?.source ?? envelope.provider

        return LyricsPlusPayload(
            lines: sorted,
            isSynced: isSynced,
            plainText: plainText,
            provider: provider
        )
    }
}
