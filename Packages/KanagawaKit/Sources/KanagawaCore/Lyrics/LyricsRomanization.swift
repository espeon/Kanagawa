import CoreFoundation
import Foundation
import NaturalLanguage

public enum LyricsCJKLanguage: String, Sendable, Equatable, Hashable {
    case japanese = "ja"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case korean = "ko"

    public var bcp47Code: String { rawValue }
}

public enum LyricsLanguageDetector: Sendable {
    public struct LineAnalysis: Sendable, Equatable {
        public let id: String
        public let text: String
        public let sourceLanguageIdentifier: String?
        public let cjkLanguage: LyricsCJKLanguage?

        public init(
            id: String,
            text: String,
            sourceLanguageIdentifier: String?,
            cjkLanguage: LyricsCJKLanguage?
        ) {
            self.id = id
            self.text = text
            self.sourceLanguageIdentifier = sourceLanguageIdentifier
            self.cjkLanguage = cjkLanguage
        }
    }

    private static let latinTargetCodes: Set<String> = [
        "en", "es", "fr", "de", "pt", "it", "vi", "id", "nl", "sv", "nb", "da", "fi", "pl", "tr"
    ]

    public static func analyzeLines(
        _ lines: [(id: String, text: String)],
        targetLanguageCode: String
    ) -> [LineAnalysis] {
        guard !lines.isEmpty else { return [] }

        let songHasKana = lines.contains { containsKana($0.text) }
        let preferredChineseCode = resolveSongChineseVariant(in: lines)
        let dominantForeignLatinCode = resolveDominantForeignLatinLanguage(
            in: lines,
            targetLanguageCode: targetLanguageCode
        )

        return lines.map { id, text in
            analyzeLine(
                id: id,
                text: text,
                targetLanguageCode: targetLanguageCode,
                songHasKana: songHasKana,
                preferredChineseCode: preferredChineseCode,
                dominantForeignLatinCode: dominantForeignLatinCode
            )
        }
    }

    public static func languagesMatch(_ source: Locale.Language, targetIdentifier: String) -> Bool {
        let target = Locale.Language(identifier: targetIdentifier)
        guard let sourceCode = source.languageCode?.identifier,
              let targetCode = target.languageCode?.identifier else {
            return false
        }
        if sourceCode == "zh" && targetCode == "zh" {
            if let sourceScript = source.script?.identifier,
               let targetScript = target.script?.identifier {
                return sourceScript == targetScript
            }
        }
        return sourceCode == targetCode
    }

    private static func analyzeLine(
        id: String,
        text: String,
        targetLanguageCode: String,
        songHasKana: Bool,
        preferredChineseCode: String,
        dominantForeignLatinCode: String?
    ) -> LineAnalysis {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "♪", !isSectionMarker(trimmed) else {
            return LineAnalysis(id: id, text: text, sourceLanguageIdentifier: nil, cjkLanguage: nil)
        }

        let profile = ScriptProfile(text)
        let cjkLanguage = classifyCJKLanguage(
            text: text,
            profile: profile,
            songHasKana: songHasKana,
            preferredChineseCode: preferredChineseCode
        )

        let sourceLanguage: String?
        if let cjkLanguage {
            let cjkLocale = Locale.Language(identifier: cjkLanguage.bcp47Code)
            if !languagesMatch(cjkLocale, targetIdentifier: targetLanguageCode) {
                sourceLanguage = cjkLanguage.bcp47Code
            } else if profile.latinLetterCount >= 4 || profile.latinWordCount >= 2 {
                // Line is primarily in the target CJK language, but still embeds meaningful foreign Latin lyrics.
                let latinOnly = extractLatinSubstring(from: text)
                if let detectedLatin = detectForeignLatinLanguage(
                    in: latinOnly,
                    targetLanguageCode: targetLanguageCode,
                    dominantForeignLatinCode: dominantForeignLatinCode
                ) {
                    sourceLanguage = detectedLatin
                } else {
                    sourceLanguage = nil
                }
            } else {
                sourceLanguage = nil
            }
        } else if profile.nonLatinNonCJKLetterCount > 0 {
            let nonLatin = extractNonLatinNonCJKSubstring(from: text)
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(nonLatin.isEmpty ? text : nonLatin)
            if let dominant = recognizer.dominantLanguage,
               dominant != .undetermined,
               !languagesMatch(Locale.Language(identifier: dominant.rawValue), targetIdentifier: targetLanguageCode) {
                sourceLanguage = dominant.rawValue
            } else {
                sourceLanguage = nil
            }
        } else if profile.latinLetterCount > 0 {
            sourceLanguage = detectForeignLatinLanguage(
                in: text,
                targetLanguageCode: targetLanguageCode,
                dominantForeignLatinCode: dominantForeignLatinCode
            )
        } else {
            sourceLanguage = nil
        }

        return LineAnalysis(
            id: id,
            text: text,
            sourceLanguageIdentifier: sourceLanguage,
            cjkLanguage: cjkLanguage
        )
    }

    private static func classifyCJKLanguage(
        text: String,
        profile: ScriptProfile,
        songHasKana: Bool,
        preferredChineseCode: String
    ) -> LyricsCJKLanguage? {
        if profile.kanaCount > 0 || profile.hangulCount > 0 {
            if profile.hangulCount > profile.kanaCount {
                return .korean
            }
            if profile.kanaCount > 0 {
                return .japanese
            }
        }

        guard profile.hanCount > 0 else {
            return nil
        }

        let hanOnly = extractHanSubstring(from: text)
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.japanese, .simplifiedChinese, .traditionalChinese]
        recognizer.processString(hanOnly)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)

        let zhHans = hypotheses[.simplifiedChinese] ?? 0
        let zhHant = hypotheses[.traditionalChinese] ?? 0
        let zhBest = max(zhHans, zhHant)

        if songHasKana && zhBest < 0.72 {
            return .japanese
        }

        if zhHant >= 0.65 && zhHant > zhHans {
            return .chineseTraditional
        }
        if zhHans >= 0.65 && zhHans > zhHant {
            return .chineseSimplified
        }
        return preferredChineseCode == "zh-Hant" ? .chineseTraditional : .chineseSimplified
    }

    private static func resolveSongChineseVariant(in lines: [(id: String, text: String)]) -> String {
        var hanSamples: [String] = []
        for (_, text) in lines {
            if !containsKana(text) && !containsHangul(text) {
                let han = extractHanSubstring(from: text)
                if !han.isEmpty {
                    hanSamples.append(han)
                }
            }
        }
        guard !hanSamples.isEmpty else { return "zh-Hans" }

        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese]
        recognizer.processString(hanSamples.joined(separator: " "))
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        let zhHant = hypotheses[.traditionalChinese] ?? 0
        let zhHans = hypotheses[.simplifiedChinese] ?? 0
        return zhHant > zhHans ? "zh-Hant" : "zh-Hans"
    }

    private static func resolveDominantForeignLatinLanguage(
        in lines: [(id: String, text: String)],
        targetLanguageCode: String
    ) -> String? {
        let latinLines = lines.compactMap { _, text -> String? in
            let profile = ScriptProfile(text)
            guard profile.kanaCount == 0,
                  profile.hangulCount == 0,
                  profile.hanCount == 0,
                  profile.nonLatinNonCJKLetterCount == 0,
                  profile.latinLetterCount >= 4 else {
                return nil
            }
            return text
        }
        guard !latinLines.isEmpty else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(latinLines.joined(separator: "\n"))
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3).sorted { $0.value > $1.value }
        guard let top = hypotheses.first, top.key != .undetermined else { return nil }
        let language = Locale.Language(identifier: top.key.rawValue)
        if !languagesMatch(language, targetIdentifier: targetLanguageCode), top.value >= 0.45 {
            return top.key.rawValue
        }
        return nil
    }

    private static func detectForeignLatinLanguage(
        in text: String,
        targetLanguageCode: String,
        dominantForeignLatinCode: String?
    ) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let letterCount = trimmed.unicodeScalars.filter { LyricsRomanizer.isLatinLetter($0) }.count
        guard letterCount >= 2 else { return nil }

        let targetCode = Locale.Language(identifier: targetLanguageCode).languageCode?.identifier ?? targetLanguageCode
        let isLatinTarget = latinTargetCodes.contains(targetCode)

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 4)
        let sorted = hypotheses.sorted { $0.value > $1.value }

        if !isLatinTarget {
            if let top = sorted.first,
               top.key != .undetermined,
               top.value >= 0.45,
               !languagesMatch(Locale.Language(identifier: top.key.rawValue), targetIdentifier: targetLanguageCode) {
                return top.key.rawValue
            }
            return dominantForeignLatinCode ?? "en"
        }

        guard letterCount >= 4,
              let top = sorted.first,
              top.key != .undetermined else {
            return nil
        }

        let topLanguage = Locale.Language(identifier: top.key.rawValue)
        if languagesMatch(topLanguage, targetIdentifier: targetLanguageCode) {
            return nil
        }

        let targetConfidence = hypotheses.first(where: {
            languagesMatch(Locale.Language(identifier: $0.key.rawValue), targetIdentifier: targetLanguageCode)
        })?.value ?? 0

        if top.value >= 0.65 && top.value - targetConfidence >= 0.30 {
            return top.key.rawValue
        }
        if let dominantForeignLatinCode,
           top.key.rawValue == dominantForeignLatinCode,
           top.value >= 0.42,
           top.value - targetConfidence >= 0.20 {
            return dominantForeignLatinCode
        }
        return nil
    }

    private static func isSectionMarker(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.count <= 48
    }

    private static func containsKana(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: LyricsRomanizer.isKanaScalar)
    }

    private static func containsHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: LyricsRomanizer.isHangulScalar)
    }

    private static func extractHanSubstring(from text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where LyricsRomanizer.isHanScalar(scalar) {
            result.append(scalar)
        }
        return String(result)
    }

    private static func extractLatinSubstring(from text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if LyricsRomanizer.isLatinLetter(scalar) || scalar == " " || scalar == "'" {
                result.append(scalar)
            } else if result.last != " " {
                result.append(" ")
            }
        }
        return String(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractNonLatinNonCJKSubstring(from text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where LyricsRomanizer.isNonLatinNonCJKLetter(scalar) || scalar == " " {
            result.append(scalar)
        }
        return String(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct ScriptProfile {
        let kanaCount: Int
        let hangulCount: Int
        let hanCount: Int
        let latinLetterCount: Int
        let latinWordCount: Int
        let nonLatinNonCJKLetterCount: Int

        init(_ text: String) {
            var kana = 0
            var hangul = 0
            var han = 0
            var latinLetters = 0
            var latinWords = 0
            var otherNonLatin = 0
            var inLatinWord = false

            for scalar in text.unicodeScalars {
                if LyricsRomanizer.isKanaScalar(scalar) {
                    kana += 1
                    inLatinWord = false
                } else if LyricsRomanizer.isHangulScalar(scalar) {
                    hangul += 1
                    inLatinWord = false
                } else if LyricsRomanizer.isHanScalar(scalar) {
                    han += 1
                    inLatinWord = false
                } else if LyricsRomanizer.isLatinLetter(scalar) {
                    latinLetters += 1
                    if !inLatinWord {
                        latinWords += 1
                        inLatinWord = true
                    }
                } else if LyricsRomanizer.isNonLatinNonCJKLetter(scalar) {
                    otherNonLatin += 1
                    inLatinWord = false
                } else if scalar != "'" && scalar != "’" {
                    inLatinWord = false
                }
            }

            self.kanaCount = kana
            self.hangulCount = hangul
            self.hanCount = han
            self.latinLetterCount = latinLetters
            self.latinWordCount = latinWords
            self.nonLatinNonCJKLetterCount = otherNonLatin
        }
    }
}

public enum LyricsRomanizer: Sendable {
    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            isKanaScalar($0) || isHanScalar($0) || isHangulScalar($0)
        }
    }

    public static func romanizeLines(
        _ lines: [(id: String, text: String)],
        analyses: [LyricsLanguageDetector.LineAnalysis]
    ) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(lines.count)

        let cjkByID = Dictionary(
            analyses.compactMap { analysis -> (String, LyricsCJKLanguage)? in
                guard let lang = analysis.cjkLanguage else { return nil }
                return (analysis.id, lang)
            },
            uniquingKeysWith: { first, _ in first }
        )

        for (id, text) in lines {
            guard containsCJK(text) else { continue }
            if let romanized = romanize(text, language: cjkByID[id]) {
                result[id] = romanized
            }
        }
        return result
    }

    public static func romanize(_ text: String, language: LyricsCJKLanguage? = nil) -> String? {
        guard containsCJK(text) else { return nil }

        let resolvedLanguage = language ?? inferLanguage(for: text)
        let raw: String
        switch resolvedLanguage {
        case .japanese:
            raw = romanizeJapanese(text)
        case .korean:
            raw = romanizeSegmentedByScalar(text) { isHangulScalar($0) || isHanScalar($0) }
        case .chineseSimplified, .chineseTraditional:
            raw = romanizeSegmentedByScalar(text) { isHanScalar($0) || isKanaScalar($0) }
        }

        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              cleaned.caseInsensitiveCompare(text.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame else {
            return nil
        }
        return cleaned
    }

    // MARK: - Language-Specific Romanizers

    private static func inferLanguage(for text: String) -> LyricsCJKLanguage {
        var hasHangul = false
        for scalar in text.unicodeScalars {
            if isKanaScalar(scalar) {
                return .japanese
            }
            if isHangulScalar(scalar) {
                hasHangul = true
            }
        }
        return hasHangul ? .korean : .chineseSimplified
    }

    private struct JapaneseToken {
        var source: String
        var romaji: String
        let isWhitespace: Bool
        let isOpeningPunctuation: Bool
        let isClosingOrInlinePunctuation: Bool
        let attachesToNextWithoutSpace: Bool

        var endsWithSokuon: Bool {
            source.hasSuffix("っ") || source.hasSuffix("ッ") || romaji.hasSuffix("~tsu")
        }
    }

    private static func romanizeJapanese(_ text: String) -> String {
        let cfText = text as CFString
        let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            CFRangeMake(0, CFStringGetLength(cfText)),
            kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja") as CFLocale
        )

        var tokens: [JapaneseToken] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let sub = (CFStringCreateWithSubstring(kCFAllocatorDefault, cfText, tokenRange) as String?) ?? ""
            guard !sub.isEmpty else { continue }

            let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                tokens.append(
                    JapaneseToken(
                        source: sub,
                        romaji: " ",
                        isWhitespace: true,
                        isOpeningPunctuation: false,
                        isClosingOrInlinePunctuation: false,
                        attachesToNextWithoutSpace: false
                    )
                )
                continue
            }

            if !containsCJK(sub) {
                let normalized = normalizePunctuation(sub)
                tokens.append(
                    JapaneseToken(
                        source: sub,
                        romaji: normalized,
                        isWhitespace: false,
                        isOpeningPunctuation: isOpeningPunctuation(normalized),
                        isClosingOrInlinePunctuation: isClosingOrInlinePunctuation(normalized),
                        attachesToNextWithoutSpace: normalized == "'" || normalized == "’" || normalized == "-"
                    )
                )
                continue
            }

            let transcribed: String
            if sub == "は" {
                transcribed = "wa"
            } else if sub == "へ" {
                transcribed = "e"
            } else if let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String, !latin.isEmpty {
                transcribed = latin.precomposedStringWithCanonicalMapping
            } else {
                transcribed = sub.applyingTransform(.toLatin, reverse: false)?.precomposedStringWithCanonicalMapping ?? sub
            }

            tokens.append(
                JapaneseToken(
                    source: sub,
                    romaji: transcribed,
                    isWhitespace: false,
                    isOpeningPunctuation: false,
                    isClosingOrInlinePunctuation: false,
                    attachesToNextWithoutSpace: false
                )
            )
        }

        // Merge split sokuon stems (e.g. "待っ" ["ma~tsu"] + "てる" ["teru"] -> "matteru").
        var mergedTokens: [JapaneseToken] = []
        var idx = 0
        while idx < tokens.count {
            var current = tokens[idx]
            if current.endsWithSokuon, idx + 1 < tokens.count {
                let next = tokens[idx + 1]
                if !next.isWhitespace && !next.isOpeningPunctuation && !next.isClosingOrInlinePunctuation {
                    var stem = current.romaji
                    if stem.hasSuffix("~tsu") {
                        stem.removeLast(4)
                    } else if stem.hasSuffix("tsu") {
                        stem.removeLast(3)
                    }
                    if let first = next.romaji.first, first.isASCII, first.isLetter {
                        let lower = first.lowercased()
                        if !"aeiou".contains(lower) {
                            let geminate = (lower == "c" && next.romaji.lowercased().hasPrefix("ch")) ? "t" : lower
                            stem.append(geminate)
                        }
                    }
                    current.romaji = stem + next.romaji
                    current.source += next.source
                    mergedTokens.append(current)
                    idx += 2
                    continue
                }
            }
            if current.romaji.hasSuffix("~tsu") {
                current.romaji.removeLast(4)
            }
            mergedTokens.append(current)
            idx += 1
        }

        return joinJapaneseTokens(mergedTokens)
    }

    private static func joinJapaneseTokens(_ tokens: [JapaneseToken]) -> String {
        var output = ""
        var prevToken: JapaneseToken?

        for token in tokens {
            if token.isWhitespace {
                if !output.isEmpty && !output.hasSuffix(" ") {
                    output.append(" ")
                }
                prevToken = token
                continue
            }

            let needsSpace: Bool
            if output.isEmpty {
                needsSpace = false
            } else if output.hasSuffix(" ") {
                needsSpace = false
            } else if token.isClosingOrInlinePunctuation {
                needsSpace = false
            } else if let prev = prevToken, prev.isOpeningPunctuation || prev.attachesToNextWithoutSpace {
                needsSpace = false
            } else if token.romaji == "'" || token.romaji == "’" || token.romaji == "-" {
                needsSpace = false
            } else {
                needsSpace = true
            }

            if needsSpace {
                output.append(" ")
            }
            output.append(token.romaji)
            prevToken = token
        }

        return collapseExtraSpaces(output)
    }

    private static func romanizeSegmentedByScalar(
        _ text: String,
        matchesTransformScalar: (Unicode.Scalar) -> Bool
    ) -> String {
        // Transform script segments separately so English/digits stay cleanly separated from Pinyin/Hangul syllables.
        var output = ""
        var activeScriptRun = ""
        var otherRun = ""

        func appendSegment(_ segment: String, trimFirst: Bool) {
            let trimmed = trimFirst ? segment.trimmingCharacters(in: .whitespacesAndNewlines) : segment
            guard !trimmed.isEmpty else { return }
            if !output.isEmpty,
               let last = output.unicodeScalars.last,
               last != " " && !isOpeningScalar(last),
               let first = trimmed.unicodeScalars.first,
               first != " " && !isClosingScalar(first) {
                output.append(" ")
            }
            output.append(trimmed)
        }

        func flushScriptRun() {
            guard !activeScriptRun.isEmpty else { return }
            let latin = (activeScriptRun.applyingTransform(.toLatin, reverse: false) ?? activeScriptRun)
                .precomposedStringWithCanonicalMapping
            appendSegment(latin, trimFirst: true)
            activeScriptRun.removeAll(keepingCapacity: true)
        }

        func flushOtherRun() {
            guard !otherRun.isEmpty else { return }
            appendSegment(normalizePunctuation(otherRun), trimFirst: false)
            otherRun.removeAll(keepingCapacity: true)
        }

        for scalar in text.unicodeScalars {
            if matchesTransformScalar(scalar) {
                flushOtherRun()
                activeScriptRun.unicodeScalars.append(scalar)
            } else {
                flushScriptRun()
                otherRun.unicodeScalars.append(scalar)
            }
        }
        flushScriptRun()
        flushOtherRun()

        return collapseExtraSpaces(output)
    }

    // MARK: - Scalar & Punctuation Helpers

    static func isKanaScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x309F, // Hiragana
             0x30A0...0x30FF, // Katakana
             0x31F0...0x31FF, // Katakana Phonetic Extensions
             0xFF65...0xFF9F: // Halfwidth Katakana
            true
        default:
            false
        }
    }

    static func isHangulScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF, // Hangul Jamo
             0x3130...0x318F, // Hangul Compatibility Jamo
             0xA960...0xA97F, // Hangul Jamo Extended-A
             0xAC00...0xD7AF, // Hangul Syllables
             0xD7B0...0xD7FF: // Hangul Jamo Extended-B
            true
        default:
            false
        }
    }

    static func isHanScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,   // CJK Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0x20000...0x2FA1F: // CJK Extensions B..G / Compatibility Supplement
            true
        default:
            false
        }
    }

    static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0041...0x005A,
             0x0061...0x007A,
             0x00C0...0x024F,
             0x1E00...0x1EFF:
            true
        default:
            false
        }
    }

    static func isNonLatinNonCJKLetter(_ scalar: Unicode.Scalar) -> Bool {
        !isKanaScalar(scalar)
            && !isHangulScalar(scalar)
            && !isHanScalar(scalar)
            && !isLatinLetter(scalar)
            && scalar.properties.isAlphabetic
    }

    private static func normalizePunctuation(_ s: String) -> String {
        s.replacingOccurrences(of: "，", with: ", ")
            .replacingOccurrences(of: "。", with: ". ")
            .replacingOccurrences(of: "、", with: ", ")
            .replacingOccurrences(of: "！", with: "! ")
            .replacingOccurrences(of: "？", with: "? ")
            .replacingOccurrences(of: "：", with: ": ")
            .replacingOccurrences(of: "；", with: "; ")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "「", with: "\"")
            .replacingOccurrences(of: "」", with: "\"")
            .replacingOccurrences(of: "｢", with: "\"")
            .replacingOccurrences(of: "｣", with: "\"")
            .replacingOccurrences(of: "『", with: "\"")
            .replacingOccurrences(of: "』", with: "\"")
            .replacingOccurrences(of: "〜", with: "~")
    }

    private static func isOpeningPunctuation(_ s: String) -> Bool {
        guard s.count == 1, let scalar = s.unicodeScalars.first else { return false }
        return isOpeningScalar(scalar)
    }

    private static func isClosingOrInlinePunctuation(_ s: String) -> Bool {
        guard s.count == 1, let scalar = s.unicodeScalars.first else { return false }
        return isClosingScalar(scalar)
    }

    private static func isOpeningScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "(", "[", "{", "\"", "'", "‘", "“":
            true
        default:
            false
        }
    }

    private static func isClosingScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case ",", ".", "!", "?", ")", "]", "}", ":", ";", "%", "'", "\"", "’", "”", "~":
            true
        default:
            false
        }
    }

    private static func collapseExtraSpaces(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var lastWasSpace = false
        for ch in input {
            if ch == " " {
                if !lastWasSpace && !result.isEmpty {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(ch)
                lastWasSpace = false
            }
        }
        if result.hasSuffix(" ") {
            result.removeLast()
        }
        return result
    }
}
