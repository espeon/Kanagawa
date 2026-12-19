import Foundation
@preconcurrency import SwiftyTube

public struct DJLLMConfig: Codable, Equatable, Hashable, Sendable {
    public var useTranslationCredentials: Bool
    public var apiEndpoint: String
    public var model: String
    public var customDirections: String

    public init(
        useTranslationCredentials: Bool = true,
        apiEndpoint: String = OpenAICompatibleLyricsTranslator.openRouterEndpoint,
        model: String = "google/gemini-2.5-flash",
        customDirections: String = ""
    ) {
        self.useTranslationCredentials = useTranslationCredentials
        self.apiEndpoint = apiEndpoint
        self.model = model
        self.customDirections = customDirections
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.useTranslationCredentials = try container.decodeIfPresent(Bool.self, forKey: .useTranslationCredentials) ?? true
        self.apiEndpoint = try container.decodeIfPresent(String.self, forKey: .apiEndpoint)
            ?? OpenAICompatibleLyricsTranslator.openRouterEndpoint
        self.model = try container.decodeIfPresent(String.self, forKey: .model)
            ?? "google/gemini-2.5-flash"
        self.customDirections = try container.decodeIfPresent(String.self, forKey: .customDirections) ?? ""
    }
}

public enum DJFeedSourceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case homeOnly
    case commuteOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto:
            "Auto (Commute + Home)"
        case .homeOnly:
            "Home (.personalized) Only"
        case .commuteOnly:
            "Commute Only"
        }
    }
}

public struct DJCurationConfig: Codable, Equatable, Hashable, Sendable {
    public var feedSourceMode: DJFeedSourceMode
    public var personalizedTracksTarget: Int
    public var tryNewMaxTracks: Int
    public var radioSeedCount: Int
    public var radioTracksPerSeed: Int
    public var maxPerArtist: Int
    public var maxPerAlbum: Int
    public var candidateLimit: Int
    public var includeLooseCommuteTracks: Bool

    public init(
        feedSourceMode: DJFeedSourceMode = .auto,
        personalizedTracksTarget: Int = 18,
        tryNewMaxTracks: Int = 4,
        radioSeedCount: Int = 1,
        radioTracksPerSeed: Int = 14,
        maxPerArtist: Int = 2,
        maxPerAlbum: Int = 1,
        candidateLimit: Int = 60,
        includeLooseCommuteTracks: Bool = true
    ) {
        self.feedSourceMode = feedSourceMode
        self.personalizedTracksTarget = personalizedTracksTarget
        self.tryNewMaxTracks = tryNewMaxTracks
        self.radioSeedCount = radioSeedCount
        self.radioTracksPerSeed = radioTracksPerSeed
        self.maxPerArtist = maxPerArtist
        self.maxPerAlbum = maxPerAlbum
        self.candidateLimit = candidateLimit
        self.includeLooseCommuteTracks = includeLooseCommuteTracks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.feedSourceMode = try container.decodeIfPresent(DJFeedSourceMode.self, forKey: .feedSourceMode) ?? .auto
        self.personalizedTracksTarget = try container.decodeIfPresent(Int.self, forKey: .personalizedTracksTarget) ?? 18
        self.tryNewMaxTracks = try container.decodeIfPresent(Int.self, forKey: .tryNewMaxTracks) ?? 4
        self.radioSeedCount = try container.decodeIfPresent(Int.self, forKey: .radioSeedCount) ?? 1
        self.radioTracksPerSeed = try container.decodeIfPresent(Int.self, forKey: .radioTracksPerSeed) ?? 14
        self.maxPerArtist = try container.decodeIfPresent(Int.self, forKey: .maxPerArtist) ?? 2
        self.maxPerAlbum = try container.decodeIfPresent(Int.self, forKey: .maxPerAlbum) ?? 1
        self.candidateLimit = try container.decodeIfPresent(Int.self, forKey: .candidateLimit) ?? 60
        self.includeLooseCommuteTracks = try container.decodeIfPresent(Bool.self, forKey: .includeLooseCommuteTracks) ?? true
    }
}

public enum DJVoiceProviderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case openRouter
    case fishAudioNative
    case gradium
    case inworld
    case pocketTTS
    case reverbTTS

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none:
            "Off (Text Only)"
        case .openRouter:
            "OpenRouter (Fish Audio S3 Pro)"
        case .fishAudioNative:
            "Fish Audio (Native + Reference Audio)"
        case .gradium:
            "Gradium"
        case .inworld:
            "Inworld AI (TTS + Voice Cloning)"
        case .pocketTTS:
            "Pocket TTS (On-Device)"
        case .reverbTTS:
            "Reverb-TTS (On-Device MLX)"
        }
    }
}

public enum PocketTTSModelVariant: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case voiceCloning

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard:
            "Standard (8 Built-in Voices)"
        case .voiceCloning:
            "Voice Cloning (Requires HF Token)"
        }
    }
}

public struct InworldVoice: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String?

    public init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }
}

public struct GradiumVoice: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let language: String?
    public let description: String?

    public init(
        id: String,
        name: String,
        language: String? = nil,
        description: String? = nil
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.description = description
    }
}

public enum DJBreakSpeechMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case setIntrosAndInterludes
    case setIntrosOnly
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .setIntrosAndInterludes:
            "Set Intros + Occasional Breaks"
        case .setIntrosOnly:
            "Set Intros Only"
        case .none:
            "No Break Speeches"
        }
    }

    public var allowsSetIntros: Bool {
        self != .none
    }

    public var allowsMidSetInterludes: Bool {
        self == .setIntrosAndInterludes
    }
}

public enum DJTakeoverFrequency: String, CaseIterable, Codable, Identifiable, Sendable {
    case endOfSegment
    case everyFewTracks
    case off

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .endOfSegment:
            "End of Segment"
        case .everyFewTracks:
            "Every Few Tracks"
        case .off:
            "Off"
        }
    }
}

public struct DJVoiceConfig: Codable, Equatable, Hashable, Sendable {
    public var provider: DJVoiceProviderKind
    public var openRouterModel: String
    public var useLLMKeyForOpenRouterVoice: Bool
    public var fishReferenceID: String
    public var referenceAudioPath: String?
    public var referenceTranscript: String
    public var gradiumEndpoint: String
    public var gradiumVoiceID: String
    public var inworldModelID: String
    public var inworldVoiceID: String
    public var inworldCloneName: String
    public var inworldCloneLangCode: String
    public var pocketTTSVoiceIndex: Int
    public var pocketTTSSpeed: Double
    public var pocketTTSModelVariant: PocketTTSModelVariant
    public var pocketTTSUseReferenceAudio: Bool
    public var pocketTTSReferenceAudioPath: String?
    public var reverbTTSModelVariant: ReverbModelVariant
    public var reverbTTSEncoderVariant: ReverbEncoderVariant
    public var reverbTTSVoiceID: String
    public var reverbTTSSpeed: Double
    public var reverbTTSUseCustomVoice: Bool
    public var reverbTTSCustomTranscript: String
    public var reverbTTSCustomLanguage: String
    public var voiceEnabled: Bool
    public var takeoverFrequency: DJTakeoverFrequency
    public var autoContinueWhenQueueEnds: Bool
    public var breakSpeechMode: DJBreakSpeechMode
    public var speakChatReplies: Bool
    public var duckMusic: Bool

    public var interludesEnabled: Bool {
        get { breakSpeechMode.allowsMidSetInterludes }
        set {
            breakSpeechMode = newValue ? .setIntrosAndInterludes : .setIntrosOnly
            takeoverFrequency = newValue ? .everyFewTracks : .endOfSegment
        }
    }

    private enum CodingKeys: String, CodingKey {
        case provider
        case openRouterModel
        case useLLMKeyForOpenRouterVoice
        case fishReferenceID
        case referenceAudioPath
        case referenceTranscript
        case gradiumEndpoint
        case gradiumVoiceID
        case inworldModelID
        case inworldVoiceID
        case inworldCloneName
        case inworldCloneLangCode
        case pocketTTSVoiceIndex
        case pocketTTSSpeed
        case pocketTTSModelVariant
        case pocketTTSUseReferenceAudio
        case pocketTTSReferenceAudioPath
        case reverbTTSModelVariant
        case reverbTTSEncoderVariant
        case reverbTTSVoiceID
        case reverbTTSSpeed
        case reverbTTSUseCustomVoice
        case reverbTTSCustomTranscript
        case reverbTTSCustomLanguage
        case voiceEnabled
        case takeoverFrequency
        case autoContinueWhenQueueEnds
        case breakSpeechMode
        case interludesEnabled
        case speakChatReplies
        case duckMusic
    }

    public init(
        provider: DJVoiceProviderKind = .openRouter,
        openRouterModel: String = "fish-audio/s3-pro:free",
        useLLMKeyForOpenRouterVoice: Bool = true,
        fishReferenceID: String = "",
        referenceAudioPath: String? = nil,
        referenceTranscript: String = "",
        gradiumEndpoint: String = GradiumVoiceProvider.defaultBaseURL,
        gradiumVoiceID: String = "YTpq7expH9539ERJ",
        inworldModelID: String = "inworld-tts-2",
        inworldVoiceID: String = "Ashley",
        inworldCloneName: String = "Kanagawa DJ",
        inworldCloneLangCode: String = "EN_US",
        pocketTTSVoiceIndex: Int = 0,
        pocketTTSSpeed: Double = 1.0,
        pocketTTSModelVariant: PocketTTSModelVariant = .standard,
        pocketTTSUseReferenceAudio: Bool = false,
        pocketTTSReferenceAudioPath: String? = nil,
        reverbTTSModelVariant: ReverbModelVariant = .int4,
        reverbTTSEncoderVariant: ReverbEncoderVariant = .int8,
        reverbTTSVoiceID: String = ReverbTTSVoiceOption.allVoices[0].id,
        reverbTTSSpeed: Double = 1.0,
        reverbTTSUseCustomVoice: Bool = false,
        reverbTTSCustomTranscript: String = "",
        reverbTTSCustomLanguage: String = "en",
        voiceEnabled: Bool = true,
        takeoverFrequency: DJTakeoverFrequency = .endOfSegment,
        autoContinueWhenQueueEnds: Bool = true,
        breakSpeechMode: DJBreakSpeechMode? = nil,
        speakChatReplies: Bool = true,
        duckMusic: Bool = true
    ) {
        self.provider = provider
        self.openRouterModel = openRouterModel
        self.useLLMKeyForOpenRouterVoice = useLLMKeyForOpenRouterVoice
        self.fishReferenceID = fishReferenceID
        self.referenceAudioPath = referenceAudioPath
        self.referenceTranscript = referenceTranscript
        self.gradiumEndpoint = gradiumEndpoint
        self.gradiumVoiceID = gradiumVoiceID
        self.inworldModelID = inworldModelID
        self.inworldVoiceID = inworldVoiceID
        self.inworldCloneName = inworldCloneName
        self.inworldCloneLangCode = inworldCloneLangCode
        self.pocketTTSVoiceIndex = pocketTTSVoiceIndex
        self.pocketTTSSpeed = pocketTTSSpeed
        self.pocketTTSModelVariant = pocketTTSModelVariant
        self.pocketTTSUseReferenceAudio = pocketTTSUseReferenceAudio
        self.pocketTTSReferenceAudioPath = pocketTTSReferenceAudioPath
        self.reverbTTSModelVariant = reverbTTSModelVariant
        self.reverbTTSEncoderVariant = reverbTTSEncoderVariant
        self.reverbTTSVoiceID = reverbTTSVoiceID
        self.reverbTTSSpeed = reverbTTSSpeed
        self.reverbTTSUseCustomVoice = reverbTTSUseCustomVoice
        self.reverbTTSCustomTranscript = reverbTTSCustomTranscript
        self.reverbTTSCustomLanguage = reverbTTSCustomLanguage
        if let breakSpeechMode {
            self.breakSpeechMode = breakSpeechMode
            self.takeoverFrequency = switch breakSpeechMode {
            case .setIntrosAndInterludes: .everyFewTracks
            case .setIntrosOnly: .endOfSegment
            case .none: .off
            }
            self.voiceEnabled = voiceEnabled && provider != .none && breakSpeechMode != .none
        } else {
            self.takeoverFrequency = takeoverFrequency
            self.breakSpeechMode = switch takeoverFrequency {
            case .endOfSegment: .setIntrosOnly
            case .everyFewTracks: .setIntrosAndInterludes
            case .off: .none
            }
            self.voiceEnabled = voiceEnabled && provider != .none
        }
        self.autoContinueWhenQueueEnds = autoContinueWhenQueueEnds
        self.speakChatReplies = speakChatReplies
        self.duckMusic = duckMusic
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProvider = try container.decodeIfPresent(DJVoiceProviderKind.self, forKey: .provider) ?? .openRouter
        self.provider = decodedProvider
        self.openRouterModel = try container.decodeIfPresent(String.self, forKey: .openRouterModel)
            ?? "fish-audio/s3-pro:free"
        self.useLLMKeyForOpenRouterVoice = try container.decodeIfPresent(Bool.self, forKey: .useLLMKeyForOpenRouterVoice) ?? true
        self.fishReferenceID = try container.decodeIfPresent(String.self, forKey: .fishReferenceID) ?? ""
        self.referenceAudioPath = try container.decodeIfPresent(String.self, forKey: .referenceAudioPath)
        self.referenceTranscript = try container.decodeIfPresent(String.self, forKey: .referenceTranscript) ?? ""
        self.gradiumEndpoint = try container.decodeIfPresent(String.self, forKey: .gradiumEndpoint)
            ?? GradiumVoiceProvider.defaultBaseURL
        self.gradiumVoiceID = try container.decodeIfPresent(String.self, forKey: .gradiumVoiceID)
            ?? "YTpq7expH9539ERJ"
        self.inworldModelID = try container.decodeIfPresent(String.self, forKey: .inworldModelID)
            ?? "inworld-tts-2"
        self.inworldVoiceID = try container.decodeIfPresent(String.self, forKey: .inworldVoiceID)
            ?? "Ashley"
        self.inworldCloneName = try container.decodeIfPresent(String.self, forKey: .inworldCloneName)
            ?? "Kanagawa DJ"
        self.inworldCloneLangCode = try container.decodeIfPresent(String.self, forKey: .inworldCloneLangCode)
            ?? "EN_US"
        self.pocketTTSVoiceIndex = try container.decodeIfPresent(Int.self, forKey: .pocketTTSVoiceIndex) ?? 0
        self.pocketTTSSpeed = try container.decodeIfPresent(Double.self, forKey: .pocketTTSSpeed) ?? 1.0
        self.pocketTTSModelVariant = try container.decodeIfPresent(PocketTTSModelVariant.self, forKey: .pocketTTSModelVariant)
            ?? .standard
        self.pocketTTSUseReferenceAudio = try container.decodeIfPresent(Bool.self, forKey: .pocketTTSUseReferenceAudio)
            ?? false
        self.pocketTTSReferenceAudioPath = try container.decodeIfPresent(String.self, forKey: .pocketTTSReferenceAudioPath)
        self.reverbTTSModelVariant = try container.decodeIfPresent(ReverbModelVariant.self, forKey: .reverbTTSModelVariant)
            ?? .int4
        self.reverbTTSEncoderVariant = try container.decodeIfPresent(ReverbEncoderVariant.self, forKey: .reverbTTSEncoderVariant)
            ?? .int8
        self.reverbTTSVoiceID = try container.decodeIfPresent(String.self, forKey: .reverbTTSVoiceID)
            ?? ReverbTTSVoiceOption.allVoices[0].id
        self.reverbTTSSpeed = try container.decodeIfPresent(Double.self, forKey: .reverbTTSSpeed) ?? 1.0
        self.reverbTTSUseCustomVoice = try container.decodeIfPresent(Bool.self, forKey: .reverbTTSUseCustomVoice) ?? false
        self.reverbTTSCustomTranscript = try container.decodeIfPresent(String.self, forKey: .reverbTTSCustomTranscript) ?? ""
        self.reverbTTSCustomLanguage = try container.decodeIfPresent(String.self, forKey: .reverbTTSCustomLanguage) ?? "en"
        if let explicitMode = try container.decodeIfPresent(DJBreakSpeechMode.self, forKey: .breakSpeechMode) {
            self.breakSpeechMode = explicitMode
        } else if let legacyInterludes = try container.decodeIfPresent(Bool.self, forKey: .interludesEnabled) {
            self.breakSpeechMode = legacyInterludes ? .setIntrosAndInterludes : .setIntrosOnly
        } else {
            self.breakSpeechMode = .setIntrosOnly
        }
        if let explicitTakeover = try container.decodeIfPresent(DJTakeoverFrequency.self, forKey: .takeoverFrequency) {
            self.takeoverFrequency = explicitTakeover
        } else {
            self.takeoverFrequency = switch self.breakSpeechMode {
            case .setIntrosAndInterludes: .everyFewTracks
            case .setIntrosOnly: .endOfSegment
            case .none: .off
            }
        }
        self.voiceEnabled = try container.decodeIfPresent(Bool.self, forKey: .voiceEnabled)
            ?? (decodedProvider != .none && self.breakSpeechMode != .none)
        self.autoContinueWhenQueueEnds = try container.decodeIfPresent(Bool.self, forKey: .autoContinueWhenQueueEnds) ?? true
        self.speakChatReplies = try container.decodeIfPresent(Bool.self, forKey: .speakChatReplies) ?? true
        self.duckMusic = try container.decodeIfPresent(Bool.self, forKey: .duckMusic) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(openRouterModel, forKey: .openRouterModel)
        try container.encode(useLLMKeyForOpenRouterVoice, forKey: .useLLMKeyForOpenRouterVoice)
        try container.encode(fishReferenceID, forKey: .fishReferenceID)
        try container.encodeIfPresent(referenceAudioPath, forKey: .referenceAudioPath)
        try container.encode(referenceTranscript, forKey: .referenceTranscript)
        try container.encode(gradiumEndpoint, forKey: .gradiumEndpoint)
        try container.encode(gradiumVoiceID, forKey: .gradiumVoiceID)
        try container.encode(inworldModelID, forKey: .inworldModelID)
        try container.encode(inworldVoiceID, forKey: .inworldVoiceID)
        try container.encode(inworldCloneName, forKey: .inworldCloneName)
        try container.encode(inworldCloneLangCode, forKey: .inworldCloneLangCode)
        try container.encode(pocketTTSVoiceIndex, forKey: .pocketTTSVoiceIndex)
        try container.encode(pocketTTSSpeed, forKey: .pocketTTSSpeed)
        try container.encode(pocketTTSModelVariant, forKey: .pocketTTSModelVariant)
        try container.encode(pocketTTSUseReferenceAudio, forKey: .pocketTTSUseReferenceAudio)
        try container.encodeIfPresent(pocketTTSReferenceAudioPath, forKey: .pocketTTSReferenceAudioPath)
        try container.encode(reverbTTSModelVariant, forKey: .reverbTTSModelVariant)
        try container.encode(reverbTTSEncoderVariant, forKey: .reverbTTSEncoderVariant)
        try container.encode(reverbTTSVoiceID, forKey: .reverbTTSVoiceID)
        try container.encode(reverbTTSSpeed, forKey: .reverbTTSSpeed)
        try container.encode(reverbTTSUseCustomVoice, forKey: .reverbTTSUseCustomVoice)
        try container.encode(reverbTTSCustomTranscript, forKey: .reverbTTSCustomTranscript)
        try container.encode(reverbTTSCustomLanguage, forKey: .reverbTTSCustomLanguage)
        try container.encode(voiceEnabled, forKey: .voiceEnabled)
        try container.encode(takeoverFrequency, forKey: .takeoverFrequency)
        try container.encode(autoContinueWhenQueueEnds, forKey: .autoContinueWhenQueueEnds)
        try container.encode(breakSpeechMode, forKey: .breakSpeechMode)
        try container.encode(speakChatReplies, forKey: .speakChatReplies)
        try container.encode(duckMusic, forKey: .duckMusic)
    }
}

public struct DJDirection: Codable, Equatable, Sendable {
    public var vibe: String
    public var energy: String
    public var avoidArtists: [String]
    public var notes: String

    public init(
        vibe: String = "",
        energy: String = "",
        avoidArtists: [String] = [],
        notes: String = ""
    ) {
        self.vibe = vibe
        self.energy = energy
        self.avoidArtists = avoidArtists
        self.notes = notes
    }

    public var isEmpty: Bool {
        vibe.isEmpty && energy.isEmpty && avoidArtists.isEmpty && notes.isEmpty
    }
}

public enum DJSeedStrategy: Equatable, Sendable {
    case homePlaylist(browseID: String, label: String)
    case homeAlbum(browseID: String, label: String)
    case personalizedHome(label: String)
    case moodChip(params: String, label: String)
    case trackRadio(trackID: String, label: String)
    case search(query: String, label: String)
    case likedRediscovery(label: String)
    case recentMix(label: String)

    public var label: String {
        switch self {
        case let .homePlaylist(_, label),
             let .homeAlbum(_, label),
             let .personalizedHome(label),
             let .moodChip(_, label),
             let .trackRadio(_, label),
             let .search(_, label),
             let .likedRediscovery(label),
             let .recentMix(label):
            label
        }
    }
}

public struct DJHomePlaylistSeed: Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let author: String?
    public let shelfTitle: String

    public init(id: String, title: String, author: String? = nil, shelfTitle: String) {
        self.id = id
        self.title = title
        self.author = author
        self.shelfTitle = shelfTitle
    }
}

public struct DJHomeAlbumSeed: Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let shelfTitle: String

    public init(id: String, title: String, artist: String, shelfTitle: String) {
        self.id = id
        self.title = title
        self.artist = artist
        self.shelfTitle = shelfTitle
    }
}

public struct DJShelfTrack: Equatable, Hashable, Sendable {
    public let track: Track
    public let shelfTitle: String

    public init(track: Track, shelfTitle: String) {
        self.track = track
        self.shelfTitle = shelfTitle
    }
}

public struct DJHomeSeedPool: Equatable, Sendable {
    public let playlists: [DJHomePlaylistSeed]
    public let albums: [DJHomeAlbumSeed]
    public let tracks: [DJShelfTrack]

    public init(
        playlists: [DJHomePlaylistSeed] = [],
        albums: [DJHomeAlbumSeed] = [],
        tracks: [DJShelfTrack] = []
    ) {
        self.playlists = playlists
        self.albums = albums
        self.tracks = tracks
    }
}

public struct DJCommuteSeedPool: Equatable, Sendable {
    public let supermixes: [DJHomePlaylistSeed]
    public let trySomethingNewPlaylists: [DJHomePlaylistSeed]
    public let trySomethingNewTracks: [DJShelfTrack]
    public let commutePlaylists: [DJHomePlaylistSeed]
    public let albums: [DJHomeAlbumSeed]
    public let looseTracks: [DJShelfTrack]

    public var isEmpty: Bool {
        supermixes.isEmpty
            && trySomethingNewPlaylists.isEmpty
            && trySomethingNewTracks.isEmpty
            && commutePlaylists.isEmpty
            && albums.isEmpty
            && looseTracks.isEmpty
    }

    public init(
        supermixes: [DJHomePlaylistSeed] = [],
        trySomethingNewPlaylists: [DJHomePlaylistSeed] = [],
        trySomethingNewTracks: [DJShelfTrack] = [],
        commutePlaylists: [DJHomePlaylistSeed] = [],
        albums: [DJHomeAlbumSeed] = [],
        looseTracks: [DJShelfTrack] = []
    ) {
        self.supermixes = supermixes
        self.trySomethingNewPlaylists = trySomethingNewPlaylists
        self.trySomethingNewTracks = trySomethingNewTracks
        self.commutePlaylists = commutePlaylists
        self.albums = albums
        self.looseTracks = looseTracks
    }
}

public enum DJShelfRelevance: Equatable, Sendable {
    case personalized
    case neutral
    case excluded
}

public enum DJCuratorFilter {
    private static let excludedShelfRegex = try! NSRegularExpression(
        pattern: #"\b(cover|covers|remix|remixes|remixed|mashup|mashups|karaoke|tribute|tributes|live\s+performance|live\s+performances|top\s+songs?|top\s+music|top\s+videos?|top\s+100|chart|charts|trending|viral|global|biggest\s+hits?|popular|today'?s\s+hits?|hit\s+list|hotlist|music\s+videos?|podcast|podcasts|episode|episodes|audiobook|audiobooks|community\s+playlists?|moods\s+(and|&)\s+genres?|holiday|holidays|christmas|seasonal)\b"#,
        options: [.caseInsensitive]
    )

    private static let personalizedShelfTerms = [
        "for you", "daily discover", "discover mix", "your discover",
        "supermix", "your mix", "my mix", "replay mix", "archive mix",
        "new release mix", "mixes", "quick pick", "listen again",
        "keep listening", "jump back in", "forgotten favorite",
        "your favorite", "favorites", "from your library", "in your library",
        "similar to", "because you listened", "more from",
        "artists you listen", "recommended album", "recommended playlist",
        "recommended radio"
    ]

    private static let personalizedMixTitleTerms = [
        "supermix", "discover mix", "daily discover", "my mix",
        "replay mix", "archive mix", "new release mix", "for you"
    ]

    private static let excludedPhraseSubstrings = [
        "in the style of", "originally performed by", "made famous by"
    ]

    private static let excludedTitleRegex = try! NSRegularExpression(
        pattern: #"\b(cover|covers|remix|remixes|remixed|mashup|karaoke|tribute|nightcore|bootleg|slowed|sped\s+up|speed\s+up|8d\s+audio|type\s+beat|1\s*hour|10\s*hours)\b"#,
        options: [.caseInsensitive]
    )

    private static let excludedArtistRegex = try! NSRegularExpression(
        pattern: #"\b(karaoke|tribute|ringtone|sound-alike|backing\s+track|cover\s+band)\b"#,
        options: [.caseInsensitive]
    )

    private static let allowCoversRegex = try! NSRegularExpression(
        pattern: #"\b(cover|covers|remix|remixes|mashup|bootleg)\b"#,
        options: [.caseInsensitive]
    )

    private static func matchesExcludedShelfTerm(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return excludedShelfRegex.firstMatch(in: text, range: range) != nil
    }

    /// Classifies a YouTube Music browse shelf as personalized, neutral, or excluded.
    public static func classifyShelf(title: String) -> DJShelfRelevance {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if matchesExcludedShelfTerm(trimmed) {
            return .excluded
        }
        let lower = trimmed.lowercased()
        if personalizedShelfTerms.contains(where: { lower.contains($0) }) {
            return .personalized
        }
        return .neutral
    }

    /// Returns true when a playlist title looks like a personalized mix and is not excluded.
    public static func isPersonalizedMixTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matchesExcludedShelfTerm(trimmed) else {
            return false
        }
        let lower = trimmed.lowercased()
        return personalizedMixTitleTerms.contains(where: { lower.contains($0) })
    }

    public static func isExcludedCollectionTitle(_ title: String) -> Bool {
        classifyShelf(title: title) == .excluded
    }

    public static func isSupermixTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matchesExcludedShelfTerm(trimmed) else {
            return false
        }
        return trimmed.localizedCaseInsensitiveContains("supermix")
    }

    public static func isTrySomethingNewShelf(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveContains("try something new")
    }

    public static func directionAllowsCoversOrRemixes(_ direction: DJDirection) -> Bool {
        let combined = "\(direction.vibe) \(direction.notes)".lowercased()
        let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
        return allowCoversRegex.firstMatch(in: combined, range: range) != nil
    }

    public static func isCoverOrRemixOrEdit(title: String, artist: String) -> Bool {
        let lowerTitle = title.lowercased()
        if excludedPhraseSubstrings.contains(where: { lowerTitle.contains($0) }) {
            return true
        }
        let titleRange = NSRange(title.startIndex..<title.endIndex, in: title)
        if excludedTitleRegex.firstMatch(in: title, range: titleRange) != nil {
            return true
        }
        let lowerArtist = artist.lowercased()
        let artistRange = NSRange(lowerArtist.startIndex..<lowerArtist.endIndex, in: lowerArtist)
        return excludedArtistRegex.firstMatch(in: lowerArtist, range: artistRange) != nil
    }

    public static func isAllowedTrack(
        _ track: Track,
        avoidArtists: [String] = [],
        allowCoversAndRemixes: Bool = false
    ) -> Bool {
        guard !track.isVideoOrUGC else { return false }
        let cleanTitle = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty,
              !cleanArtist.isEmpty,
              cleanArtist.caseInsensitiveCompare("Unknown Artist") != .orderedSame else {
            return false
        }
        if avoidArtists.contains(where: { cleanArtist.localizedCaseInsensitiveContains($0) }) {
            return false
        }
        if !allowCoversAndRemixes && isCoverOrRemixOrEdit(title: cleanTitle, artist: cleanArtist) {
            return false
        }
        return true
    }

    /// Extracts personalized playlists, albums, and tracks from Home shelves, skipping generic and cover/remix shelves.
    public static func extractPersonalizedSeeds(
        from shelves: [BrowseShelf],
        avoidArtists: [String] = [],
        allowCoversAndRemixes: Bool = false
    ) -> DJHomeSeedPool {
        var playlists: [DJHomePlaylistSeed] = []
        var albums: [DJHomeAlbumSeed] = []
        var tracks: [DJShelfTrack] = []

        var seenPlaylists = Set<String>()
        var seenAlbums = Set<String>()
        var seenTracks = Set<String>()

        for shelf in shelves {
            let relevance = classifyShelf(title: shelf.title)
            guard relevance != .excluded else { continue }

            for item in shelf.items {
                switch item {
                case let .playlist(playlist):
                    let allowed = relevance == .personalized
                        ? !isExcludedCollectionTitle(playlist.title)
                        : isPersonalizedMixTitle(playlist.title)
                    guard allowed, !seenPlaylists.contains(playlist.id) else { continue }
                    seenPlaylists.insert(playlist.id)
                    playlists.append(
                        DJHomePlaylistSeed(
                            id: playlist.id,
                            title: playlist.title,
                            author: playlist.author,
                            shelfTitle: shelf.title
                        )
                    )
                case let .album(album):
                    guard relevance == .personalized,
                          !isExcludedCollectionTitle(album.title),
                          !seenAlbums.contains(album.id) else {
                        continue
                    }
                    seenAlbums.insert(album.id)
                    albums.append(
                        DJHomeAlbumSeed(
                            id: album.id,
                            title: album.title,
                            artist: album.artist,
                            shelfTitle: shelf.title
                        )
                    )
                case let .song(track):
                    guard relevance == .personalized,
                          !seenTracks.contains(track.id),
                          isAllowedTrack(
                              track,
                              avoidArtists: avoidArtists,
                              allowCoversAndRemixes: allowCoversAndRemixes
                          ) else {
                        continue
                    }
                    seenTracks.insert(track.id)
                    tracks.append(DJShelfTrack(track: track, shelfTitle: shelf.title))
                case .artist:
                    break
                }
            }
        }

        return DJHomeSeedPool(playlists: playlists, albums: albums, tracks: tracks)
    }

    /// Extracts tracks from non-excluded shelves (used when browsing an explicitly requested mood chip).
    public static func extractNonExcludedTracks(
        from shelves: [BrowseShelf],
        avoidArtists: [String] = [],
        allowCoversAndRemixes: Bool = false
    ) -> [Track] {
        var tracks: [Track] = []
        var seen = Set<String>()
        for shelf in shelves {
            guard classifyShelf(title: shelf.title) != .excluded else { continue }
            for item in shelf.items {
                guard case let .song(track) = item,
                      !seen.contains(track.id),
                      isAllowedTrack(
                          track,
                          avoidArtists: avoidArtists,
                          allowCoversAndRemixes: allowCoversAndRemixes
                      ) else {
                    continue
                }
                seen.insert(track.id)
                tracks.append(track)
            }
        }
        return tracks
    }

    /// Extracts Commute mood page seeds split into supermixes/personalized mixes, "Try something new" items,
    /// and general non-excluded Commute playlists/albums/tracks.
    public static func extractCommuteSeeds(
        from shelves: [BrowseShelf],
        avoidArtists: [String] = [],
        allowCoversAndRemixes: Bool = false
    ) -> DJCommuteSeedPool {
        var explicitSupermixes: [DJHomePlaylistSeed] = []
        var personalizedMixes: [DJHomePlaylistSeed] = []
        var tryNewPlaylists: [DJHomePlaylistSeed] = []
        var tryNewTracks: [DJShelfTrack] = []
        var otherPlaylists: [DJHomePlaylistSeed] = []
        var albums: [DJHomeAlbumSeed] = []
        var looseTracks: [DJShelfTrack] = []

        var seenPlaylists = Set<String>()
        var seenAlbums = Set<String>()
        var seenTracks = Set<String>()

        for shelf in shelves {
            guard classifyShelf(title: shelf.title) != .excluded else { continue }
            let isTryNewShelf = isTrySomethingNewShelf(shelf.title)

            for item in shelf.items {
                switch item {
                case let .playlist(playlist):
                    guard !isExcludedCollectionTitle(playlist.title),
                          seenPlaylists.insert(playlist.id).inserted else {
                        continue
                    }
                    let seed = DJHomePlaylistSeed(
                        id: playlist.id,
                        title: playlist.title,
                        author: playlist.author,
                        shelfTitle: shelf.title
                    )
                    if isSupermixTitle(playlist.title) {
                        explicitSupermixes.append(seed)
                    } else if isTryNewShelf {
                        tryNewPlaylists.append(seed)
                    } else if isPersonalizedMixTitle(playlist.title) {
                        personalizedMixes.append(seed)
                    } else {
                        otherPlaylists.append(seed)
                    }
                case let .album(album):
                    guard !isExcludedCollectionTitle(album.title),
                          seenAlbums.insert(album.id).inserted else {
                        continue
                    }
                    albums.append(
                        DJHomeAlbumSeed(
                            id: album.id,
                            title: album.title,
                            artist: album.artist,
                            shelfTitle: shelf.title
                        )
                    )
                case let .song(track):
                    guard isAllowedTrack(
                        track,
                        avoidArtists: avoidArtists,
                        allowCoversAndRemixes: allowCoversAndRemixes
                    ),
                          seenTracks.insert(track.id).inserted else {
                        continue
                    }
                    let shelfTrack = DJShelfTrack(track: track, shelfTitle: shelf.title)
                    if isTryNewShelf {
                        tryNewTracks.append(shelfTrack)
                    } else {
                        looseTracks.append(shelfTrack)
                    }
                case .artist:
                    break
                }
            }
        }

        return DJCommuteSeedPool(
            supermixes: explicitSupermixes + personalizedMixes,
            trySomethingNewPlaylists: tryNewPlaylists,
            trySomethingNewTracks: tryNewTracks,
            commutePlaylists: otherPlaylists,
            albums: albums,
            looseTracks: looseTracks
        )
    }

    public static func normalizedArtistKey(_ artist: String) -> String {
        var base = artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for separator in [" feat. ", " ft. ", " featuring "] {
            if let range = base.range(of: separator) {
                base = String(base[..<range.lowerBound])
                break
            }
        }
        return base.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizedAlbumKey(for track: Track) -> String? {
        if let albumID = track.albumID?.trimmingCharacters(in: .whitespacesAndNewlines), !albumID.isEmpty {
            return "id:\(albumID.lowercased())"
        }
        if let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            return "title:\(album.lowercased())"
        }
        return nil
    }

    /// Spreads candidate tracks across artists and albums, filters/deprioritizes recently served tracks and artists,
    /// and enforces per-artist/per-album caps before appending overflow tracks only if needed to avoid starvation.
    public static func diversifyCandidates(
        _ tracks: [Track],
        recentlyServedIDs: Set<String> = [],
        recentlyPlayedIDs: Set<String> = [],
        recentArtists: [String] = [],
        excludingIDs: Set<String> = [],
        maxPerArtist: Int = 2,
        maxPerAlbum: Int? = nil,
        minimumBeforeOverflow: Int = 10,
        limit: Int = 60
    ) -> [Track] {
        var rng = SystemRandomNumberGenerator()
        return diversifyCandidates(
            tracks,
            recentlyServedIDs: recentlyServedIDs,
            recentlyPlayedIDs: recentlyPlayedIDs,
            recentArtists: recentArtists,
            excludingIDs: excludingIDs,
            maxPerArtist: maxPerArtist,
            maxPerAlbum: maxPerAlbum,
            minimumBeforeOverflow: minimumBeforeOverflow,
            limit: limit,
            using: &rng
        )
    }

    public static func diversifyCandidates<R: RandomNumberGenerator>(
        _ tracks: [Track],
        recentlyServedIDs: Set<String> = [],
        recentlyPlayedIDs: Set<String> = [],
        recentArtists: [String] = [],
        excludingIDs: Set<String> = [],
        maxPerArtist: Int = 2,
        maxPerAlbum: Int? = nil,
        minimumBeforeOverflow: Int = 10,
        limit: Int = 60,
        using generator: inout R
    ) -> [Track] {
        guard limit > 0 else { return [] }

        var seenIDs = Set<String>()
        let unique = tracks.filter { track in
            guard !excludingIDs.contains(track.id) else { return false }
            return seenIDs.insert(track.id).inserted
        }
        guard !unique.isEmpty else { return [] }

        let cooledArtists = Set(
            recentArtists
                .map { normalizedArtistKey($0) }
                .filter { !$0.isEmpty }
        )

        var tier0Fresh: [Track] = []
        var tier1RecentArtist: [Track] = []
        var tier2RecentlyPlayed: [Track] = []
        var tier3RecentlyServed: [Track] = []

        for track in unique {
            let artistKey = normalizedArtistKey(track.artist)
            if recentlyServedIDs.contains(track.id) {
                tier3RecentlyServed.append(track)
            } else if recentlyPlayedIDs.contains(track.id) {
                tier2RecentlyPlayed.append(track)
            } else if cooledArtists.contains(artistKey) {
                tier1RecentArtist.append(track)
            } else {
                tier0Fresh.append(track)
            }
        }

        let effectiveCap = max(1, maxPerArtist)
        let effectiveAlbumCap = maxPerAlbum.map { max(1, $0) }
        var artistCounts: [String: Int] = [:]
        var albumCounts: [String: Int] = [:]
        var result: [Track] = []
        var deferredOverflow: [Track] = []

        func appendRoundRobin(from pool: [Track]) {
            guard !pool.isEmpty, result.count < limit else { return }
            let shuffled = pool.shuffled(using: &generator)
            var buckets: [String: [Track]] = [:]
            for track in shuffled {
                buckets[normalizedArtistKey(track.artist), default: []].append(track)
            }
            var artistKeys = Array(buckets.keys).shuffled(using: &generator)

            while !artistKeys.isEmpty && result.count < limit {
                var nextRoundKeys: [String] = []
                for key in artistKeys {
                    guard result.count < limit else { break }
                    guard var bucket = buckets[key], !bucket.isEmpty else { continue }
                    let currentCount = artistCounts[key, default: 0]
                    guard currentCount < effectiveCap else {
                        deferredOverflow.append(contentsOf: bucket)
                        buckets[key] = nil
                        continue
                    }

                    // Pick the first track in this artist bucket that still fits the album cap.
                    var chosenIndex: Int?
                    if let effectiveAlbumCap {
                        for idx in bucket.indices {
                            if let albKey = normalizedAlbumKey(for: bucket[idx]) {
                                if albumCounts[albKey, default: 0] < effectiveAlbumCap {
                                    chosenIndex = idx
                                    break
                                }
                            } else {
                                chosenIndex = idx
                                break
                            }
                        }
                    } else {
                        chosenIndex = 0
                    }

                    if let idx = chosenIndex {
                        let nextTrack = bucket.remove(at: idx)
                        result.append(nextTrack)
                        artistCounts[key] = currentCount + 1
                        if let albKey = normalizedAlbumKey(for: nextTrack) {
                            albumCounts[albKey, default: 0] += 1
                        }
                        buckets[key] = bucket
                        if !bucket.isEmpty && artistCounts[key, default: 0] < effectiveCap {
                            nextRoundKeys.append(key)
                        } else if !bucket.isEmpty {
                            deferredOverflow.append(contentsOf: bucket)
                            buckets[key] = nil
                        }
                    } else {
                        deferredOverflow.append(contentsOf: bucket)
                        buckets[key] = nil
                    }
                }
                artistKeys = nextRoundKeys.shuffled(using: &generator)
            }
        }

        appendRoundRobin(from: tier0Fresh)
        appendRoundRobin(from: tier1RecentArtist)
        if result.count < min(limit, max(minimumBeforeOverflow, 12)) {
            appendRoundRobin(from: tier2RecentlyPlayed)
        }
        if result.count < min(limit, minimumBeforeOverflow) {
            appendRoundRobin(from: tier3RecentlyServed)
        }
        if result.count < min(limit, minimumBeforeOverflow) && !deferredOverflow.isEmpty {
            let needed = min(limit, minimumBeforeOverflow) - result.count
            result.append(contentsOf: deferredOverflow.shuffled(using: &generator).prefix(needed))
        }

        return Array(result.prefix(limit))
    }

    /// Selects up to `limit` distinct-artist radio seed tracks, prioritizing fresh (uncooled) artists
    /// and excluding disallowed, already-served, or previously cooled track IDs.
    public static func selectRadioSeeds(
        from candidates: [Track],
        excludingIDs: Set<String> = [],
        recentArtists: [String] = [],
        avoidArtists: [String] = [],
        allowCoversAndRemixes: Bool = false,
        limit: Int = 2
    ) -> [Track] {
        guard limit > 0 else { return [] }
        let cooledArtists = Set(
            recentArtists
                .map { normalizedArtistKey($0) }
                .filter { !$0.isEmpty }
        )

        var seenTrackIDs = Set<String>()
        var freshByArtist: [Track] = []
        var cooledByArtist: [Track] = []
        var seenFreshArtists = Set<String>()
        var seenCooledArtists = Set<String>()

        for track in candidates {
            guard !excludingIDs.contains(track.id),
                  seenTrackIDs.insert(track.id).inserted,
                  isAllowedTrack(track, avoidArtists: avoidArtists, allowCoversAndRemixes: allowCoversAndRemixes) else {
                continue
            }
            let artistKey = normalizedArtistKey(track.artist)
            let isCooled = !artistKey.isEmpty && cooledArtists.contains(artistKey)
            if isCooled {
                if artistKey.isEmpty || seenCooledArtists.insert(artistKey).inserted {
                    cooledByArtist.append(track)
                }
            } else {
                if artistKey.isEmpty || seenFreshArtists.insert(artistKey).inserted {
                    freshByArtist.append(track)
                }
            }
        }

        var selected: [Track] = Array(freshByArtist.prefix(limit))
        if selected.count < limit {
            var pickedArtists = Set(selected.map { normalizedArtistKey($0.artist) }.filter { !$0.isEmpty })
            for candidate in cooledByArtist {
                guard selected.count < limit else { break }
                let key = normalizedArtistKey(candidate.artist)
                if key.isEmpty || pickedArtists.insert(key).inserted {
                    selected.append(candidate)
                }
            }
        }
        return selected
    }
}

public struct DJSetPlan: Codable, Equatable, Sendable {
    public let theme: String
    public let trackIDs: [String]
    public let introScript: String

    public init(theme: String, trackIDs: [String], introScript: String) {
        self.theme = theme
        self.trackIDs = trackIDs
        self.introScript = introScript
    }
}

public struct DJQueueReceipt: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let summary: String
    public let tracksAdded: [Track]
    public let tracksRemoved: [Track]
    public let previousUpcoming: [QueueItem]
    public let isAutomatic: Bool
    public var isUndone: Bool
    public let supportsUndo: Bool

    public init(
        id: UUID = UUID(),
        summary: String,
        tracksAdded: [Track] = [],
        tracksRemoved: [Track] = [],
        previousUpcoming: [QueueItem] = [],
        isAutomatic: Bool = false,
        isUndone: Bool = false,
        supportsUndo: Bool = true
    ) {
        self.id = id
        self.summary = summary
        self.tracksAdded = tracksAdded
        self.tracksRemoved = tracksRemoved
        self.previousUpcoming = previousUpcoming
        self.isAutomatic = isAutomatic
        self.isUndone = isUndone
        self.supportsUndo = supportsUndo
    }
}

public struct DJChatMessage: Identifiable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
        case receipt
    }

    public let id: UUID
    public let role: Role
    public let text: String
    public let actionSummaries: [String]
    public var receipt: DJQueueReceipt?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        actionSummaries: [String] = [],
        receipt: DJQueueReceipt? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.actionSummaries = actionSummaries
        self.receipt = receipt
        self.timestamp = timestamp
    }
}

public struct DJToolArguments: Equatable, Sendable {
    public let rawJSON: String

    public init(rawJSON: String) {
        self.rawJSON = rawJSON
    }

    private func parsedDictionary() -> [String: Any] {
        guard let data = rawJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    public func string(_ key: String) -> String? {
        guard let value = parsedDictionary()[key] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func firstString(_ keys: [String]) -> String? {
        for key in keys {
            if let value = string(key) {
                return value
            }
        }
        return nil
    }

    public func stringArray(_ key: String) -> [String] {
        guard let array = parsedDictionary()[key] as? [Any] else { return [] }
        return array.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public func firstStringArray(_ keys: [String]) -> [String] {
        for key in keys {
            let values = stringArray(key)
            if !values.isEmpty {
                return values
            }
        }
        return []
    }
}

public struct DJSessionFeedback: Equatable, Sendable {
    public var skippedTracks: [Track]
    public var likedTracks: [Track]
    public var dislikedTracks: [Track]

    public init(
        skippedTracks: [Track] = [],
        likedTracks: [Track] = [],
        dislikedTracks: [Track] = []
    ) {
        self.skippedTracks = skippedTracks
        self.likedTracks = likedTracks
        self.dislikedTracks = dislikedTracks
    }

    public var isEmpty: Bool {
        skippedTracks.isEmpty && likedTracks.isEmpty && dislikedTracks.isEmpty
    }

    public func promptSummary() -> String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !likedTracks.isEmpty {
            let summary = likedTracks.suffix(6).map { "\($0.title) — \($0.artist)" }.joined(separator: "; ")
            lines.append("Session likes (lean toward this feel): \(summary)")
        }
        if !skippedTracks.isEmpty {
            let summary = skippedTracks.suffix(6).map { "\($0.title) — \($0.artist)" }.joined(separator: "; ")
            lines.append("Session quick-skips (steer away from this feel/energy): \(summary)")
        }
        if !dislikedTracks.isEmpty {
            let summary = dislikedTracks.suffix(6).map { "\($0.title) — \($0.artist)" }.joined(separator: "; ")
            lines.append("Session dislikes (avoid): \(summary)")
        }
        return lines.joined(separator: "\n")
    }
}

public struct DJTasteProfile: Equatable, Sendable {
    public var topPlayedArtists: [String]
    public var savedArtists: [String]
    public var likedTracks: [Track]
    public var topPlayedTracks: [Track]

    public init(
        topPlayedArtists: [String] = [],
        savedArtists: [String] = [],
        likedTracks: [Track] = [],
        topPlayedTracks: [Track] = []
    ) {
        self.topPlayedArtists = topPlayedArtists
        self.savedArtists = savedArtists
        self.likedTracks = likedTracks
        self.topPlayedTracks = topPlayedTracks
    }

    public var isEmpty: Bool {
        topPlayedArtists.isEmpty
            && savedArtists.isEmpty
            && likedTracks.isEmpty
            && topPlayedTracks.isEmpty
    }

    public func promptSummary() -> String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !topPlayedArtists.isEmpty {
            lines.append("Most-played artists (real listening history): \(topPlayedArtists.prefix(12).joined(separator: ", "))")
        }
        if !savedArtists.isEmpty {
            lines.append("Saved library artists: \(savedArtists.prefix(12).joined(separator: ", "))")
        }
        if !likedTracks.isEmpty {
            let summary = likedTracks.prefix(8).map { "\($0.title) — \($0.artist)" }.joined(separator: "; ")
            lines.append("Liked songs anchor: \(summary)")
        }
        if !topPlayedTracks.isEmpty {
            let summary = topPlayedTracks.prefix(8).map { "\($0.title) — \($0.artist)" }.joined(separator: "; ")
            lines.append("Frequently played songs: \(summary)")
        }
        return lines.joined(separator: "\n")
    }
}

public actor DJTokenStore {
    private let secureStore: SecureStore
    private static let llmKeyAccount = "dj-llm-api-key"
    private static let openRouterVoiceKeyAccount = "dj-openrouter-voice-api-key"
    private static let fishAudioKeyAccount = "dj-fish-audio-api-key"
    private static let gradiumKeyAccount = "dj-gradium-api-key"
    private static let inworldKeyAccount = "dj-inworld-api-key"
    private static let huggingFaceTokenAccount = "dj-huggingface-token"

    public init(service: String = "vg.nat.Kanagawa.dj") {
        self.secureStore = SecureStore(service: service)
    }

    public func loadLLMAPIKey() -> String? { loadKey(account: Self.llmKeyAccount) }
    public func saveLLMAPIKey(_ key: String) throws { try saveKey(key, account: Self.llmKeyAccount) }
    public func clearLLMAPIKey() throws { try secureStore.delete(for: Self.llmKeyAccount) }

    public func loadOpenRouterVoiceAPIKey() -> String? { loadKey(account: Self.openRouterVoiceKeyAccount) }
    public func saveOpenRouterVoiceAPIKey(_ key: String) throws { try saveKey(key, account: Self.openRouterVoiceKeyAccount) }
    public func clearOpenRouterVoiceAPIKey() throws { try secureStore.delete(for: Self.openRouterVoiceKeyAccount) }

    public func loadFishAudioAPIKey() -> String? { loadKey(account: Self.fishAudioKeyAccount) }
    public func saveFishAudioAPIKey(_ key: String) throws { try saveKey(key, account: Self.fishAudioKeyAccount) }
    public func clearFishAudioAPIKey() throws { try secureStore.delete(for: Self.fishAudioKeyAccount) }

    public func loadGradiumAPIKey() -> String? { loadKey(account: Self.gradiumKeyAccount) }
    public func saveGradiumAPIKey(_ key: String) throws { try saveKey(key, account: Self.gradiumKeyAccount) }
    public func clearGradiumAPIKey() throws { try secureStore.delete(for: Self.gradiumKeyAccount) }

    public func loadInworldAPIKey() -> String? { loadKey(account: Self.inworldKeyAccount) }
    public func saveInworldAPIKey(_ key: String) throws { try saveKey(key, account: Self.inworldKeyAccount) }
    public func clearInworldAPIKey() throws { try secureStore.delete(for: Self.inworldKeyAccount) }

    public func loadHuggingFaceToken() -> String? { loadKey(account: Self.huggingFaceTokenAccount) }
    public func saveHuggingFaceToken(_ token: String) throws { try saveKey(token, account: Self.huggingFaceTokenAccount) }
    public func clearHuggingFaceToken() throws { try secureStore.delete(for: Self.huggingFaceTokenAccount) }

    private func loadKey(account: String) -> String? {
        guard let data = try? secureStore.load(for: account),
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            return nil
        }
        return key
    }

    private func saveKey(_ key: String, account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try secureStore.delete(for: account)
            return
        }
        try secureStore.save(Data(trimmed.utf8), for: account)
    }
}
