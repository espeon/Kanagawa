import KanagawaCore
import SwiftUI

struct LyricsTranslationMenuContent: View {
    @Environment(LyricsTranslationStore.self) private var translationStore

    var animation: Animation? = nil

    var body: some View {
        Section {
            Button {
                performAction { translationStore.toggleEnabled() }
            } label: {
                if translationStore.config.isEnabled {
                    Label("Translate Lyrics", systemImage: "checkmark")
                } else {
                    Text("Translate Lyrics")
                }
            }

            Button {
                performAction { translationStore.toggleRomanizeCJK() }
            } label: {
                if translationStore.config.romanizeCJK {
                    Label("Romanize CJK", systemImage: "checkmark")
                } else {
                    Text("Romanize CJK")
                }
            }
        }

        Section("Target Language") {
            ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                Button {
                    performAction { translationStore.selectTargetLanguage(lang.code) }
                } label: {
                    if lang.code == translationStore.config.targetLanguageCode {
                        Label(lang.label, systemImage: "checkmark")
                    } else {
                        Text(lang.label)
                    }
                }
            }
        }
    }

    private func performAction(_ action: () -> Void) {
        if let animation {
            withAnimation(animation) {
                action()
            }
        } else {
            action()
        }
    }
}

struct LyricsTranslationPopoverContent: View {
    @Environment(LyricsTranslationStore.self) private var translationStore

    var animation: Animation? = nil
    let onDismiss: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                popoverRow(
                    title: "Translate Lyrics",
                    isSelected: translationStore.config.isEnabled
                ) {
                    performAction { translationStore.toggleEnabled() }
                }

                popoverRow(
                    title: "Romanize CJK",
                    isSelected: translationStore.config.romanizeCJK
                ) {
                    performAction { translationStore.toggleRomanizeCJK() }
                }

                Divider()
                    .padding(.vertical, 4)

                Text("Target Language")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                    popoverRow(
                        title: lang.label,
                        isSelected: lang.code == translationStore.config.targetLanguageCode
                    ) {
                        performAction { translationStore.selectTargetLanguage(lang.code) }
                        onDismiss()
                    }
                }
            }
            .padding(8)
        }
        .frame(width: 210)
        .frame(maxHeight: 280)
    }

    private func popoverRow(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func performAction(_ action: () -> Void) {
        if let animation {
            withAnimation(animation) {
                action()
            }
        } else {
            action()
        }
    }
}
