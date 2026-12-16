import SwiftUI

public struct PlainLyricsView: View {
    private let plainText: String
    private let romanizations: [String: String]
    private let translations: [String: String]
    private let originalFont: Font
    private let originalLineSpacing: CGFloat
    private let originalColor: Color
    private let romanizationFont: Font
    private let romanizationColor: Color
    private let translationFont: Font
    private let translationColor: Color
    private let translationLineSpacing: CGFloat
    private let stanzaSpacing: CGFloat
    private let lineStackSpacing: CGFloat

    public init(
        plainText: String,
        romanizations: [String: String] = [:],
        translations: [String: String] = [:],
        originalFont: Font,
        originalLineSpacing: CGFloat,
        originalColor: Color,
        romanizationFont: Font,
        romanizationColor: Color,
        translationFont: Font,
        translationColor: Color,
        translationLineSpacing: CGFloat = 6,
        stanzaSpacing: CGFloat = 14,
        lineStackSpacing: CGFloat = 12
    ) {
        self.plainText = plainText
        self.romanizations = romanizations
        self.translations = translations
        self.originalFont = originalFont
        self.originalLineSpacing = originalLineSpacing
        self.originalColor = originalColor
        self.romanizationFont = romanizationFont
        self.romanizationColor = romanizationColor
        self.translationFont = translationFont
        self.translationColor = translationColor
        self.translationLineSpacing = translationLineSpacing
        self.stanzaSpacing = stanzaSpacing
        self.lineStackSpacing = lineStackSpacing
    }

    private var hasSecondaryContent: Bool {
        romanizations.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || translations.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var body: some View {
        if !hasSecondaryContent {
            Text(plainText)
                .font(originalFont)
                .lineSpacing(originalLineSpacing)
                .foregroundStyle(originalColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let rawLines = plainText.components(separatedBy: .newlines)
            VStack(alignment: .leading, spacing: lineStackSpacing) {
                ForEach(Array(rawLines.enumerated()), id: \.offset) { index, line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        Color.clear
                            .frame(height: stanzaSpacing)
                    } else {
                        let key = String(index)
                        let roman = secondaryText(romanizations[key], original: trimmed)
                        let translation = secondaryText(translations[key], original: trimmed)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(line)
                                .font(originalFont)
                                .lineSpacing(originalLineSpacing * 0.4)
                                .foregroundStyle(originalColor)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if let roman {
                                Text(roman)
                                    .font(romanizationFont)
                                    .lineSpacing(2)
                                    .foregroundStyle(romanizationColor)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if let translation {
                                Text(translation)
                                    .font(translationFont)
                                    .lineSpacing(translationLineSpacing * 0.4)
                                    .foregroundStyle(translationColor)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func secondaryText(_ candidate: String?, original: String) -> String? {
        guard let candidate else { return nil }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.caseInsensitiveCompare(original) != .orderedSame else {
            return nil
        }
        return trimmed
    }
}
