import CoreFoundation
import Foundation

public enum MetadataNormalizer: Sendable {
    private static let infixDelimiters = [" - ", " – ", " — ", " / ", " | "]
    private static let trailingBrackets: [(open: Character, close: Character)] = [
        ("(", ")"),
        ("[", "]"),
        ("（", "）"),
        ("【", "】")
    ]
    private static let versionTags: [String] = [
        "live",
        "remix",
        "acoustic",
        "instrumental",
        "inst",
        "karaoke",
        "ver",
        "version",
        "edit",
        "mix",
        "remaster",
        "remastered",
        "demo",
        "feat",
        "ft",
        "tv size",
        "short",
        "full",
        "extended",
        "radio",
        "piano",
        "orchestra",
        "cover",
        "off vocal",
        "sped up",
        "slowed"
    ]

    /// Detects paired bilingual titles/names where one side is a phonetic romanization
    /// of the non-Latin side (e.g. "まつり - Matsuri" or "ヨルシカ (Yorushika)") and
    /// returns the native script side. Unmatched strings are returned verbatim.
    public static func stripRomanizedTranscription(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return raw }

        for (native, latin) in candidatePairs(from: trimmed) {
            guard isNonLatinDominant(native),
                  isLatinOnly(latin),
                  !startsWithVersionTag(latin) else {
                continue
            }
            if isPhoneticMatch(native: native, latin: latin) {
                return native
            }
        }

        return raw
    }

    private static func candidatePairs(from text: String) -> [(native: String, latin: String)] {
        var pairs: [(String, String)] = []

        for delimiter in infixDelimiters {
            let parts = text.components(separatedBy: delimiter)
            guard parts.count == 2 else { continue }
            let left = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let right = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !left.isEmpty, !right.isEmpty else { continue }
            pairs.append((left, right))
            pairs.append((right, left))
        }

        for (open, close) in trailingBrackets where text.hasSuffix(String(close)) {
            let withoutClose = text.dropLast()
            guard let openIndex = withoutClose.lastIndex(of: open) else { continue }
            let outer = String(withoutClose[..<openIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = String(withoutClose[withoutClose.index(after: openIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !outer.isEmpty, !inner.isEmpty else { continue }
            pairs.append((outer, inner))
            pairs.append((inner, outer))
        }

        return pairs
    }

    private static func isLatinScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0000...0x024F,
             0x1E00...0x1EFF,
             0x2C60...0x2C7F,
             0xA720...0xA7FF,
             0xAB30...0xAB6F,
             0x10780...0x107BF,
             0x1DF00...0x1DFFF:
            true
        default:
            false
        }
    }

    private static func isNonLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        !isLatinScalar(scalar) && scalar.properties.isAlphabetic
    }

    private static func isASCIIAlpha(_ scalar: Unicode.Scalar) -> Bool {
        (0x0041...0x005A).contains(scalar.value) || (0x0061...0x007A).contains(scalar.value)
    }

    private static func isNonLatinDominant(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isNonLatinLetter)
    }

    private static func isLatinOnly(_ text: String) -> Bool {
        var hasASCIILetter = false
        for scalar in text.unicodeScalars {
            if isNonLatinLetter(scalar) {
                return false
            }
            if isASCIIAlpha(scalar) {
                hasASCIILetter = true
            }
        }
        return hasASCIILetter
    }

    private static func containsJapaneseOrCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30FF, // Hiragana & Katakana
                 0x31F0...0x31FF, // Katakana Phonetic Extensions
                 0x3400...0x4DBF, // CJK Extension A
                 0x4E00...0x9FFF, // CJK Unified Ideographs
                 0xF900...0xFAFF, // CJK Compatibility Ideographs
                 0xFF65...0xFF9F: // Halfwidth Katakana
                true
            default:
                false
            }
        }
    }

    private static func startsWithVersionTag(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for tag in versionTags {
            if lower == tag
                || lower.hasPrefix("\(tag) ")
                || lower.hasPrefix("\(tag).")
                || lower.hasPrefix("\(tag)-")
                || lower.hasPrefix("\(tag):")
                || lower.hasPrefix("\(tag)/") {
                return true
            }
        }
        return false
    }

    private static func isPhoneticMatch(native: String, latin: String) -> Bool {
        let target = normalizePhonetic(latin)
        guard !target.isEmpty else { return false }

        var candidates: [String] = []
        if containsJapaneseOrCJK(native) {
            for romaji in japaneseRomajiCandidates(for: native) {
                let normalizedJA = normalizePhonetic(romaji)
                if !normalizedJA.isEmpty && !candidates.contains(normalizedJA) {
                    candidates.append(normalizedJA)
                }
            }
        }
        if let icu = native.applyingTransform(.toLatin, reverse: false) {
            let normalizedICU = normalizePhonetic(icu)
            if !normalizedICU.isEmpty && !candidates.contains(normalizedICU) {
                candidates.append(normalizedICU)
            }
        }

        for candidate in candidates {
            if candidate == target {
                return true
            }
            let minLength = min(candidate.count, target.count)
            let maxLength = max(candidate.count, target.count)
            guard minLength >= 3, maxLength > 0 else { continue }
            let distance = levenshteinDistance(candidate, target)
            let similarity = 1.0 - (Double(distance) / Double(maxLength))
            if similarity >= 0.72 {
                return true
            }
        }

        return false
    }

    private static func japaneseRomajiCandidates(for text: String) -> [String] {
        let cfText = text as CFString
        let range = CFRangeMake(0, CFStringGetLength(cfText))
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            range,
            kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja") as CFLocale
        )

        var contextualJoined = ""
        var standaloneJoined = ""

        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let sub = CFStringCreateWithSubstring(kCFAllocatorDefault, cfText, tokenRange) as String? ?? ""
            let contextual = (CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sub

            contextualJoined.append(contextual)

            if !sub.isEmpty, sub != text, containsKanji(sub) {
                standaloneJoined.append(singleTokenJapaneseRomaji(for: sub) ?? contextual)
            } else {
                standaloneJoined.append(contextual)
            }
        }

        if standaloneJoined == contextualJoined {
            return [contextualJoined]
        }
        return [contextualJoined, standaloneJoined]
    }

    private static func singleTokenJapaneseRomaji(for token: String) -> String? {
        let cfText = token as CFString
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            CFRangeMake(0, CFStringGetLength(cfText)),
            kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja") as CFLocale
        )
        var output = ""
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            if let roman = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String, !roman.isEmpty {
                output.append(roman)
            } else {
                let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                if let sub = CFStringCreateWithSubstring(kCFAllocatorDefault, cfText, tokenRange) as String? {
                    output.append(sub)
                }
            }
        }
        return output.isEmpty ? nil : output
    }

    private static func containsKanji(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF,
                 0x4E00...0x9FFF,
                 0xF900...0xFAFF:
                true
            default:
                false
            }
        }
    }

    private static func normalizePhonetic(_ input: String) -> String {
        let stripped = input.applyingTransform(.stripDiacritics, reverse: false) ?? input
        var ascii = String(
            stripped.lowercased().unicodeScalars.filter { scalar in
                (0x0061...0x007A).contains(scalar.value) || (0x0030...0x0039).contains(scalar.value)
            }
        )
        guard !ascii.isEmpty else { return "" }

        let substitutions: [(String, String)] = [
            ("shi", "si"),
            ("chi", "ti"),
            ("tsu", "tu"),
            ("fu", "hu"),
            ("ji", "zi"),
            ("ou", "o"),
            ("oo", "o"),
            ("oh", "o"),
            ("uu", "u"),
            ("ei", "e"),
            ("r", "l")
        ]
        for (source, replacement) in substitutions {
            ascii = ascii.replacingOccurrences(of: source, with: replacement)
        }

        var collapsed = ""
        collapsed.reserveCapacity(ascii.count)
        var previous: Character?
        for character in ascii {
            if character != previous {
                collapsed.append(character)
                previous = character
            }
        }
        return collapsed
    }

    private static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }

        var previous = Array(0...right.count)
        var current = [Int](repeating: 0, count: right.count + 1)

        for (i, leftChar) in left.enumerated() {
            current[0] = i + 1
            for (j, rightChar) in right.enumerated() {
                let cost = leftChar == rightChar ? 0 : 1
                current[j + 1] = min(
                    previous[j + 1] + 1,
                    current[j] + 1,
                    previous[j] + cost
                )
            }
            swap(&previous, &current)
        }
        return previous[right.count]
    }
}
