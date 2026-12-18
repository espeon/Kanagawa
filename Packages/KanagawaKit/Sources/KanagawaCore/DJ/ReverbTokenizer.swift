import Foundation

public enum ReverbTokenizerError: Error, LocalizedError, Sendable {
    case invalidJSON
    case missingRequiredFields

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            "Reverb tokenizer.json could not be parsed."
        case .missingRequiredFields:
            "Reverb tokenizer.json is missing required BPE fields."
        }
    }
}

/// Minimal ByteLevel BPE tokenizer supporting HuggingFace `tokenizer.json`
/// (NFC normalization, Qwen2 regex pre-tokenization, added special tokens,
/// and GPT-2 byte-to-unicode mapping).
public struct ReverbTokenizer: Sendable {
    private let vocab: [String: Int]
    private let mergeRanks: [String: Int]
    private let addedTokens: [(content: String, id: Int)]
    private let addedTokenRegex: NSRegularExpression?
    private let preTokenRegex: NSRegularExpression?
    private let byteToUnicode: [UInt8: Character]

    private static let defaultSplitPattern =
        #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#

    public init(fileURL: URL) throws {
        let data = try Data(contentsOf: fileURL)
        try self.init(data: data)
    }

    public init(data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReverbTokenizerError.invalidJSON
        }
        guard let model = root["model"] as? [String: Any],
              let rawVocab = model["vocab"] as? [String: Int],
              let rawMerges = model["merges"] as? [Any] else {
            throw ReverbTokenizerError.missingRequiredFields
        }

        self.vocab = rawVocab

        var ranks: [String: Int] = [:]
        ranks.reserveCapacity(rawMerges.count)
        for (index, entry) in rawMerges.enumerated() {
            if let line = entry as? String {
                let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2 {
                    ranks["\(parts[0])\u{0}\(parts[1])"] = index
                }
            } else if let pair = entry as? [String], pair.count == 2 {
                ranks["\(pair[0])\u{0}\(pair[1])"] = index
            }
        }
        self.mergeRanks = ranks

        var specials: [(content: String, id: Int)] = []
        if let rawAdded = root["added_tokens"] as? [[String: Any]] {
            for item in rawAdded {
                if let content = item["content"] as? String,
                   let id = item["id"] as? Int,
                   !content.isEmpty {
                    specials.append((content: content, id: id))
                }
            }
        }
        // Match longest added token first so prefixes never shadow full tags.
        specials.sort { $0.content.count > $1.content.count }
        self.addedTokens = specials

        if !specials.isEmpty {
            let escaped = specials.map { NSRegularExpression.escapedPattern(for: $0.content) }
            self.addedTokenRegex = try? NSRegularExpression(pattern: escaped.joined(separator: "|"))
        } else {
            self.addedTokenRegex = nil
        }

        self.preTokenRegex = try? NSRegularExpression(pattern: Self.defaultSplitPattern)
        self.byteToUnicode = Self.makeByteToUnicodeTable()
    }

    public func encode(_ text: String) -> [Int64] {
        guard !text.isEmpty else { return [] }
        let addedLookup = Dictionary(uniqueKeysWithValues: addedTokens.map { ($0.content, $0.id) })

        var ids: [Int64] = []
        guard let addedTokenRegex else {
            encodeSegment(text.precomposedStringWithCanonicalMapping, into: &ids)
            return ids
        }

        let nsText = text as NSString
        let matches = addedTokenRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let sliceRange = NSRange(location: cursor, length: match.range.location - cursor)
                let slice = nsText.substring(with: sliceRange).precomposedStringWithCanonicalMapping
                encodeSegment(slice, into: &ids)
            }
            let tokenString = nsText.substring(with: match.range)
            if let tokenID = addedLookup[tokenString] {
                ids.append(Int64(tokenID))
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < nsText.length {
            let tail = nsText.substring(from: cursor).precomposedStringWithCanonicalMapping
            encodeSegment(tail, into: &ids)
        }
        return ids
    }

    private func encodeSegment(_ segment: String, into ids: inout [Int64]) {
        guard !segment.isEmpty else { return }
        let pieces: [String]
        if let preTokenRegex {
            let ns = segment as NSString
            let matches = preTokenRegex.matches(in: segment, range: NSRange(location: 0, length: ns.length))
            pieces = matches.map { ns.substring(with: $0.range) }
        } else {
            pieces = [segment]
        }

        for piece in pieces {
            var encoded = String()
            encoded.reserveCapacity(piece.utf8.count)
            for byte in piece.utf8 {
                if let ch = byteToUnicode[byte] {
                    encoded.append(ch)
                }
            }
            for symbol in bpe(encoded) {
                if let id = vocab[symbol] {
                    ids.append(Int64(id))
                }
            }
        }
    }

    private func bpe(_ token: String) -> [String] {
        var word = token.map { String($0) }
        guard word.count > 1 else { return word }

        while word.count > 1 {
            var bestRank = Int.max
            var bestIndex: Int?
            for i in 0..<(word.count - 1) {
                let key = "\(word[i])\u{0}\(word[i + 1])"
                if let rank = mergeRanks[key], rank < bestRank {
                    bestRank = rank
                    bestIndex = i
                }
            }
            guard let mergeAt = bestIndex else { break }
            let merged = word[mergeAt] + word[mergeAt + 1]
            word.replaceSubrange(mergeAt...(mergeAt + 1), with: [merged])
        }
        return word
    }

    /// Standard GPT-2 ByteLevel byte-to-unicode mapping used by HuggingFace BPE tokenizers.
    private static func makeByteToUnicodeTable() -> [UInt8: Character] {
        var bytes: [UInt8] = []
        bytes.append(contentsOf: UInt8(33)...UInt8(126))   // '!'...'~'
        bytes.append(contentsOf: UInt8(161)...UInt8(172))  // '¡'...'¬'
        bytes.append(contentsOf: UInt8(174)...UInt8(255))  // '®'...'ÿ'

        let direct = Set(bytes)
        var table: [UInt8: Character] = [:]
        for byte in bytes {
            table[byte] = Character(UnicodeScalar(byte))
        }
        var extra: UInt32 = 256
        for raw in 0...255 {
            let byte = UInt8(raw)
            if !direct.contains(byte), let scalar = UnicodeScalar(extra) {
                table[byte] = Character(scalar)
                extra += 1
            }
        }
        return table
    }
}
