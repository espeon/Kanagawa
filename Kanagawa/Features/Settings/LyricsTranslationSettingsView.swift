import KanagawaCore
import SwiftUI

struct LyricsTranslationSettingsView: View {
    @Environment(LyricsTranslationStore.self) private var translationStore
    @AppStorage("developerModeEnabled") private var developerModeEnabled = false

    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    var body: some View {
        @Bindable var translation = translationStore

        Form {
            Section {
                Toggle("Translate Lyrics", isOn: $translation.config.isEnabled)
                Toggle("Romanize CJK Lyrics", isOn: $translation.config.romanizeCJK)

                if developerModeEnabled {
                    Picker("Provider", selection: $translation.config.provider) {
                        ForEach(LyricsTranslationProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                }

                Picker("Target Language", selection: $translation.config.targetLanguageCode) {
                    ForEach(LyricsTranslationStore.supportedLanguages) { lang in
                        Text(lang.label).tag(lang.code)
                    }
                }
            } footer: {
                if developerModeEnabled && translationStore.config.provider == .openAI {
                    Text("Uses any OpenAI-compatible Chat Completions endpoint, including OpenRouter, OpenAI, or a local Ollama server. CJK romanization uses the LLM when translating and runs offline on-device otherwise.")
                } else {
                    Text("Uses Apple's built-in on-device Translation framework. Language packs download automatically when needed. CJK romanization runs offline on-device.")
                }
            }

            if developerModeEnabled && translationStore.config.provider == .openAI {
                Section("OpenRouter / OpenAI-Compatible") {
                    HStack {
                        Text("Presets")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("OpenRouter") {
                            translation.config.apiEndpoint = OpenAICompatibleLyricsTranslator.openRouterEndpoint
                            translation.config.model = OpenAICompatibleLyricsTranslator.defaultModel
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("OpenAI") {
                            translation.config.apiEndpoint = OpenAICompatibleLyricsTranslator.openAIEndpoint
                            translation.config.model = "gpt-4o-mini"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Ollama") {
                            translation.config.apiEndpoint = OpenAICompatibleLyricsTranslator.ollamaEndpoint
                            translation.config.model = "llama3.2"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    TextField(
                        "API Base URL",
                        text: $translation.config.apiEndpoint,
                        prompt: Text(OpenAICompatibleLyricsTranslator.openRouterEndpoint)
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif

                    TextField(
                        "Model",
                        text: $translation.config.model,
                        prompt: Text(OpenAICompatibleLyricsTranslator.defaultModel)
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    SecureField("API Key (optional for localhost)", text: $translation.apiKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif

                    Button {
                        Task {
                            let result = await translationStore.testOpenAIConnection()
                            switch result {
                            case let .success(sample):
                                testSucceeded = true
                                testStatusMessage = sample.isEmpty
                                    ? "Connected successfully."
                                    : "Sample: \(sample)"
                            case let .failure(error):
                                testSucceeded = false
                                testStatusMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Text("Test Translation")
                            Spacer()
                            if translationStore.isTestingConnection {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(translationStore.isTestingConnection)

                    if let testStatusMessage {
                        Text(testStatusMessage)
                            .font(.caption)
                            .foregroundStyle(testSucceeded ? .green : .red)
                    }
                }
            }

            Section("Cache") {
                Button("Clear Translation Cache") {
                    translationStore.clearCache()
                }

                if let error = translationStore.lastErrorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Lyrics Translation")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
