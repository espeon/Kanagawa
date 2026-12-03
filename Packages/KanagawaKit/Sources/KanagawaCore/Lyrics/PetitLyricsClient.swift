import Foundation

public struct PetitLyricsPayload: Equatable, Sendable {
    public let lines: [LyricLine]
    public let isSynced: Bool
    public let plainText: String

    public init(lines: [LyricLine], isSynced: Bool, plainText: String) {
        self.lines = lines
        self.isSynced = isSynced
        self.plainText = plainText
    }
}

public actor PetitLyricsClient {
    private static let endpoint = URL(string: "https://p0.petitlyrics.com/api/GetPetitLyricsData.php")!
    private static let clientAppID = "p1110417"
    private static let terminalType = "10"
    private static let userAgent = "Kanagawa/0.1 (+https://github.com/kanagawa-app)"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLyrics(for track: Track) async throws -> PetitLyricsPayload? {
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "clientAppId", value: Self.clientAppID),
            URLQueryItem(name: "terminalType", value: Self.terminalType),
            URLQueryItem(name: "lyricsType", value: "3"),
            URLQueryItem(name: "key_title", value: MetadataNormalizer.stripRomanizedTranscription(track.title)),
            URLQueryItem(name: "key_artist", value: MetadataNormalizer.stripRomanizedTranscription(track.artist)),
            URLQueryItem(name: "key_album", value: track.album.map(MetadataNormalizer.stripRomanizedTranscription) ?? "")
        ]
        let formBody = components.percentEncodedQuery ?? ""

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.httpBody = Data(formBody.utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        return Self.parseResponseXML(data, expectedDuration: track.duration)
    }

    public static func parseResponseXML(
        _ data: Data,
        expectedDuration: TimeInterval? = nil
    ) -> PetitLyricsPayload? {
        let delegate = ResponseXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.songs.isEmpty else {
            return nil
        }

        // Prefer synced candidates whose duration is closest to the track duration.
        let ordered = delegate.songs.sorted { lhs, rhs in
            let lhsScore = candidateScore(lhs, expectedDuration: expectedDuration)
            let rhsScore = candidateScore(rhs, expectedDuration: expectedDuration)
            return lhsScore > rhsScore
        }

        for song in ordered {
            guard let rawData = Data(base64Encoded: song.lyricsDataBase64, options: .ignoreUnknownCharacters),
                  !rawData.isEmpty else {
                continue
            }

            if let text = String(data: rawData, encoding: .utf8) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("<wsy") || trimmed.contains("<wsy>") {
                    let wsyLines = parseWSY(rawData)
                    if !wsyLines.isEmpty {
                        let plain = wsyLines.map(\.text).joined(separator: "\n")
                        return PetitLyricsPayload(lines: wsyLines, isSynced: true, plainText: plain)
                    }
                }

                let lrcLines = LRCParser.parse(trimmed)
                if !lrcLines.isEmpty {
                    let plain = lrcLines.map(\.text).joined(separator: "\n")
                    return PetitLyricsPayload(lines: lrcLines, isSynced: true, plainText: plain)
                }

                if !trimmed.isEmpty {
                    let plainLines = trimmed
                        .components(separatedBy: .newlines)
                        .enumerated()
                        .map { index, line in
                            LyricLine(id: "plain_\(index)", startTime: 0, endTime: 0, text: line)
                        }
                    return PetitLyricsPayload(lines: plainLines, isSynced: false, plainText: trimmed)
                }
            }
        }
        return nil
    }

    private static func candidateScore(_ song: ParsedSong, expectedDuration: TimeInterval?) -> Double {
        var score = Double(song.lyricsType) * 100.0
        if let expectedDuration, expectedDuration > 0, song.durationMs > 0 {
            let diff = abs(expectedDuration - Double(song.durationMs) / 1000.0)
            score -= diff
        }
        return score
    }

    private static func parseWSY(_ data: Data) -> [LyricLine] {
        let delegate = WSYXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return [] }

        var lines: [LyricLine] = []
        lines.reserveCapacity(delegate.lines.count)

        for (index, rawWords) in delegate.lines.enumerated() {
            let words = rawWords.sorted { $0.startTime < $1.startTime }
            guard let first = words.first else { continue }
            let end = words.map(\.endTime).max() ?? (first.startTime + 4.0)
            let lineText = words.map(\.text).joined()
            guard !lineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            lines.append(
                LyricLine(
                    id: "wsy_\(index)_\(Int((first.startTime * 1000).rounded()))",
                    startTime: first.startTime,
                    endTime: max(first.startTime + 0.4, end),
                    text: lineText,
                    words: words
                )
            )
        }
        return lines.sorted { $0.startTime < $1.startTime }
    }
}

private struct ParsedSong {
    var lyricsID = ""
    var durationMs = 0
    var lyricsType = 0
    var lyricsDataBase64 = ""
}

private final class ResponseXMLDelegate: NSObject, XMLParserDelegate {
    var songs: [ParsedSong] = []
    private var currentSong: ParsedSong?
    private var currentElement = ""
    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        buffer = ""
        if elementName == "song" {
            currentSong = ParsedSong()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "song", let finished = currentSong {
            songs.append(finished)
            currentSong = nil
        } else if currentSong != nil {
            switch elementName {
            case "lyricsId":
                currentSong?.lyricsID = trimmed
            case "duration":
                currentSong?.durationMs = Int(trimmed) ?? 0
            case "lyricsType":
                currentSong?.lyricsType = Int(trimmed) ?? 0
            case "lyricsData":
                currentSong?.lyricsDataBase64 = trimmed
            default:
                break
            }
        }
        currentElement = ""
        buffer = ""
    }
}

private final class WSYXMLDelegate: NSObject, XMLParserDelegate {
    var lines: [[LyricWord]] = []
    private var currentLineWords: [LyricWord]?
    private var insideWord = false
    private var wordStartMs = 0.0
    private var wordEndMs = 0.0
    private var wordText = ""
    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        buffer = ""
        if elementName == "line" {
            currentLineWords = []
        } else if elementName == "word" {
            insideWord = true
            wordStartMs = 0
            wordEndMs = 0
            wordText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if insideWord {
            switch elementName {
            case "starttime":
                wordStartMs = Double(buffer.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            case "endtime":
                wordEndMs = Double(buffer.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            case "wordstring":
                wordText = buffer
            case "word":
                insideWord = false
                let startSec = wordStartMs / 1000.0
                let endSec = max(startSec, wordEndMs / 1000.0)
                let wordIndex = currentLineWords?.count ?? 0
                currentLineWords?.append(
                    LyricWord(
                        id: "w_\(lines.count)_\(wordIndex)",
                        startTime: startSec,
                        endTime: endSec,
                        text: wordText
                    )
                )
            default:
                break
            }
        } else if elementName == "line", let words = currentLineWords {
            lines.append(words)
            currentLineWords = nil
        }
        buffer = ""
    }
}
