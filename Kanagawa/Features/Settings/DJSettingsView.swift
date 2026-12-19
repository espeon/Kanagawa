import KanagawaCore
import SwiftUI
import UniformTypeIdentifiers

struct DJSettingsView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(LyricsTranslationStore.self) private var translationStore

    @State private var voiceStatusMessage: String?
    @State private var voiceTestSucceeded = false

    private static let directionPresets: [(name: String, text: String)] = [
        ("Dry & brief", "Keep lines short and deadpan. One quick sentence max, no hype, skip trivia unless it's genuinely interesting."),
        ("College radio", "Act like a sharp college radio host. Grounded, direct, and focused on mood, texture, and momentum."),
        ("Music nerd", "Share one sharp detail about production, songwriting, era, or how the incoming track connects to the scene."),
        ("Playful", "Be upbeat and light with dry humor, still concise and never cheesy.")
    ]

    var body: some View {
        @Bindable var dj = djStore

        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    LongFormTextEditor(
                        title: "DJ Directions",
                        placeholder: "Describe how the DJ should act, speak, and curate sets. e.g. Dry and brief, college radio vibe, skip track trivia, lean toward album cuts.",
                        text: $dj.llmConfig.customDirections,
                        minHeight: 120
                    )

                    HStack(spacing: 12) {
                        Menu("Presets") {
                            ForEach(Self.directionPresets, id: \.name) { preset in
                                Button(preset.name) {
                                    dj.llmConfig.customDirections = preset.text
                                }
                            }
                        }
                        .controlSize(.small)

                        if !djStore.llmConfig.customDirections.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Clear", role: .destructive) {
                                dj.llmConfig.customDirections = ""
                            }
                            .font(.caption)
                        }
                    }
                }

                Picker("Player Takeovers", selection: $dj.voiceConfig.takeoverFrequency) {
                    ForEach(DJTakeoverFrequency.allCases) { frequency in
                        Text(frequency.displayName).tag(frequency)
                    }
                }

                Toggle("Auto-continue when queue ends", isOn: $dj.voiceConfig.autoContinueWhenQueueEnds)
            } header: {
                Text("Behavior")
            } footer: {
                Text("Directions shape the DJ's tone, pacing, and curatorial habits across intros, breaks, and chat.")
            }

            Section {
                Toggle("DJ Voice Audio", isOn: $dj.voiceConfig.voiceEnabled)

                NavigationLink {
                    DJVoiceProviderSettingsView()
                } label: {
                    LabeledContent("Voice & Cloning") {
                        Text(voiceProviderSummary)
                            .foregroundStyle(.secondary)
                    }
                }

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
                Text("Voice")
            }

            Section {
                NavigationLink {
                    DJModelSettingsView()
                } label: {
                    LabeledContent("Language Model") {
                        Text(llmSummary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } header: {
                Text("Model")
            } footer: {
                Text("Separate from Lyrics Translation so you can pair a lighter translator with a stronger DJ model.")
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
        .onAppear {
            djStore.refreshPocketTTSModelStatus()
            djStore.refreshReverbTTSModelStatus()
        }
    }

    private var voiceProviderSummary: String {
        switch djStore.voiceConfig.provider {
        case .none:
            return "Off"
        case .openRouter:
            return "OpenRouter"
        case .fishAudioNative:
            return "Fish Audio"
        case .gradium:
            return "Gradium"
        case .inworld:
            return "Inworld"
        case .pocketTTS:
            if !djStore.pocketTTSModelInstalled {
                return "Pocket TTS · Not downloaded"
            }
            return djStore.voiceConfig.pocketTTSUseReferenceAudio ? "Pocket TTS · Cloned" : "Pocket TTS"
        case .reverbTTS:
            if !djStore.reverbTTSModelInstalled {
                return "Reverb-TTS · Not downloaded"
            }
            return djStore.voiceConfig.reverbTTSUseCustomVoice ? "Reverb-TTS · Cloned" : "Reverb-TTS"
        }
    }

    private var llmSummary: String {
        if djStore.llmConfig.useTranslationCredentials && translationStore.apiKey.isEmpty {
            return DJAgent.isAppleIntelligenceAvailable ? "Apple Intelligence" : "Not configured"
        }
        let modelName = djStore.llmConfig.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortModel = modelName.isEmpty ? "Default" : modelName
        return djStore.llmConfig.useTranslationCredentials ? "Shared · \(shortModel)" : shortModel
    }
}

// MARK: - Language Model Settings

private struct DJModelSettingsView: View {
    @Environment(DJStore.self) private var djStore
    @Environment(LyricsTranslationStore.self) private var translationStore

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
            } header: {
                Text("Connection")
            }

            Section {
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
                Text("Model")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Language Model")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - Voice Provider & Cloning Settings

private struct DJVoiceProviderSettingsView: View {
    @Environment(DJStore.self) private var djStore

    private enum AudioImportPurpose {
        case fishReference
        case inworldClone
        case pocketTTSReference
        case reverbTTSReference
        case reverbTTSVoiceJSON

        var allowedContentTypes: [UTType] {
            self == .reverbTTSVoiceJSON ? [.json] : [.audio]
        }
    }

    @State private var isReferenceImporterPresented = false
    @State private var isVoiceCloneConsentPresented = false
    @State private var pendingAudioImportPurpose: AudioImportPurpose?
    @State private var audioImportPurpose: AudioImportPurpose = .fishReference
    @State private var voiceStatusMessage: String?
    @State private var voiceTestSucceeded = false
    @State private var referenceImportError: String?
    @State private var gradiumVoicesError: String?
    @State private var inworldVoicesError: String?
    @State private var inworldCloneStatus: String?
    @State private var inworldCloneSucceeded = false
    @State private var pocketTTSError: String?
    @State private var reverbTTSError: String?
    @State private var reverbTTSCloneStatus: String?
    @State private var reverbTTSCloneSucceeded = false

    var body: some View {
        @Bindable var dj = djStore

        Form {
            Section {
                Picker("Provider", selection: $dj.voiceConfig.provider) {
                    ForEach(DJVoiceProviderKind.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
            } footer: {
                providerFooter
            }

            switch djStore.voiceConfig.provider {
            case .none:
                EmptyView()
            case .openRouter:
                openRouterSections(dj: $dj)
            case .fishAudioNative:
                fishAudioSections(dj: $dj)
            case .gradium:
                gradiumSections(dj: $dj)
            case .inworld:
                inworldSections(dj: $dj)
            case .pocketTTS:
                pocketTTSSections(dj: $dj)
            case .reverbTTS:
                reverbTTSSections(dj: $dj)
            }

            if djStore.voiceConfig.provider != .none {
                Section("Test") {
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
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Voice & Cloning")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert("Voice Cloning Permission", isPresented: $isVoiceCloneConsentPresented) {
            Button("Cancel", role: .cancel) {
                pendingAudioImportPurpose = nil
            }
            Button("I Agree") {
                guard let purpose = pendingAudioImportPurpose else { return }
                pendingAudioImportPurpose = nil
                audioImportPurpose = purpose
                // Defer presentation until after the alert dismisses so SwiftUI does not drop the file importer.
                Task { @MainActor in
                    isReferenceImporterPresented = true
                }
            }
        } message: {
            Text("I have permission to use this voice, and I agree not to use this feature to deceive anybody.")
        }
        .fileImporter(
            isPresented: $isReferenceImporterPresented,
            allowedContentTypes: audioImportPurpose.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .onAppear {
            djStore.refreshPocketTTSModelStatus()
            djStore.refreshReverbTTSModelStatus()
        }
    }

    @ViewBuilder
    private var providerFooter: some View {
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
        case .reverbTTS:
            Text("Runs Software Mansion's Reverb-TTS (~297M params) on-device using ExecuTorch MLX for the backbone and CoreML for the codec decoder. Includes 16 preset voices across 7 languages (weights CC BY-NC 4.0).")
        }
    }

    @ViewBuilder
    private func openRouterSections(dj: Bindable<DJStore>) -> some View {
        Section("Credentials & Model") {
            TextField(
                "Voice Model",
                text: dj.voiceConfig.openRouterModel,
                prompt: Text("fish-audio/s3-pro:free")
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif

            Toggle("Use DJ LLM OpenRouter Key", isOn: dj.voiceConfig.useLLMKeyForOpenRouterVoice)

            if !djStore.voiceConfig.useLLMKeyForOpenRouterVoice {
                SecureField("OpenRouter Voice API Key", text: dj.openRouterVoiceAPIKey)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            }
        }
    }

    @ViewBuilder
    private func fishAudioSections(dj: Bindable<DJStore>) -> some View {
        Section("Credentials") {
            SecureField("Fish Audio API Key", text: dj.fishAudioAPIKey)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }

        Section("Voice") {
            TextField(
                "Reference ID (optional)",
                text: dj.voiceConfig.fishReferenceID,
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
                        requestAudioImport(for: .fishReference)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            LongFormTextEditor(
                title: "Reference Transcript (optional)",
                placeholder: "Exact words spoken in the reference clip.",
                text: dj.voiceConfig.referenceTranscript,
                minHeight: 96
            )

            if let referenceImportError {
                Text(referenceImportError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func gradiumSections(dj: Bindable<DJStore>) -> some View {
        Section("Credentials") {
            HStack {
                Text("Region")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Global") {
                    dj.voiceConfig.gradiumEndpoint.wrappedValue = GradiumVoiceProvider.defaultBaseURL
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("US") {
                    dj.voiceConfig.gradiumEndpoint.wrappedValue = GradiumVoiceProvider.usBaseURL
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("EU") {
                    dj.voiceConfig.gradiumEndpoint.wrappedValue = GradiumVoiceProvider.euBaseURL
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            TextField(
                "API Base URL",
                text: dj.voiceConfig.gradiumEndpoint,
                prompt: Text(GradiumVoiceProvider.defaultBaseURL)
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif

            SecureField("Gradium API Key", text: dj.gradiumAPIKey)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }

        Section("Voice") {
            TextField(
                "Voice ID",
                text: dj.voiceConfig.gradiumVoiceID,
                prompt: Text("YTpq7expH9539ERJ")
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif

            if !djStore.gradiumVoices.isEmpty {
                Picker("Loaded Voices", selection: dj.voiceConfig.gradiumVoiceID) {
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
        }
    }

    @ViewBuilder
    private func inworldSections(dj: Bindable<DJStore>) -> some View {
        Section("Credentials & Model") {
            SecureField("Inworld API Key", text: dj.inworldAPIKey)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif

            TextField(
                "Model ID",
                text: dj.voiceConfig.inworldModelID,
                prompt: Text("inworld-tts-2")
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        }

        Section("Voice") {
            TextField(
                "Voice ID",
                text: dj.voiceConfig.inworldVoiceID,
                prompt: Text("Ashley")
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif

            if !djStore.inworldVoices.isEmpty {
                Picker("Loaded Voices", selection: dj.voiceConfig.inworldVoiceID) {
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
        }

        Section("Clone a Voice") {
            TextField(
                "Clone Voice Name",
                text: dj.voiceConfig.inworldCloneName,
                prompt: Text("Kanagawa DJ")
            )

            TextField(
                "Clone Language Code",
                text: dj.voiceConfig.inworldCloneLangCode,
                prompt: Text("EN_US")
            )
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.characters)
            #endif

            Button {
                requestAudioImport(for: .inworldClone)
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
        }
    }

    @ViewBuilder
    private func pocketTTSSections(dj: Bindable<DJStore>) -> some View {
        Section("On-Device Model") {
            Picker("Model Variant", selection: dj.voiceConfig.pocketTTSModelVariant) {
                ForEach(PocketTTSModelVariant.allCases) { variant in
                    Text(variant.displayName).tag(variant)
                }
            }

            if djStore.voiceConfig.pocketTTSModelVariant == .voiceCloning {
                SecureField("Hugging Face Token (hf_…)", text: dj.huggingFaceToken)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            }

            LabeledContent("Status") {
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
        }

        Section("Voice") {
            Toggle("Clone Voice from Reference Audio", isOn: dj.voiceConfig.pocketTTSUseReferenceAudio)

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
                            requestAudioImport(for: .pocketTTSReference)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                Picker("Voice", selection: dj.voiceConfig.pocketTTSVoiceIndex) {
                    ForEach(PocketTTSVoiceOption.allVoices) { voice in
                        Text(voice.name).tag(voice.index)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func reverbTTSSections(dj: Bindable<DJStore>) -> some View {
        Section {
            Picker("Model Variant", selection: dj.voiceConfig.reverbTTSModelVariant) {
                ForEach(ReverbModelVariant.allCases) { variant in
                    Text(variant.displayName).tag(variant)
                }
            }

            LabeledContent("Status") {
                if let installed = djStore.installedReverbTTSVariant {
                    let label = installed == .int8 ? "INT8" : "INT4"
                    let size = ByteCountFormatter.string(fromByteCount: djStore.reverbTTSModelBytes, countStyle: .file)
                    Text("\(label) • \(size)")
                        .foregroundStyle(.green)
                } else {
                    Text("Not Downloaded")
                        .foregroundStyle(.secondary)
                }
            }

            if djStore.isDownloadingReverbTTSModel {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: djStore.reverbTTSDownloadProgress)
                    Text(djStore.reverbTTSDownloadLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                if djStore.installedReverbTTSVariant != djStore.voiceConfig.reverbTTSModelVariant {
                    Button("Download \(djStore.voiceConfig.reverbTTSModelVariant.displayName)") {
                        reverbTTSError = nil
                        Task {
                            let result = await djStore.downloadReverbTTSModel()
                            if case let .failure(error) = result {
                                reverbTTSError = error.localizedDescription
                            }
                        }
                    }
                }

                if djStore.reverbTTSModelInstalled {
                    Button("Delete Reverb-TTS Model", role: .destructive) {
                        Task { await djStore.deleteReverbTTSModel() }
                    }
                }
            }

            if let reverbTTSError {
                Text(reverbTTSError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("On-Device Model")
        } footer: {
            Text("ExecuTorch MLX runs on Apple Silicon Macs and physical iOS devices (not the iOS Simulator).")
        }

        Section {
            Toggle("Clone Voice from Reference Audio", isOn: dj.voiceConfig.reverbTTSUseCustomVoice)

            if djStore.voiceConfig.reverbTTSUseCustomVoice {
                Picker("Encoder Variant", selection: dj.voiceConfig.reverbTTSEncoderVariant) {
                    ForEach(ReverbEncoderVariant.allCases) { variant in
                        Text(variant.displayName).tag(variant)
                    }
                }

                LabeledContent("Cloning Encoder") {
                    if let installed = djStore.installedReverbTTSEncoderVariant {
                        Text("\(installed.shortLabel) Ready")
                            .foregroundStyle(.green)
                    } else {
                        Text("Not Downloaded")
                            .foregroundStyle(.secondary)
                    }
                }

                if djStore.isDownloadingReverbTTSEncoder {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: djStore.reverbTTSEncoderDownloadProgress)
                        Text(djStore.reverbTTSEncoderDownloadLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if djStore.installedReverbTTSEncoderVariant != djStore.voiceConfig.reverbTTSEncoderVariant {
                        Button("Download \(djStore.voiceConfig.reverbTTSEncoderVariant.displayName)") {
                            reverbTTSError = nil
                            Task {
                                let result = await djStore.downloadReverbTTSEncoder()
                                if case let .failure(error) = result {
                                    reverbTTSError = error.localizedDescription
                                }
                            }
                        }
                    }

                    if djStore.reverbTTSEncoderInstalled {
                        Button("Delete Cloning Encoder", role: .destructive) {
                            Task { await djStore.deleteReverbTTSEncoder() }
                        }
                    }
                }

                Picker("Reference Language", selection: dj.voiceConfig.reverbTTSCustomLanguage) {
                    ForEach(ReverbTTSVoiceOption.supportedLanguages, id: \.code) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }

                LongFormTextEditor(
                    title: "Reference Transcript",
                    placeholder: "Exact words spoken in the reference clip.",
                    text: dj.voiceConfig.reverbTTSCustomTranscript,
                    minHeight: 108
                )

                LabeledContent("Cloned Voice") {
                    HStack(spacing: 8) {
                        if djStore.isEncodingReverbTTSVoice {
                            ProgressView()
                                .controlSize(.small)
                            Text("Encoding…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            if djStore.reverbTTSCustomVoiceReady {
                                Text("Saved")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Button("Clear", role: .destructive) {
                                    Task {
                                        await djStore.clearReverbTTSCustomVoice()
                                        reverbTTSCloneStatus = nil
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button(djStore.reverbTTSCustomVoiceReady ? "Replace…" : "Choose Audio…") {
                                requestAudioImport(for: .reverbTTSReference)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(
                                !djStore.reverbTTSEncoderInstalled
                                    || djStore.voiceConfig.reverbTTSCustomTranscript
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                        .isEmpty
                            )
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button("Import Voice JSON…") {
                        requestAudioImport(for: .reverbTTSVoiceJSON)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let exportURL = djStore.reverbTTSCustomVoiceExportURL {
                        ShareLink("Export JSON…", item: exportURL)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }

                if let reverbTTSCloneStatus {
                    Text(reverbTTSCloneStatus)
                        .font(.caption)
                        .foregroundStyle(reverbTTSCloneSucceeded ? .green : .red)
                }
            } else {
                Picker("Voice", selection: dj.voiceConfig.reverbTTSVoiceID) {
                    ForEach(ReverbTTSVoiceOption.allVoices) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
            }
        } header: {
            Text("Voice")
        } footer: {
            if djStore.voiceConfig.reverbTTSUseCustomVoice {
                Text("Encoding on-device requires a CoreML encoder (INT8 or INT4), a 1–20s clip, and its exact transcript. Or import a pre-encoded custom_voice.json with no encoder download.")
            }
        }

        Section("Playback") {
            LabeledContent("Speed") {
                HStack(spacing: 8) {
                    Slider(value: dj.voiceConfig.reverbTTSSpeed, in: 0.75...1.4, step: 0.05)
                        .frame(maxWidth: 160)
                    Text(String(format: "%.2f×", djStore.voiceConfig.reverbTTSSpeed))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func requestAudioImport(for purpose: AudioImportPurpose) {
        pendingAudioImportPurpose = purpose
        isVoiceCloneConsentPresented = true
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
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
            case .reverbTTSReference:
                reverbTTSCloneStatus = nil
                Task {
                    let encodeResult = await djStore.importAndEncodeReverbTTSVoice(from: url)
                    switch encodeResult {
                    case let .success(voice):
                        reverbTTSCloneSucceeded = true
                        reverbTTSCloneStatus = String(format: "Cloned voice saved (%.1fs clip).", Double(voice.frameCount) / Double(ReverbTextPipeline.frameRate))
                    case let .failure(error):
                        reverbTTSCloneSucceeded = false
                        reverbTTSCloneStatus = error.localizedDescription
                    }
                }
            case .reverbTTSVoiceJSON:
                reverbTTSCloneStatus = nil
                Task {
                    let importResult = await djStore.importReverbTTSVoiceJSON(from: url)
                    switch importResult {
                    case let .success(voice):
                        reverbTTSCloneSucceeded = true
                        reverbTTSCloneStatus = String(format: "Imported voice JSON (%.1fs clip).", Double(voice.frameCount) / Double(ReverbTextPipeline.frameRate))
                    case let .failure(error):
                        reverbTTSCloneSucceeded = false
                        reverbTTSCloneStatus = error.localizedDescription
                    }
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
            case .reverbTTSReference, .reverbTTSVoiceJSON:
                reverbTTSCloneSucceeded = false
                reverbTTSCloneStatus = error.localizedDescription
            }
        }
    }
}

private struct LongFormTextEditor: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 108

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .frame(minHeight: minHeight, alignment: .topLeading)
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
            )
        }
        .padding(.vertical, 2)
    }
}
