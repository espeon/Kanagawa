import KanagawaCore
import SwiftUI
import UniformTypeIdentifiers

struct DJSettingsView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(LyricsTranslationStore.self) private var translationStore

    private enum AudioImportPurpose {
        case fishReference
        case inworldClone
        case pocketTTSReference
    }

    @State private var isReferenceImporterPresented = false
    @State private var audioImportPurpose: AudioImportPurpose = .fishReference
    @State private var voiceStatusMessage: String?
    @State private var voiceTestSucceeded = false
    @State private var referenceImportError: String?
    @State private var gradiumVoicesError: String?
    @State private var inworldVoicesError: String?
    @State private var inworldCloneStatus: String?
    @State private var inworldCloneSucceeded = false
    @State private var pocketTTSError: String?

    var body: some View {
        @Bindable var dj = djStore

        Form {
            Section {
                Toggle("Use Lyrics Translation API Key & Endpoint", isOn: $dj.llmConfig.useTranslationCredentials)

                if djStore.llmConfig.useTranslationCredentials {
                    LabeledContent("Endpoint") {
                        Text(translationStore.config.apiEndpoint)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    LabeledContent("API Key") {
                        let sharedKeyEmpty = translationStore.apiKey.isEmpty
                        Text(sharedKeyEmpty ? (DJAgent.isAppleIntelligenceAvailable ? "Apple Intelligence (Fallback)" : "Not set") : "Shared from Translation")
                            .foregroundStyle(sharedKeyEmpty && !DJAgent.isAppleIntelligenceAvailable ? .orange : .secondary)
                    }
                } else {
                    HStack {
                        Text("Presets")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("OpenRouter") {
                            dj.llmConfig.apiEndpoint = OpenAICompatibleLyricsTranslator.openRouterEndpoint
                            dj.llmConfig.model = "google/gemini-2.5-flash"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("OpenAI") {
                            dj.llmConfig.apiEndpoint = OpenAICompatibleLyricsTranslator.openAIEndpoint
                            dj.llmConfig.model = "gpt-4o"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Ollama") {
                            dj.llmConfig.apiEndpoint = OpenAICompatibleLyricsTranslator.ollamaEndpoint
                            dj.llmConfig.model = "llama3.2"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    TextField(
                        "API Base URL",
                        text: $dj.llmConfig.apiEndpoint,
                        prompt: Text(OpenAICompatibleLyricsTranslator.openRouterEndpoint)
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif

                    SecureField("DJ LLM API Key (optional for localhost)", text: $dj.llmAPIKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }

                TextField(
                    "DJ Model",
                    text: $dj.llmConfig.model,
                    prompt: Text("google/gemini-2.5-flash")
                )
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            } header: {
                Text("DJ Language Model")
            } footer: {
                Text("DJ keeps its own model selection so you can run a lightweight model for lyrics translation and a stronger model for music curation and chat.")
            }

            Section {
                Picker("Voice Provider", selection: $dj.voiceConfig.provider) {
                    ForEach(DJVoiceProviderKind.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }

                if djStore.voiceConfig.provider == .openRouter {
                    TextField(
                        "Voice Model",
                        text: $dj.voiceConfig.openRouterModel,
                        prompt: Text("fish-audio/s3-pro:free")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    Toggle("Use DJ LLM OpenRouter Key", isOn: $dj.voiceConfig.useLLMKeyForOpenRouterVoice)

                    if !djStore.voiceConfig.useLLMKeyForOpenRouterVoice {
                        SecureField("OpenRouter Voice API Key", text: $dj.openRouterVoiceAPIKey)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                    }
                } else if djStore.voiceConfig.provider == .fishAudioNative {
                    SecureField("Fish Audio API Key", text: $dj.fishAudioAPIKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif

                    TextField(
                        "Reference ID (optional)",
                        text: $dj.voiceConfig.fishReferenceID,
                        prompt: Text("Saved Fish Audio voice ID")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    LabeledContent("Reference Audio Clip") {
                        HStack(spacing: 8) {
                            if let path = djStore.voiceConfig.referenceAudioPath {
                                Text(URL(fileURLWithPath: path).lastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Button("Clear", role: .destructive) {
                                    djStore.clearReferenceAudio()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button(djStore.voiceConfig.referenceAudioPath == nil ? "Choose Audio…" : "Replace…") {
                                audioImportPurpose = .fishReference
                                isReferenceImporterPresented = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    TextField(
                        "Reference Transcript (optional)",
                        text: $dj.voiceConfig.referenceTranscript,
                        prompt: Text("Exact words spoken in the reference clip")
                    )

                    if let referenceImportError {
                        Text(referenceImportError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else if djStore.voiceConfig.provider == .gradium {
                    HStack {
                        Text("Region")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Global") {
                            dj.voiceConfig.gradiumEndpoint = GradiumVoiceProvider.defaultBaseURL
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("US") {
                            dj.voiceConfig.gradiumEndpoint = GradiumVoiceProvider.usBaseURL
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("EU") {
                            dj.voiceConfig.gradiumEndpoint = GradiumVoiceProvider.euBaseURL
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    TextField(
                        "API Base URL",
                        text: $dj.voiceConfig.gradiumEndpoint,
                        prompt: Text(GradiumVoiceProvider.defaultBaseURL)
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif

                    SecureField("Gradium API Key", text: $dj.gradiumAPIKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif

                    TextField(
                        "Voice ID",
                        text: $dj.voiceConfig.gradiumVoiceID,
                        prompt: Text("YTpq7expH9539ERJ")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    if !djStore.gradiumVoices.isEmpty {
                        Picker("Loaded Voices", selection: $dj.voiceConfig.gradiumVoiceID) {
                            ForEach(djStore.gradiumVoices) { voice in
                                if let language = voice.language, !language.isEmpty {
                                    Text("\(voice.name) (\(language))").tag(voice.id)
                                } else {
                                    Text(voice.name).tag(voice.id)
                                }
                            }
                        }
                    }

                    Button {
                        gradiumVoicesError = nil
                        Task {
                            let result = await djStore.refreshGradiumVoices()
                            if case let .failure(error) = result {
                                gradiumVoicesError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Text("Load Voices")
                            Spacer()
                            if djStore.isLoadingGradiumVoices {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(djStore.isLoadingGradiumVoices)

                    if let gradiumVoicesError {
                        Text(gradiumVoicesError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else if djStore.voiceConfig.provider == .inworld {
                    SecureField("Inworld API Key", text: $dj.inworldAPIKey)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif

                    TextField(
                        "Model ID",
                        text: $dj.voiceConfig.inworldModelID,
                        prompt: Text("inworld-tts-2")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    TextField(
                        "Voice ID",
                        text: $dj.voiceConfig.inworldVoiceID,
                        prompt: Text("Ashley")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif

                    if !djStore.inworldVoices.isEmpty {
                        Picker("Loaded Voices", selection: $dj.voiceConfig.inworldVoiceID) {
                            ForEach(djStore.inworldVoices) { voice in
                                Text(voice.name).tag(voice.id)
                            }
                        }
                    }

                    Button {
                        inworldVoicesError = nil
                        Task {
                            let result = await djStore.refreshInworldVoices()
                            if case let .failure(error) = result {
                                inworldVoicesError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Text("Load Voices")
                            Spacer()
                            if djStore.isLoadingInworldVoices {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(djStore.isLoadingInworldVoices)

                    if let inworldVoicesError {
                        Text(inworldVoicesError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Divider()

                    TextField(
                        "Clone Voice Name",
                        text: $dj.voiceConfig.inworldCloneName,
                        prompt: Text("Kanagawa DJ")
                    )

                    TextField(
                        "Clone Language Code",
                        text: $dj.voiceConfig.inworldCloneLangCode,
                        prompt: Text("EN_US")
                    )
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif

                    Button {
                        audioImportPurpose = .inworldClone
                        isReferenceImporterPresented = true
                    } label: {
                        HStack {
                            Text("Clone Voice from Audio File…")
                            Spacer()
                            if djStore.isCloningInworldVoice {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(djStore.isCloningInworldVoice)

                    if let inworldCloneStatus {
                        Text(inworldCloneStatus)
                            .font(.caption)
                            .foregroundStyle(inworldCloneSucceeded ? .green : .red)
                    }
                } else if djStore.voiceConfig.provider == .pocketTTS {
                    Picker("Model Variant", selection: $dj.voiceConfig.pocketTTSModelVariant) {
                        ForEach(PocketTTSModelVariant.allCases) { variant in
                            Text(variant.displayName).tag(variant)
                        }
                    }

                    if djStore.voiceConfig.pocketTTSModelVariant == .voiceCloning {
                        SecureField("Hugging Face Token (hf_…)", text: $dj.huggingFaceToken)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                    }

                    LabeledContent("On-Device Model") {
                        if let installed = djStore.installedPocketTTSVariant {
                            let label = installed == .voiceCloning ? "Voice Cloning" : "Standard"
                            let size = ByteCountFormatter.string(fromByteCount: djStore.pocketTTSModelBytes, countStyle: .file)
                            Text("\(label) • \(size)")
                                .foregroundStyle(.green)
                        } else {
                            Text("Not Downloaded (~230 MB)")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if djStore.isDownloadingPocketTTSModel {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: djStore.pocketTTSDownloadProgress)
                            Text(djStore.pocketTTSDownloadLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        if djStore.installedPocketTTSVariant != djStore.voiceConfig.pocketTTSModelVariant {
                            Button(
                                djStore.voiceConfig.pocketTTSModelVariant == .voiceCloning
                                    ? "Download Voice Cloning Model (~230 MB)"
                                    : "Download Standard Model (~230 MB)"
                            ) {
                                pocketTTSError = nil
                                Task {
                                    let result = await djStore.downloadPocketTTSModel()
                                    if case let .failure(error) = result {
                                        pocketTTSError = error.localizedDescription
                                    }
                                }
                            }
                        }

                        if djStore.pocketTTSModelInstalled {
                            Button("Delete Pocket TTS Model", role: .destructive) {
                                Task { await djStore.deletePocketTTSModel() }
                            }
                        }
                    }

                    if let pocketTTSError {
                        Text(pocketTTSError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Toggle("Clone Voice from Reference Audio", isOn: $dj.voiceConfig.pocketTTSUseReferenceAudio)

                    if djStore.voiceConfig.pocketTTSUseReferenceAudio {
                        LabeledContent("Reference Audio Clip") {
                            HStack(spacing: 8) {
                                if let path = djStore.voiceConfig.pocketTTSReferenceAudioPath {
                                    Text(URL(fileURLWithPath: path).lastPathComponent)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Button("Clear", role: .destructive) {
                                        djStore.clearPocketTTSReferenceAudio()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                                Button(djStore.voiceConfig.pocketTTSReferenceAudioPath == nil ? "Choose Audio…" : "Replace…") {
                                    audioImportPurpose = .pocketTTSReference
                                    isReferenceImporterPresented = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    } else {
                        Picker("Voice", selection: $dj.voiceConfig.pocketTTSVoiceIndex) {
                            ForEach(PocketTTSVoiceOption.allVoices) { voice in
                                Text(voice.name).tag(voice.index)
                            }
                        }
                    }
                }

                Toggle("DJ Voice Audio", isOn: $dj.voiceConfig.voiceEnabled)

                Picker("Player Takeovers", selection: $dj.voiceConfig.takeoverFrequency) {
                    ForEach(DJTakeoverFrequency.allCases) { frequency in
                        Text(frequency.displayName).tag(frequency)
                    }
                }

                Toggle("Let DJ keep playing when my queue ends", isOn: $dj.voiceConfig.autoContinueWhenQueueEnds)

                if djStore.voiceConfig.voiceEnabled && djStore.voiceConfig.provider != .none {
                    Toggle("Speak Chat Replies", isOn: $dj.voiceConfig.speakChatReplies)
                    Toggle("Duck Music During Voice", isOn: $dj.voiceConfig.duckMusic)

                    Button {
                        Task {
                            let result = await djStore.testVoice()
                            switch result {
                            case .success:
                                voiceTestSucceeded = true
                                voiceStatusMessage = "Voice playback succeeded."
                            case let .failure(error):
                                voiceTestSucceeded = false
                                voiceStatusMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Text("Test Voice")
                            Spacer()
                            if djStore.isTestingVoice {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .disabled(djStore.isTestingVoice)

                    if let voiceStatusMessage {
                        Text(voiceStatusMessage)
                            .font(.caption)
                            .foregroundStyle(voiceTestSucceeded ? .green : .red)
                    }
                }
            } header: {
                Text("DJ Voice")
            } footer: {
                switch djStore.voiceConfig.provider {
                case .none:
                    Text("DJ sets and chat will run silently without synthesized speech.")
                case .openRouter:
                    Text("Uses OpenRouter's /api/v1/audio/speech endpoint (e.g. fish-audio/s3-pro:free). OpenRouter's speech schema does not accept custom reference audio clips.")
                case .fishAudioNative:
                    Text("Uses Fish Audio's native /v1/tts endpoint, supporting either a Fish Audio reference_id or an uploaded local reference audio clip and transcript.")
                case .gradium:
                    Text("Uses Gradium's REST /post/speech/tts endpoint with x-api-key authentication and WAV output.")
                case .inworld:
                    Text("Uses Inworld AI's /tts/v1/voice endpoint with Basic API key auth and instant voice cloning from a 3–15s audio sample.")
                case .pocketTTS:
                    Text("Runs Kyutai's Pocket TTS (~117M params) completely on-device (macOS & iOS). Select Voice Cloning (with a Hugging Face token after accepting kyutai/pocket-tts terms) to clone any reference audio clip.")
                }
            }

            Section("Session") {
                Button("Clear DJ Chat & Direction", role: .destructive) {
                    djStore.resetSessionChat()
                }
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("DJ")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $isReferenceImporterPresented,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                switch audioImportPurpose {
                case .fishReference:
                    referenceImportError = nil
                    do {
                        _ = try djStore.importReferenceAudio(from: url)
                    } catch {
                        referenceImportError = error.localizedDescription
                    }
                case .inworldClone:
                    inworldCloneStatus = nil
                    Task {
                        let cloneResult = await djStore.cloneInworldVoice(from: url)
                        switch cloneResult {
                        case let .success(voiceID):
                            inworldCloneSucceeded = true
                            inworldCloneStatus = "Cloned voice ready: \(voiceID)"
                        case let .failure(error):
                            inworldCloneSucceeded = false
                            inworldCloneStatus = error.localizedDescription
                        }
                    }
                case .pocketTTSReference:
                    pocketTTSError = nil
                    do {
                        _ = try djStore.importPocketTTSReferenceAudio(from: url)
                    } catch {
                        pocketTTSError = error.localizedDescription
                    }
                }
            case let .failure(error):
                switch audioImportPurpose {
                case .fishReference:
                    referenceImportError = error.localizedDescription
                case .inworldClone:
                    inworldCloneSucceeded = false
                    inworldCloneStatus = error.localizedDescription
                case .pocketTTSReference:
                    pocketTTSError = error.localizedDescription
                }
            }
        }
        .onAppear {
            djStore.refreshPocketTTSModelStatus()
        }
    }
}
