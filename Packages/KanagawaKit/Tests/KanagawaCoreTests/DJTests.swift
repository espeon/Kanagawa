import Foundation
import Testing
@testable import KanagawaCore

@Test func djSetPlanFiltersHallucinatedAndDuplicateTrackIDs() throws {
    let raw = """
    ```json
    {
      "theme": "Late Night Synth",
      "track_ids": ["t1", "hallucinated", "t2", "t1", "t3"],
      "intro_script": "[chuckle] Keeping it atmospheric tonight."
    }
    ```
    """

    let plan = try DJAgent.parseSetPlanResponse(raw, validIDs: ["t1", "t2", "t3"])
    #expect(plan.theme == "Late Night Synth")
    #expect(plan.trackIDs == ["t1", "t2", "t3"])
    #expect(plan.introScript == "[chuckle] Keeping it atmospheric tonight.")
}

@Test func djSetPlanThrowsWhenOnlyInvalidTrackIDsReturned() {
    let raw = #"{"theme": "Empty", "track_ids": ["fake1", "fake2"], "intro_script": "Hi"}"#
    #expect(throws: DJAgentError.noValidTracksSelected) {
        try DJAgent.parseSetPlanResponse(raw, validIDs: ["real1", "real2"])
    }
}

@Test func openRouterVoiceProviderBuildsExpectedSpeechRequest() throws {
    let provider = OpenRouterVoiceProvider(apiKey: "or-test-key", model: "fish-audio/s3-pro:free")
    let request = try provider.buildRequest(text: "Up next, something chill.")

    #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/audio/speech")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer or-test-key")

    let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
    #expect(body?["model"] as? String == "fish-audio/s3-pro:free")
    #expect(body?["input"] as? String == "Up next, something chill.")
    #expect(body?["response_format"] as? String == "mp3")
    let routing = body?["provider"] as? [String: Any]
    #expect(routing?["only"] as? [String] == ["fish-audio"])
}

@Test func fishAudioNativeVoiceProviderBuildsReferenceIDAndAudioReferenceRequests() throws {
    let idProvider = FishAudioNativeVoiceProvider(apiKey: "fish-key", referenceID: "ref-123")
    let idReq = try idProvider.buildRequest(text: "Hello")
    #expect(idReq.url?.absoluteString == "https://api.fish.audio/v1/tts")
    #expect(idReq.value(forHTTPHeaderField: "Authorization") == "Bearer fish-key")
    let idBody = try JSONSerialization.jsonObject(with: try #require(idReq.httpBody)) as? [String: Any]
    #expect(idBody?["reference_id"] as? String == "ref-123")
    #expect(idBody?["format"] as? String == "mp3")

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("dj-ref-\(UUID().uuidString).wav")
    let sampleBytes = Data([0x52, 0x49, 0x46, 0x46])
    try sampleBytes.write(to: tempURL)
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let clipProvider = FishAudioNativeVoiceProvider(
        apiKey: "fish-key",
        referenceAudioPath: tempURL.path,
        referenceTranscript: "Sample clip words"
    )
    let clipReq = try clipProvider.buildRequest(text: "Testing clone")
    let clipBody = try JSONSerialization.jsonObject(with: try #require(clipReq.httpBody)) as? [String: Any]
    let refs = clipBody?["references"] as? [[String: Any]]
    #expect(refs?.count == 1)
    #expect(refs?.first?["audio"] as? String == sampleBytes.base64EncodedString())
    #expect(refs?.first?["text"] as? String == "Sample clip words")
}

@Test func queueStateDJMutationsKeepCurrentTrackAndModifyUpcoming() {
    func track(_ id: String) -> Track {
        Track(id: id, title: "Title \(id)", artist: "Artist \(id)", duration: 180)
    }

    var queue = QueueState()
    queue.replaceQueue(with: [track("0"), track("1"), track("2")], startingAt: 1)

    queue.replaceUpcoming(with: [track("a"), track("b")])
    #expect(queue.items.map(\.track.id) == ["0", "1", "a", "b"])
    #expect(queue.currentIndex == 1)

    queue.insertNext([track("x")])
    #expect(queue.items.map(\.track.id) == ["0", "1", "x", "a", "b"])

    queue.removeUpcoming(trackIDs: ["a", "1"]) // "1" is current, should remain
    #expect(queue.items.map(\.track.id) == ["0", "1", "x", "b"])
}

@Test func gradiumVoiceProviderBuildsExpectedRESTRequestAndParsesVoices() throws {
    let defaultProvider = GradiumVoiceProvider(
        apiKey: "gradium-key",
        voiceID: "YTpq7expH9539ERJ"
    )
    let req = try defaultProvider.buildRequest(text: "Next track coming right up.")
    #expect(req.url?.absoluteString == "https://api.gradium.ai/api/post/speech/tts")
    #expect(req.httpMethod == "POST")
    #expect(req.value(forHTTPHeaderField: "x-api-key") == "gradium-key")

    let body = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
    #expect(body?["text"] as? String == "Next track coming right up.")
    #expect(body?["voice_id"] as? String == "YTpq7expH9539ERJ")
    #expect(body?["output_format"] as? String == "wav")
    #expect(body?["only_audio"] as? Bool == true)

    let usProvider = GradiumVoiceProvider(
        apiKey: "gradium-key",
        voiceID: "v1",
        baseURL: "https://us.api.gradium.ai/api/"
    )
    let usReq = try usProvider.buildRequest(text: "Hello US")
    #expect(usReq.url?.absoluteString == "https://us.api.gradium.ai/api/post/speech/tts")

    let voicesPayload = Data(#"[{"uid":"v1","name":"Emma","language":"en"},{"uid":"v2","name":"Leo","language":"fr"}]"#.utf8)
    let parsed = GradiumVoiceProvider.parseVoicesResponse(voicesPayload)
    #expect(parsed.count == 2)
    #expect(parsed.first?.id == "v1")
    #expect(parsed.first?.name == "Emma")
    #expect(parsed.first?.language == "en")
}

@Test func inworldVoiceProviderBuildsSynthesizeAndCloneRequestsAndDecodesAudio() throws {
    let provider = InworldVoiceProvider(
        apiKey: "inworld-raw-key",
        voiceID: "Ashley",
        modelID: "inworld-tts-2"
    )
    let req = try provider.buildSynthesizeRequest(text: "Spinning something fresh.")
    #expect(req.url?.absoluteString == "https://api.inworld.ai/tts/v1/voice")
    #expect(req.httpMethod == "POST")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Basic inworld-raw-key")

    let body = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
    #expect(body?["voiceId"] as? String == "Ashley")
    #expect(body?["modelId"] as? String == "inworld-tts-2")
    #expect(body?["text"] as? String == "Spinning something fresh.")
    let audioConfig = body?["audioConfig"] as? [String: Any]
    #expect(audioConfig?["audioEncoding"] as? String == "MP3")

    let rawMP3 = Data([0x49, 0x44, 0x33, 0x04])
    let synthPayload = try JSONSerialization.data(withJSONObject: ["audioContent": rawMP3.base64EncodedString()])
    let decoded = try InworldVoiceProvider.parseAudioContentResponse(synthPayload)
    #expect(decoded == rawMP3)

    let sampleWAV = Data([0x52, 0x49, 0x46, 0x46])
    let cloneReq = try provider.buildCloneRequest(
        displayName: "My Clone",
        langCode: "EN_US",
        audioData: sampleWAV
    )
    #expect(cloneReq.url?.absoluteString == "https://api.inworld.ai/voices/v1/voices:clone")
    let cloneBody = try JSONSerialization.jsonObject(with: try #require(cloneReq.httpBody)) as? [String: Any]
    #expect(cloneBody?["displayName"] as? String == "My Clone")
    #expect(cloneBody?["langCode"] as? String == "EN_US")
    let samples = cloneBody?["audioSamples"] as? [[String: Any]]
    #expect(samples?.first?["content"] as? String == sampleWAV.base64EncodedString())

    let clonedVoiceID = try InworldVoiceProvider.parseCloneResponse(
        Data(#"{"voiceId":"ws__my-clone-123"}"#.utf8)
    )
    #expect(clonedVoiceID == "ws__my-clone-123")

    let parsedVoices = InworldVoiceProvider.parseVoicesResponse(
        Data(#"{"voices":[{"voiceId":"Ashley","displayName":"Ashley","description":"Warm"}]}"#.utf8)
    )
    #expect(parsedVoices.count == 1)
    #expect(parsedVoices.first?.id == "Ashley")
}

@Test func pcmToWAVEncoderWritesValidRIFFHeaderAndSampleLength() {
    let wav = PCMToWAVEncoder.encode(samples: [0.0, 0.5, -0.5, 1.0], sampleRate: 24_000)
    #expect(wav.count == 44 + 8)
    #expect(String(data: wav.subdata(in: 0..<4), encoding: .ascii) == "RIFF")
    #expect(String(data: wav.subdata(in: 8..<12), encoding: .ascii) == "WAVE")
    #expect(String(data: wav.subdata(in: 36..<40), encoding: .ascii) == "data")
}

@Test func pocketTTSConfigDefaultsAndDownloadAuthHeaderBehavior() throws {
    let legacyJSON = Data(#"{"provider":"pocketTTS","openRouterModel":"fish-audio/s3-pro:free"}"#.utf8)
    let decoded = try JSONDecoder().decode(DJVoiceConfig.self, from: legacyJSON)
    #expect(decoded.provider == .pocketTTS)
    #expect(decoded.pocketTTSModelVariant == .standard)
    #expect(decoded.pocketTTSUseReferenceAudio == false)
    #expect(decoded.pocketTTSReferenceAudioPath == nil)

    let targetURL = URL(string: "\(PocketTTSModelManager.voiceCloningRepoBaseURL)/tts_b6369a24.safetensors")!
    let authedReq = PocketTTSModelManager.buildDownloadRequest(
        for: targetURL,
        requiresAuth: true,
        huggingFaceToken: "hf_secret_123"
    )
    #expect(authedReq.value(forHTTPHeaderField: "Authorization") == "Bearer hf_secret_123")

    let publicReq = PocketTTSModelManager.buildDownloadRequest(
        for: targetURL,
        requiresAuth: false,
        huggingFaceToken: "hf_secret_123"
    )
    #expect(publicReq.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func djSeedStrategyParserValidatesInputsAndSanitizeIntroCapsLength() {
    let chipJSON = #"```json {"strategy":"mood_chip","params":"p1","label":"Chill Nights"} ```"#
    #expect(
        DJAgent.parseSeedStrategyResponse(chipJSON, validChipParams: ["p1"], validTrackIDs: [])
            == .moodChip(params: "p1", label: "Chill Nights")
    )
    #expect(
        DJAgent.parseSeedStrategyResponse(chipJSON, validChipParams: ["other"], validTrackIDs: [])
            == nil
    )

    let radioJSON = #"{"strategy":"track_radio","track_id":"t1","label":"Deep Dive"}"#
    #expect(
        DJAgent.parseSeedStrategyResponse(radioJSON, validChipParams: [], validTrackIDs: ["t1"])
            == .trackRadio(trackID: "t1", label: "Deep Dive")
    )
    #expect(
        DJAgent.parseSeedStrategyResponse(radioJSON, validChipParams: [], validTrackIDs: ["t2"])
            == nil
    )

    let searchJSON = #"{"strategy":"search","query":"90s shoegaze","label":"Shoegaze"}"#
    #expect(
        DJAgent.parseSeedStrategyResponse(searchJSON, validChipParams: [], validTrackIDs: [])
            == .search(query: "90s shoegaze", label: "Shoegaze")
    )

    #expect(
        DJAgent.parseSeedStrategyResponse(#"{"strategy":"liked_rediscovery","label":"Vault"}"#, validChipParams: [], validTrackIDs: [])
            == .likedRediscovery(label: "Vault")
    )

    let messy = "  Line one.\n\nLine two   has   spaces.  "
    #expect(DJAgent.sanitizeIntroScript(messy) == "Line one. Line two has spaces.")

    let longScript = String(repeating: "Great vibes tonight. ", count: 25)
    let capped = DJAgent.sanitizeIntroScript(longScript, maxLength: 100)
    #expect(capped.count <= 101)
    #expect(capped.hasSuffix("."))
}

@Test func djCuratorFilterClassifiesShelvesCorrectly() {
    #expect(DJCuratorFilter.classifyShelf(title: "Albums for you") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Your daily discover") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Mixed for you") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Quick picks") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Listen again") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Forgotten favorites") == .personalized)
    #expect(DJCuratorFilter.classifyShelf(title: "Recommended albums") == .personalized)

    #expect(DJCuratorFilter.classifyShelf(title: "Covers and remixes") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Covers and remixes for you") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Top songs") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Global Top 100") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Trending") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Charts") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Holiday hits") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Today's biggest hits") == .excluded)
    #expect(DJCuratorFilter.classifyShelf(title: "Recommended music videos") == .excluded)

    #expect(DJCuratorFilter.classifyShelf(title: "New releases") == .neutral)
    #expect(DJCuratorFilter.classifyShelf(title: "Chill") == .neutral)
}

@Test func djCuratorFilterExtractsPersonalizedSeedsAndFiltersCoversAndRemixes() {
    func song(_ id: String, title: String, artist: String) -> Track {
        Track(id: id, title: title, artist: artist, duration: 200)
    }

    let shelves: [BrowseShelf] = [
        BrowseShelf(
            id: "s1",
            title: "Albums for you",
            items: [
                .album(AlbumSummary(id: "alb1", title: "Blue Rev", artist: "Alvvays")),
                .album(AlbumSummary(id: "alb_rem", title: "Blue Rev Remixes", artist: "Various"))
            ]
        ),
        BrowseShelf(
            id: "s2",
            title: "Mixed for you",
            items: [
                .playlist(PlaylistSummary(id: "pl_super", title: "My Supermix", author: "YouTube Music")),
                .playlist(PlaylistSummary(id: "pl_disc", title: "Discover Mix", author: "YouTube Music"))
            ]
        ),
        BrowseShelf(
            id: "s3",
            title: "Quick picks",
            items: [
                .song(song("t_ok", title: "Undercover", artist: "Lane 8")),
                .song(song("t_ok2", title: "Discover", artist: "Chvrches")),
                .song(song("t_cov", title: "Dreams (Acoustic Cover)", artist: "Someone")),
                .song(song("t_rem", title: "Midnight City (Eric Prydz Remix)", artist: "M83"))
            ]
        ),
        BrowseShelf(
            id: "s4",
            title: "Top songs",
            items: [
                .song(song("t_wham", title: "Last Christmas", artist: "Wham!"))
            ]
        ),
        BrowseShelf(
            id: "s5",
            title: "Covers and remixes",
            items: [
                .song(song("t_cov2", title: "Real Song", artist: "Real Artist"))
            ]
        ),
        BrowseShelf(
            id: "s6",
            title: "New releases",
            items: [
                .playlist(PlaylistSummary(id: "pl_neutral_super", title: "My Supermix 2", author: "YouTube Music")),
                .playlist(PlaylistSummary(id: "pl_neutral_pop", title: "Pop Rising", author: "YouTube Music")),
                .song(song("t_neutral", title: "Generic Single", artist: "Top Artist"))
            ]
        )
    ]

    let strictSeeds = DJCuratorFilter.extractPersonalizedSeeds(from: shelves)
    #expect(strictSeeds.albums.map(\.id) == ["alb1"])
    #expect(strictSeeds.playlists.map(\.id) == ["pl_super", "pl_disc", "pl_neutral_super"])
    #expect(strictSeeds.tracks.map(\.track.id) == ["t_ok", "t_ok2"])

    let allowRemixesSeeds = DJCuratorFilter.extractPersonalizedSeeds(
        from: shelves,
        allowCoversAndRemixes: true
    )
    #expect(allowRemixesSeeds.tracks.map(\.track.id) == ["t_ok", "t_ok2", "t_cov", "t_rem"])
}

@Test func djAgentParsesHomeSeedStrategiesAndRejectsUnknownBrowseIDs() {
    let playlistJSON = #"{"strategy":"home_playlist","browse_id":"pl_super","label":"Supermix"}"#
    #expect(
        DJAgent.parseSeedStrategyResponse(
            playlistJSON,
            validChipParams: [],
            validTrackIDs: [],
            validPlaylistIDs: ["pl_super"],
            validAlbumIDs: []
        ) == .homePlaylist(browseID: "pl_super", label: "Supermix")
    )
    #expect(
        DJAgent.parseSeedStrategyResponse(
            playlistJSON,
            validChipParams: [],
            validTrackIDs: [],
            validPlaylistIDs: ["other"],
            validAlbumIDs: []
        ) == nil
    )

    let albumJSON = #"{"strategy":"home_album","browse_id":"alb1","label":"Albums For You"}"#
    #expect(
        DJAgent.parseSeedStrategyResponse(
            albumJSON,
            validChipParams: [],
            validTrackIDs: [],
            validPlaylistIDs: [],
            validAlbumIDs: ["alb1"]
        ) == .homeAlbum(browseID: "alb1", label: "Albums For You")
    )
    #expect(
        DJAgent.parseSeedStrategyResponse(
            albumJSON,
            validChipParams: [],
            validTrackIDs: [],
            validPlaylistIDs: [],
            validAlbumIDs: []
        ) == nil
    )

    let homeJSON = #"{"strategy":"personalized_home","label":"Quick Picks"}"#
    #expect(
        DJAgent.parseSeedStrategyResponse(
            homeJSON,
            validChipParams: [],
            validTrackIDs: []
        ) == .personalizedHome(label: "Quick Picks")
    )
}

@Test func djAgentExtractsInlineToolCallsAndStripsLeakedMarkup() {
    let leakedModelTool = #"<|message_model|>search_songs<|content_invoke_tool_json|>{"name":"search_songs","args":{"query":"Hue and Eggplant"}}<|end_message|>"#
    let extracted1 = DJAgent.extractInlineToolCalls(from: leakedModelTool)
    #expect(extracted1.count == 1)
    #expect(extracted1.first?.name == "search_songs")
    #expect(DJToolArguments(rawJSON: extracted1.first?.argumentsJSON ?? "{}").string("query") == "Hue and Eggplant")

    let taggedToolCall = #"<tool_call>{"name":"replace_upcoming","arguments":{"track_ids":["a","b"],"theme":"Chill"}}</tool_call>"#
    let extracted2 = DJAgent.extractInlineToolCalls(from: taggedToolCall)
    #expect(extracted2.count == 1)
    #expect(extracted2.first?.name == "replace_upcoming")
    let args2 = DJToolArguments(rawJSON: extracted2.first?.argumentsJSON ?? "{}")
    #expect(args2.stringArray("track_ids") == ["a", "b"])
    #expect(args2.string("theme") == "Chill")

    let bareJSON = #"{"name":"skip_to_next","arguments":{}}"#
    let extracted3 = DJAgent.extractInlineToolCalls(from: bareJSON)
    #expect(extracted3.count == 1)
    #expect(extracted3.first?.name == "skip_to_next")

    let searchPlaylists = #"<tool_call>{"name":"search_playlists","arguments":{"query":"new UKG"}}</tool_call>"#
    let extracted4 = DJAgent.extractInlineToolCalls(from: searchPlaylists)
    #expect(extracted4.count == 1)
    #expect(extracted4.first?.name == "search_playlists")
    #expect(DJToolArguments(rawJSON: extracted4.first?.argumentsJSON ?? "{}").string("query") == "new UKG")

    let collectionTracks = #"<tool_call>{"name":"get_collection_tracks","arguments":{"browse_id":"VLPL123"}}</tool_call>"#
    let extracted5 = DJAgent.extractInlineToolCalls(from: collectionTracks)
    #expect(extracted5.count == 1)
    #expect(extracted5.first?.name == "get_collection_tracks")
    #expect(DJToolArguments(rawJSON: extracted5.first?.argumentsJSON ?? "{}").string("browse_id") == "VLPL123")

    let unknownTool = #"<tool_call>{"name":"delete_database","arguments":{}}</tool_call>"#
    #expect(DJAgent.extractInlineToolCalls(from: unknownTool).isEmpty)

    let normalText = "Queued up some late-night shoegaze for you."
    #expect(DJAgent.extractInlineToolCalls(from: normalText).isEmpty)

    let mixedReply = """
    All set!
    <|message_model|>search_songs<|content_invoke_tool_json|>{"name":"search_songs","args":{"query":"Hue and Eggplant"}}<|end_message|>
    <tool_call>{"name":"replace_upcoming","arguments":{"track_ids":["a"]}}</tool_call>
    Enjoy the mix.
    """
    #expect(DJAgent.stripLeakedToolMarkup(from: mixedReply) == "All set!\n\n\nEnjoy the mix.")
    #expect(DJAgent.stripLeakedToolMarkup(from: normalText) == normalText)

    let wrappedProseReply = "<|message_model|>Queued up some new UKG for you.<|end_message|>"
    #expect(DJAgent.stripLeakedToolMarkup(from: wrappedProseReply) == "Queued up some new UKG for you.")

    let bareArgsModelTool = #"<|message_model|>search_playlists<|content_invoke_tool_json|>{"query":"new UKG"}<|end_message|>"#
    let extracted6 = DJAgent.extractInlineToolCalls(from: bareArgsModelTool)
    #expect(extracted6.count == 1)
    #expect(extracted6.first?.name == "search_playlists")
    #expect(DJToolArguments(rawJSON: extracted6.first?.argumentsJSON ?? "{}").string("query") == "new UKG")

    let collectionAliasTool = #"<|message_model|>get_collection_tracks<|content_invoke_tool_json|>{"name":"get_collection_tracks","args":{"collection_id":"VLPLAduTvGXrzRZGndeio-EsEKPetUg2KjgL"}}<|end_message|>"#
    let extracted7 = DJAgent.extractInlineToolCalls(from: collectionAliasTool)
    #expect(extracted7.count == 1)
    #expect(extracted7.first?.name == "get_collection_tracks")
    let args7 = DJToolArguments(rawJSON: extracted7.first?.argumentsJSON ?? "{}")
    #expect(args7.firstString(["browse_id", "collection_id", "playlist_id", "album_id", "id"]) == "VLPLAduTvGXrzRZGndeio-EsEKPetUg2KjgL")
}

@Test func djDeClaudeAndThinkingMarkupStripping() throws {
    let rawWithThinking = """
    <think>Maybe pick {"bad": true} first, no wait pick t1 and t2.</think>
    {"theme": "Indie Guitars", "track_ids": ["t1", "t2"], "intro_script": "Energy's up — Phoenix into Alvvays next -- tight snare transition."}
    """
    let plan = try DJAgent.parseSetPlanResponse(rawWithThinking, validIDs: ["t1", "t2"])
    #expect(plan.theme == "Indie Guitars")
    #expect(plan.trackIDs == ["t1", "t2"])
    #expect(plan.introScript == "Energy's up, Phoenix into Alvvays next, tight snare transition.")
    #expect(!plan.introScript.contains("—"))
    #expect(!plan.introScript.contains("--"))

    let chatReply = "<reasoning>checking queue</reasoning>\nSwapped in 4 fresher tracks — Phoenix stays on deck."
    #expect(DJAgent.deClaudeText(chatReply) == "Swapped in 4 fresher tracks, Phoenix stays on deck.")
}

@Test func queueStateInsertAfterTrackIDPlacesAndMovesWithoutDuplicating() {
    func track(_ id: String) -> Track {
        Track(id: id, title: "Title \(id)", artist: "Artist \(id)", duration: 180)
    }

    var queue = QueueState()
    queue.replaceQueue(
        with: [track("doors"), track("for_you"), track("real_life"), track("how_we_feelin"), track("hood")],
        startingAt: 0
    )

    // Move existing upcoming track "for_you" after "how_we_feelin" without duplication.
    queue.insert([track("for_you")], afterTrackID: "how_we_feelin")
    #expect(queue.items.map(\.track.id) == ["doors", "real_life", "how_we_feelin", "for_you", "hood"])

    // Insert a brand-new track after "real_life".
    queue.insert([track("new_ukg")], afterTrackID: "real_life")
    #expect(queue.items.map(\.track.id) == ["doors", "real_life", "new_ukg", "how_we_feelin", "for_you", "hood"])

    // Unknown or nil afterTrackID falls back to inserting immediately after current track.
    queue.insert([track("fallback1")], afterTrackID: "missing_id")
    #expect(queue.items.map(\.track.id) == ["doors", "fallback1", "real_life", "new_ukg", "how_we_feelin", "for_you", "hood"])

    queue.insert([track("fallback2")], afterTrackID: nil)
    #expect(queue.items.map(\.track.id) == ["doors", "fallback2", "fallback1", "real_life", "new_ukg", "how_we_feelin", "for_you", "hood"])
}

@Test func djSessionFeedbackAndSameAlbumMatchingBehaveCleanly() {
    let empty = DJSessionFeedback()
    #expect(empty.isEmpty)
    #expect(empty.promptSummary() == nil)

    let liked = Track(id: "l1", title: "Doors", artist: "Tennyson", album: "Rot", albumID: "alb-rot")
    let skipped = Track(id: "s1", title: "Loud Drop", artist: "Someone", album: "Singles", albumID: nil)
    let disliked = Track(id: "d1", title: "Harsh Track", artist: "Other", album: "Singles", albumID: nil)

    let feedback = DJSessionFeedback(
        skippedTracks: [skipped],
        likedTracks: [liked],
        dislikedTracks: [disliked]
    )
    let summary = feedback.promptSummary() ?? ""
    #expect(summary.contains("Session likes"))
    #expect(summary.contains("Doors — Tennyson"))
    #expect(summary.contains("Session quick-skips"))
    #expect(summary.contains("Loud Drop — Someone"))
    #expect(summary.contains("Session dislikes"))
    #expect(summary.contains("Harsh Track — Other"))

    let rot2 = Track(id: "l2", title: "Another", artist: "Tennyson", album: "Rot", albumID: "alb-rot")
    let diffArtistSameTitleAlbum1 = Track(id: "x1", title: "T1", artist: "Artist A", album: "Greatest Hits")
    let diffArtistSameTitleAlbum2 = Track(id: "x2", title: "T2", artist: "Artist B", album: "Greatest Hits")
    let sameNameSameArtist2 = Track(id: "x3", title: "T3", artist: "Artist A", album: "Greatest Hits")

    #expect(Track.isSameAlbum(liked, rot2))
    #expect(!Track.isSameAlbum(liked, liked))
    #expect(!Track.isSameAlbum(diffArtistSameTitleAlbum1, diffArtistSameTitleAlbum2))
    #expect(Track.isSameAlbum(diffArtistSameTitleAlbum1, sameNameSameArtist2))
}

@Test func djAgentInterludeParserHonorsMusicSkipAndSanitizesSpeech() {
    #expect(DJAgent.parseInterludeResponse("SKIP") == nil)
    #expect(DJAgent.parseInterludeResponse("  [skip]  ") == nil)
    #expect(DJAgent.parseInterludeResponse("none") == nil)
    #expect(DJAgent.parseInterludeResponse("") == nil)

    let spoken = "  That was Tennyson — sliding straight into some fresh UKG next.\n"
    #expect(
        DJAgent.parseInterludeResponse(spoken)
            == "That was Tennyson, sliding straight into some fresh UKG next."
    )
}

@Test func djAgentFormatsDurationsAndCapsSetPlanAtTwelveTracks() {
    #expect(DJAgent.formatTrackDuration(nil) == nil)
    #expect(DJAgent.formatTrackDuration(0) == nil)
    #expect(DJAgent.formatTrackDuration(222) == "3:42")
    #expect(DJAgent.formatTrackDuration(3310) == "55:10")
    #expect(DJAgent.formatTrackDuration(3665) == "1:01:05")

    let ids = (1...16).map { "t\($0)" }
    let plan = DJSetPlan(theme: "Extended Mix", trackIDs: ids, introScript: "Longer run.")
    let filtered = DJAgent.filterValidSetPlan(plan, validIDs: Set(ids))
    #expect(filtered.trackIDs.count == 12)
    #expect(filtered.trackIDs == Array(ids.prefix(12)))
}

@Test func djVoiceConfigBreakSpeechModesAndLegacyMigrationWork() throws {
    #expect(DJBreakSpeechMode.setIntrosAndInterludes.allowsSetIntros)
    #expect(DJBreakSpeechMode.setIntrosAndInterludes.allowsMidSetInterludes)
    #expect(DJBreakSpeechMode.setIntrosOnly.allowsSetIntros)
    #expect(!DJBreakSpeechMode.setIntrosOnly.allowsMidSetInterludes)
    #expect(!DJBreakSpeechMode.none.allowsSetIntros)
    #expect(!DJBreakSpeechMode.none.allowsMidSetInterludes)

    let legacyOffData = #"{"interludesEnabled":false}"#.data(using: .utf8)!
    let migrated = try JSONDecoder().decode(DJVoiceConfig.self, from: legacyOffData)
    #expect(migrated.breakSpeechMode == .setIntrosOnly)
    #expect(!migrated.interludesEnabled)

    let noneConfig = DJVoiceConfig(breakSpeechMode: DJBreakSpeechMode.none)
    let encoded = try JSONEncoder().encode(noneConfig)
    let roundTripped = try JSONDecoder().decode(DJVoiceConfig.self, from: encoded)
    #expect(roundTripped.breakSpeechMode == .none)
    #expect(!roundTripped.interludesEnabled)
    #expect(!roundTripped.voiceEnabled)
    #expect(roundTripped.takeoverFrequency == .off)
}

@Test func djVoiceConfigV2DefaultsMigrationAndReceiptFilteringWork() throws {
    let defaults = DJVoiceConfig()
    #expect(defaults.takeoverFrequency == .endOfSegment)
    #expect(defaults.voiceEnabled)
    #expect(defaults.autoContinueWhenQueueEnds)

    let muted = DJVoiceConfig(
        provider: .pocketTTS,
        voiceEnabled: false,
        takeoverFrequency: .everyFewTracks,
        autoContinueWhenQueueEnds: false
    )
    let encodedMuted = try JSONEncoder().encode(muted)
    let decodedMuted = try JSONDecoder().decode(DJVoiceConfig.self, from: encodedMuted)
    #expect(!decodedMuted.voiceEnabled)
    #expect(decodedMuted.takeoverFrequency == .everyFewTracks)
    #expect(!decodedMuted.autoContinueWhenQueueEnds)
    #expect(decodedMuted.breakSpeechMode == .setIntrosAndInterludes)

    let t1 = Track(id: "t1", title: "One", artist: "Artist", duration: 180)
    let t2 = Track(id: "t2", title: "Two", artist: "Artist", duration: 200)
    let receipt = DJQueueReceipt(
        summary: "Added 2 tracks in the same vibe",
        tracksAdded: [t1, t2],
        tracksRemoved: [],
        previousUpcoming: [QueueItem(track: t1, isDJOwned: false)],
        isAutomatic: true
    )
    let messages: [DJChatMessage] = [
        DJChatMessage(role: .user, text: "More chill"),
        DJChatMessage(role: .receipt, text: receipt.summary, receipt: receipt),
        DJChatMessage(role: .assistant, text: "Lining up something smoother next.")
    ]

    let payloads = DJAgent.chatHistoryPayloads(from: messages)
    #expect(payloads.count == 2)
    #expect(payloads.map { $0["role"] ?? "" } == ["user", "assistant"])
    #expect(payloads.allSatisfy { $0["content"] != receipt.summary })
}

private struct DeterministicTestRNG: RandomNumberGenerator {
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Test func djCuratorDiversifyCandidatesCapsArtistAndRotatesCooldowns() {
    let brunoTracks = (1...8).map { Track(id: "bm\($0)", title: "BM \($0)", artist: "Bruno Major") }
    let otherTracks = [
        Track(id: "m1", title: "Show Me How", artist: "Men I Trust"),
        Track(id: "m2", title: "Numb", artist: "Men I Trust"),
        Track(id: "c1", title: "Bags", artist: "Clairo"),
        Track(id: "c2", title: "Amoeba", artist: "Clairo"),
        Track(id: "f1", title: "Kingston", artist: "Faye Webster"),
        Track(id: "l1", title: "Yume Utsutsu", artist: "Lamp"),
        Track(id: "la1", title: "Promise", artist: "Laufey")
    ]
    var rng = DeterministicTestRNG()
    let diversified = DJCuratorFilter.diversifyCandidates(
        brunoTracks + otherTracks,
        recentlyServedIDs: ["m1", "bm1"],
        recentlyPlayedIDs: ["bm2"],
        recentArtists: ["Bruno Major"],
        excludingIDs: ["la1"],
        maxPerArtist: 2,
        minimumBeforeOverflow: 4,
        limit: 20,
        using: &rng
    )

    #expect(!diversified.contains { $0.id == "la1" })
    // Fresh non-cooled artists fill the first round before Bruno Major or recently served tracks appear.
    let firstThreeArtists = Set(diversified.prefix(3).map { DJCuratorFilter.normalizedArtistKey($0.artist) })
    #expect(!firstThreeArtists.contains("bruno major"))
    #expect(firstThreeArtists.count == 3)

    let brunoCount = diversified.filter { DJCuratorFilter.normalizedArtistKey($0.artist) == "bruno major" }.count
    #expect(brunoCount <= 2)
    // Recently served m1 / bm1 should stay toward the end after fresh candidates.
    if let m1Index = diversified.firstIndex(where: { $0.id == "m1" }),
       let c1Index = diversified.firstIndex(where: { $0.id == "c1" }) {
        #expect(c1Index < m1Index)
    }
}

@Test func djCuratorDiversifyCandidatesNormalizesFeaturesAndPreventsStarvation() {
    let tracks = [
        Track(id: "b1", title: "One", artist: "Bruno Major"),
        Track(id: "b2", title: "Two", artist: "Bruno Major feat. Guest"),
        Track(id: "b3", title: "Three", artist: "Bruno Major"),
        Track(id: "b4", title: "Four", artist: "Bruno Major")
    ]
    var rng = DeterministicTestRNG()
    let result = DJCuratorFilter.diversifyCandidates(
        tracks,
        maxPerArtist: 2,
        minimumBeforeOverflow: 4,
        limit: 10,
        using: &rng
    )

    #expect(DJCuratorFilter.normalizedArtistKey("Bruno Major feat. Guest") == "bruno major")
    #expect(result.count == 4)
}

@Test func djCuratorFilterExtractsCommuteSupermixesAndTrySomethingNewSeeds() {
    let shelves: [BrowseShelf] = [
        BrowseShelf(
            id: "s_mixes",
            title: "Mixed for your commute",
            items: [
                .playlist(PlaylistSummary(id: "pl_mix1", title: "My Mix 1", author: "YouTube Music")),
                .playlist(PlaylistSummary(id: "pl_super", title: "My Supermix", author: "YouTube Music")),
                .playlist(PlaylistSummary(id: "pl_drive", title: "Morning Indie Drive", author: "YouTube Music")),
                .playlist(PlaylistSummary(id: "pl_remix", title: "Club Remixes", author: "YouTube Music"))
            ]
        ),
        BrowseShelf(
            id: "s_try_new",
            title: "Try something new",
            items: [
                .playlist(PlaylistSummary(id: "pl_fresh", title: "Fresh Finds Indie", author: "YouTube Music")),
                .song(Track(id: "tn1", title: "Fresh Track", artist: "New Artist", duration: 195)),
                .song(Track(id: "tn_cov", title: "Fresh Track (Acoustic Cover)", artist: "Cover Band", duration: 195)),
                .song(Track(id: "tn_avoid", title: "Avoided", artist: "Blocked Artist", duration: 195))
            ]
        ),
        BrowseShelf(
            id: "s_charts",
            title: "Top songs",
            items: [
                .song(Track(id: "chart1", title: "Viral Hit", artist: "Pop Star", duration: 180))
            ]
        ),
        BrowseShelf(
            id: "s_commute_picks",
            title: "Commute picks",
            items: [
                .song(Track(id: "cp1", title: "Highway Song", artist: "Local Band", duration: 210)),
                .album(AlbumSummary(id: "alb1", title: "Blue Rev", artist: "Alvvays"))
            ]
        )
    ]

    let pool = DJCuratorFilter.extractCommuteSeeds(
        from: shelves,
        avoidArtists: ["Blocked Artist"],
        allowCoversAndRemixes: false
    )

    // Supermix leads supermixes ahead of My Mix 1; remixes and charts are filtered out.
    #expect(pool.supermixes.map(\.id) == ["pl_super", "pl_mix1"])
    #expect(pool.commutePlaylists.map(\.id) == ["pl_drive"])
    #expect(pool.trySomethingNewPlaylists.map(\.id) == ["pl_fresh"])
    #expect(pool.trySomethingNewTracks.map(\.track.id) == ["tn1"])
    #expect(pool.looseTracks.map(\.track.id) == ["cp1"])
    #expect(pool.albums.map(\.id) == ["alb1"])
}

@Test func djCuratorDiversifyCandidatesCapsSameAlbumCollabVariants() {
    let albumTracks = [
        Track(id: "a1", title: "Track 1", artist: "Artist A", album: "Shared LP", albumID: "MPREb_shared"),
        Track(id: "a2", title: "Track 2", artist: "Artist A & Guest B", album: "Shared LP", albumID: "MPREb_shared"),
        Track(id: "a3", title: "Track 3", artist: "Guest C", album: "Shared LP", albumID: "MPREb_shared"),
        Track(id: "a4", title: "Track 4", artist: "Artist A", album: "Shared LP", albumID: "MPREb_shared")
    ]
    let mixTracks = (1...8).map { idx in
        Track(
            id: "m\(idx)",
            title: "Mix \(idx)",
            artist: "Mix Artist \(idx)",
            album: "Album \(idx)",
            albumID: "MPREb_mix_\(idx)"
        )
    }

    var rng = DeterministicTestRNG()
    let diversified = DJCuratorFilter.diversifyCandidates(
        albumTracks + mixTracks,
        maxPerArtist: 2,
        maxPerAlbum: 1,
        minimumBeforeOverflow: 8,
        limit: 20,
        using: &rng
    )

    let sharedAlbumCount = diversified.filter { $0.albumID == "MPREb_shared" }.count
    #expect(sharedAlbumCount == 1)
    #expect(diversified.count == 9)
}

@Test func djCuratorSelectRadioSeedsPrioritizesFreshDistinctArtists() {
    let candidates = [
        Track(id: "s1", title: "Overplayed Song", artist: "Bruno Major"),
        Track(id: "s2", title: "Fresh 1A", artist: "Lamp"),
        Track(id: "s3", title: "Fresh 1B", artist: "Lamp"),
        Track(id: "s4", title: "Excluded Seed", artist: "Alvvays"),
        Track(id: "s5", title: "Fresh 2", artist: "Men I Trust"),
        Track(id: "s6", title: "Avoided Song", artist: "Blocked Band")
    ]

    let seeds = DJCuratorFilter.selectRadioSeeds(
        from: candidates,
        excludingIDs: ["s4"],
        recentArtists: ["Bruno Major"],
        avoidArtists: ["Blocked Band"],
        allowCoversAndRemixes: false,
        limit: 2
    )

    #expect(seeds.map(\.id) == ["s2", "s5"])
}

@Test func djTasteProfileFormatsRealListeningHistoryCleanly() {
    let empty = DJTasteProfile()
    #expect(empty.isEmpty)
    #expect(empty.promptSummary() == nil)

    let profile = DJTasteProfile(
        topPlayedArtists: ["Lamp", "Ichiko Aoba"],
        savedArtists: ["Mid-Air Thief"],
        likedTracks: [Track(id: "l1", title: "Hatachi no Koi", artist: "Lamp")],
        topPlayedTracks: [Track(id: "p1", title: "These Chains", artist: "Mid-Air Thief")]
    )
    #expect(!profile.isEmpty)
    let summary = profile.promptSummary() ?? ""
    #expect(summary.contains("Most-played artists"))
    #expect(summary.contains("Lamp, Ichiko Aoba"))
    #expect(summary.contains("Saved library artists: Mid-Air Thief"))
    #expect(summary.contains("Hatachi no Koi — Lamp"))
    #expect(summary.contains("These Chains — Mid-Air Thief"))
}

@Test func djCurationConfigDefaultsAndDecodesPartialJSON() throws {
    let defaults = DJCurationConfig()
    #expect(defaults.feedSourceMode == .auto)
    #expect(defaults.personalizedTracksTarget == 18)
    #expect(defaults.tryNewMaxTracks == 4)
    #expect(defaults.radioSeedCount == 1)
    #expect(defaults.radioTracksPerSeed == 14)
    #expect(defaults.maxPerArtist == 2)
    #expect(defaults.maxPerAlbum == 1)
    #expect(defaults.candidateLimit == 60)
    #expect(defaults.includeLooseCommuteTracks == true)

    let partial = #"{"feedSourceMode":"homeOnly","tryNewMaxTracks":0}"#
    let decoded = try JSONDecoder().decode(DJCurationConfig.self, from: Data(partial.utf8))
    #expect(decoded.feedSourceMode == .homeOnly)
    #expect(decoded.tryNewMaxTracks == 0)
    #expect(decoded.personalizedTracksTarget == 18)
    #expect(decoded.candidateLimit == 60)
}

@Test func djLLMConfigCustomDirectionsDefaultsAndFormatsHostPrompt() throws {
    let legacy = #"{"useTranslationCredentials":true,"apiEndpoint":"https://example.com","model":"m"}"#
    let decoded = try JSONDecoder().decode(DJLLMConfig.self, from: Data(legacy.utf8))
    #expect(decoded.customDirections.isEmpty)

    #expect(DJAgent.formatHostDirections("") == nil)
    #expect(DJAgent.formatHostDirections("   \n\t  ") == nil)

    let formatted = DJAgent.formatHostDirections("  Keep it dry and brief.  ")
    #expect(formatted?.contains("Keep it dry and brief.") == true)
    #expect(formatted?.contains("Listener directions") == true)
}




