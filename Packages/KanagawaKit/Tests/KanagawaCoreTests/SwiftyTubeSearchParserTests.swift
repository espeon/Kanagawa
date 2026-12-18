import Foundation
import Testing
@testable import KanagawaCore

private func makeRenderer(
    videoID: String,
    title: String,
    artist: String,
    musicVideoType: String?,
    putTypeInTitleRun: Bool = false
) -> [String: Any] {
    var watchEndpoint: [String: Any] = ["videoId": videoID]
    if let musicVideoType {
        watchEndpoint["watchEndpointMusicSupportedConfigs"] = [
            "watchEndpointMusicConfig": [
                "musicVideoType": musicVideoType
            ]
        ]
    }

    var titleRun: [String: Any] = ["text": title]
    if putTypeInTitleRun {
        titleRun["navigationEndpoint"] = ["watchEndpoint": watchEndpoint]
    }

    var overlayWatch: [String: Any] = ["videoId": videoID]
    if !putTypeInTitleRun, let musicVideoType {
        overlayWatch["watchEndpointMusicSupportedConfigs"] = [
            "watchEndpointMusicConfig": [
                "musicVideoType": musicVideoType
            ]
        ]
    }

    return [
        "musicResponsiveListItemRenderer": [
            "playlistItemData": ["videoId": videoID],
            "overlay": [
                "musicItemThumbnailOverlayRenderer": [
                    "content": [
                        "musicPlayButtonRenderer": [
                            "playNavigationEndpoint": [
                                "watchEndpoint": overlayWatch
                            ]
                        ]
                    ]
                ]
            ],
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [titleRun]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                ["text": artist],
                                ["text": " • "],
                                ["text": "3:20"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

@Test func filtersSearchResultsToATVByDefaultAndAlwaysDropsPodcasts() {
    let payload: [String: Any] = [
        "contents": [
            "items": [
                makeRenderer(videoID: "atv1", title: "Real Track", artist: "Artist A", musicVideoType: "MUSIC_VIDEO_TYPE_ATV"),
                makeRenderer(videoID: "atv2", title: "Title Run Track", artist: "Artist B", musicVideoType: "MUSIC_VIDEO_TYPE_ATV", putTypeInTitleRun: true),
                makeRenderer(videoID: "omv1", title: "Official MV", artist: "Artist C", musicVideoType: "MUSIC_VIDEO_TYPE_OMV"),
                makeRenderer(videoID: "ugc1", title: "Fan Upload", artist: "Artist D", musicVideoType: "MUSIC_VIDEO_TYPE_UGC"),
                makeRenderer(videoID: "pod1", title: "Podcast Ep", artist: "Host E", musicVideoType: "MUSIC_VIDEO_TYPE_PODCAST_EPISODE"),
                makeRenderer(videoID: "unk1", title: "Unknown Type", artist: "Artist F", musicVideoType: nil)
            ]
        ]
    ]

    let strictATV = SwiftyTubeAdapter.parseSongSearchResults(from: payload, audioTracksOnly: true)
    #expect(strictATV.map(\.id) == ["atv1", "atv2"])

    let allMusic = SwiftyTubeAdapter.parseSongSearchResults(from: payload, audioTracksOnly: false)
    #expect(allMusic.map(\.id) == ["atv1", "atv2", "omv1", "ugc1", "unk1"])
}

@Test func albumDetailPrefersHeaderOLAKPlaylistATVTracksAndHeaderArtwork() {
    let headerArtwork = "https://lh3.googleusercontent.com/art=w544-h544-l90-rj"
    let albumJSON: [String: Any] = [
        "contents": [
            "twoColumnBrowseResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicResponsiveHeaderRenderer": [
                                                "title": ["runs": [["text": "Test Album"]]],
                                                "straplineTextOne": ["runs": [["text": "Test Artist"]]],
                                                "subtitle": ["runs": [["text": "Album"], ["text": " • "], ["text": "2024"]]],
                                                "thumbnail": [
                                                    "musicThumbnailRenderer": [
                                                        "thumbnail": ["thumbnails": [["url": headerArtwork]]]
                                                    ]
                                                ],
                                                "buttons": [
                                                    [
                                                        "musicPlayButtonRenderer": [
                                                            "playNavigationEndpoint": [
                                                                "watchPlaylistEndpoint": ["playlistId": "OLAK5uy_headerAudio"]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ],
                "secondaryContents": [
                    "sectionListRenderer": [
                        "contents": [
                            [
                                "musicShelfRenderer": [
                                    "contents": [
                                        makeRenderer(videoID: "omv_track_1", title: "Track One", artist: "Test Artist", musicVideoType: "MUSIC_VIDEO_TYPE_OMV")
                                    ]
                                ]
                            ],
                            [
                                "musicCarouselShelfRenderer": [
                                    "contents": [
                                        ["musicTwoRowItemRenderer": ["playlistId": "OLAK5uy_relatedOtherAlbum"]]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let trackListJSON: [String: Any] = [
        "contents": [
            "twoColumnBrowseResultsRenderer": [
                "secondaryContents": [
                    "sectionListRenderer": [
                        "contents": [
                            [
                                "musicPlaylistShelfRenderer": [
                                    "contents": [
                                        makeRenderer(videoID: "atv_track_1", title: "Track One", artist: "Test Artist", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    #expect(SwiftyTubeAdapter.extractAlbumAudioPlaylistID(from: albumJSON) == "OLAK5uy_headerAudio")

    let parsed = SwiftyTubeAdapter.parseAlbumDetail(
        from: albumJSON,
        trackListJSON: trackListJSON,
        browseID: "MPREb_test123"
    )
    #expect(parsed?.tracks.map(\.id) == ["atv_track_1"])
    #expect(parsed?.tracks.first?.album == "Test Album")
    #expect(parsed?.tracks.first?.artworkURL == parsed?.artworkURL)
}

@Test func extractsFeedContinuationTokenFromInitialAndContinuationResponses() {
    let initialResponse: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "continuations": [
                                        [
                                            "nextContinuationData": [
                                                "continuation": "token_page_2"
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let continuationResponse: [String: Any] = [
        "continuationContents": [
            "sectionListContinuation": [
                "continuations": [
                    [
                        "nextContinuationData": [
                            "continuation": "token_page_3"
                        ]
                    ]
                ]
            ]
        ]
    ]

    let emptyResponse: [String: Any] = ["contents": [:]]

    #expect(SwiftyTubeAdapter.extractFeedContinuationToken(from: initialResponse) == "token_page_2")
    #expect(SwiftyTubeAdapter.extractFeedContinuationToken(from: continuationResponse) == "token_page_3")
    #expect(SwiftyTubeAdapter.extractFeedContinuationToken(from: emptyResponse) == nil)
}

private func makeTwoRowCard(
    title: String,
    subtitle: [String],
    browseID: String,
    pageType: String
) -> [String: Any] {
    [
        "musicTwoRowItemRenderer": [
            "title": ["runs": [["text": title]]],
            "subtitle": ["runs": subtitle.enumerated().flatMap { idx, text -> [[String: Any]] in
                idx == 0 ? [["text": text]] : [["text": " • "], ["text": text]]
            }],
            "navigationEndpoint": [
                "browseEndpoint": [
                    "browseId": browseID,
                    "browseEndpointContextSupportedConfigs": [
                        "browseEndpointContextMusicConfig": [
                            "pageType": pageType
                        ]
                    ]
                ]
            ]
        ]
    ]
}

@Test func parsesArtistDetailSeparatingAlbumsSinglesFeaturedAndRelated() {
    let artistJSON: [String: Any] = [
        "header": [
            "musicImmersiveHeaderRenderer": [
                "title": ["runs": [["text": "Fujii Kaze"]]],
                "description": ["runs": [["text": "Singer-songwriter"]]]
            ]
        ],
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    [
                                        "musicShelfRenderer": [
                                            "contents": [
                                                makeRenderer(videoID: "song_1", title: "Shinunoga E-Wa", artist: "Fujii Kaze", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                            ]
                                        ]
                                    ],
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Albums"]]],
                                                    "moreContentButton": [
                                                        "buttonRenderer": [
                                                            "navigationEndpoint": [
                                                                "browseEndpoint": [
                                                                    "browseId": "MPADUC123",
                                                                    "params": "albums_params"
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            "contents": [
                                                makeTwoRowCard(title: "LOVE ALL SERVE ALL", subtitle: ["2022"], browseID: "MPREb_album1", pageType: "MUSIC_PAGE_TYPE_ALBUM")
                                            ]
                                        ]
                                    ],
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Singles & EPs"]]],
                                                    "moreContentButton": [
                                                        "buttonRenderer": [
                                                            "navigationEndpoint": [
                                                                "browseEndpoint": [
                                                                    "browseId": "MPADUC123",
                                                                    "params": "singles_params"
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            "contents": [
                                                makeTwoRowCard(title: "Michi Teyu Ku", subtitle: ["Single", "2024"], browseID: "MPREb_single1", pageType: "MUSIC_PAGE_TYPE_ALBUM")
                                            ]
                                        ]
                                    ],
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Featured on"]]]
                                                ]
                                            ],
                                            "contents": [
                                                makeTwoRowCard(title: "Tokyo Rising", subtitle: ["YouTube Music"], browseID: "VLPL_123", pageType: "MUSIC_PAGE_TYPE_PLAYLIST")
                                            ]
                                        ]
                                    ],
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Fans might also like"]]]
                                                ]
                                            ],
                                            "contents": [
                                                makeTwoRowCard(title: "Vaundy", subtitle: ["2M subscribers"], browseID: "UC_vaundy", pageType: "MUSIC_PAGE_TYPE_ARTIST")
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let parsed = SwiftyTubeAdapter.parseArtistDetail(from: artistJSON, browseID: "UC_kaze")
    #expect(parsed?.name == "Fujii Kaze")
    #expect(parsed?.topSongs.map(\.id) == ["song_1"])
    #expect(parsed?.albums.map(\.id) == ["MPREb_album1"])
    #expect(parsed?.albumsLink == BrowseDestinationLink(browseID: "MPADUC123", params: "albums_params"))
    #expect(parsed?.singles.map(\.id) == ["MPREb_single1"])
    #expect(parsed?.singlesLink == BrowseDestinationLink(browseID: "MPADUC123", params: "singles_params"))
    #expect(parsed?.featuredPlaylists.map(\.id) == ["VLPL_123"])
    #expect(parsed?.relatedArtists.map(\.id) == ["UC_vaundy"])
}

@Test func parsesArtistSubscriptionStateAndChannelID() {
    let explicitChannelJSON: [String: Any] = [
        "header": [
            "musicImmersiveHeaderRenderer": [
                "title": ["runs": [["text": "Fujii Kaze"]]],
                "subscriptionButton": [
                    "subscribeButtonRenderer": [
                        "subscribed": true,
                        "channelId": "UC_explicit_channel"
                    ]
                ]
            ]
        ]
    ]

    let parsedExplicit = SwiftyTubeAdapter.parseArtistDetail(from: explicitChannelJSON, browseID: "UC_kaze")
    #expect(parsedExplicit?.isSubscribed == true)
    #expect(parsedExplicit?.subscriptionChannelID == "UC_explicit_channel")
    #expect(parsedExplicit?.effectiveChannelID == "UC_explicit_channel")

    let endpointFallbackJSON: [String: Any] = [
        "header": [
            "musicVisualHeaderRenderer": [
                "title": ["runs": [["text": "Vaundy"]]],
                "subscriptionButton": [
                    "subscribeButtonRenderer": [
                        "subscribed": false,
                        "onSubscribeEndpoints": [
                            [
                                "subscribeEndpoint": [
                                    "channelIds": ["UC_endpoint_channel"]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let parsedFallback = SwiftyTubeAdapter.parseArtistDetail(from: endpointFallbackJSON, browseID: "UC_vaundy")
    #expect(parsedFallback?.isSubscribed == false)
    #expect(parsedFallback?.subscriptionChannelID == "UC_endpoint_channel")
    #expect(parsedFallback?.effectiveChannelID == "UC_endpoint_channel")
}

@Test func parsesAlbumDetailWithArtistLinkOtherVersionsAndRelatedShelves() {
    let albumJSON: [String: Any] = [
        "contents": [
            "twoColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [[
                                    "musicResponsiveHeaderRenderer": [
                                        "title": ["runs": [["text": "HELP EVER HURT NEVER"]]],
                                        "straplineTextOne": [
                                            "runs": [[
                                                "text": "Fujii Kaze",
                                                "navigationEndpoint": [
                                                    "browseEndpoint": [
                                                        "browseId": "UC_kaze",
                                                        "browseEndpointContextSupportedConfigs": [
                                                            "browseEndpointContextMusicConfig": [
                                                                "pageType": "MUSIC_PAGE_TYPE_ARTIST"
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]]
                                        ],
                                        "subtitle": ["runs": [["text": "Album"], ["text": " • "], ["text": "2020"]]],
                                        "description": [
                                            "musicDescriptionShelfRenderer": [
                                                "description": ["runs": [["text": "Debut studio album."]]]
                                            ]
                                        ]
                                    ]
                                ]]
                            ]
                        ]
                    ]
                ]],
                "secondaryContents": [
                    "sectionListRenderer": [
                        "contents": [
                            [
                                "musicShelfRenderer": [
                                    "contents": [
                                        makeRenderer(videoID: "track_1", title: "Nan-Nan", artist: "Fujii Kaze", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                    ]
                                ]
                            ],
                            [
                                "musicCarouselShelfRenderer": [
                                    "header": [
                                        "musicCarouselShelfBasicHeaderRenderer": [
                                            "title": ["runs": [["text": "Other versions"]]]
                                        ]
                                    ],
                                    "contents": [
                                        makeTwoRowCard(title: "HELP EVER HURT COVER", subtitle: ["Album", "2021"], browseID: "MPREb_cover", pageType: "MUSIC_PAGE_TYPE_ALBUM")
                                    ]
                                ]
                            ],
                            [
                                "musicCarouselShelfRenderer": [
                                    "header": [
                                        "musicCarouselShelfBasicHeaderRenderer": [
                                            "title": ["runs": [["text": "Releases for you"]]]
                                        ]
                                    ],
                                    "contents": [
                                        makeTwoRowCard(title: "strobo", subtitle: ["Vaundy", "2020"], browseID: "MPREb_strobo", pageType: "MUSIC_PAGE_TYPE_ALBUM")
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let parsed = SwiftyTubeAdapter.parseAlbumDetail(from: albumJSON, trackListJSON: nil, browseID: "MPREb_hehn")
    #expect(parsed?.artist == "Fujii Kaze")
    #expect(parsed?.artistID == "UC_kaze")
    #expect(parsed?.year == "2020")
    #expect(parsed?.description == "Debut studio album.")
    #expect(parsed?.otherVersions.map(\.id) == ["MPREb_cover"])
    #expect(parsed?.relatedShelves.map(\.title) == ["Releases for you"])
    #expect(parsed?.relatedShelves.first?.items.first?.id == "album:MPREb_strobo")
}

@Test func parsesHistorySectionsGroupedByDateHeader() {
    let historyJSON: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    [
                                        "musicShelfRenderer": [
                                            "title": ["runs": [["text": "Today"]]],
                                            "contents": [
                                                makeRenderer(videoID: "vid_today_1", title: "Matsuri", artist: "Fujii Kaze", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                            ]
                                        ]
                                    ],
                                    [
                                        "musicShelfRenderer": [
                                            "title": ["runs": [["text": "Yesterday"]]],
                                            "contents": [
                                                makeRenderer(videoID: "vid_yest_1", title: "Grace", artist: "Fujii Kaze", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let sections = SwiftyTubeAdapter.parseHistorySections(from: historyJSON)
    #expect(sections.map(\.title) == ["Today", "Yesterday"])
    #expect(sections.first?.tracks.map(\.id) == ["vid_today_1"])
    #expect(sections.last?.tracks.map(\.id) == ["vid_yest_1"])
}

@Test func parsesMoodChipsFromHomeFeedResponse() {
    let homeJSON: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "header": [
                                    "chipCloudRenderer": [
                                        "chips": [
                                            [
                                                "chipCloudChipRenderer": [
                                                    "text": ["runs": [["text": "Energize"]]],
                                                    "isSelected": false,
                                                    "navigationEndpoint": [
                                                        "browseEndpoint": [
                                                            "browseId": "FEmusic_home",
                                                            "params": "chip_energize"
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            [
                                                "chipCloudChipRenderer": [
                                                    "text": ["runs": [["text": "Focus"]]],
                                                    "isSelected": true,
                                                    "navigationEndpoint": [
                                                        "browseEndpoint": [
                                                            "browseId": "FEmusic_home",
                                                            "params": "chip_focus"
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let chips = SwiftyTubeAdapter.parseFeedChips(from: homeJSON)
    #expect(chips.map(\.title) == ["Energize", "Focus"])
    #expect(chips.first?.params == "chip_energize")
    #expect(chips.first?.isSelected == false)
    #expect(chips.last?.isSelected == true)
}

@Test func parsesExploreCategoryTilesWithStripeColors() {
    let exploreJSON: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [[
                                    "gridRenderer": [
                                        "items": [
                                            [
                                                "musicNavigationButtonRenderer": [
                                                    "buttonText": ["runs": [["text": "New releases"]]],
                                                    "solid": ["leftStripeColor": Int64(4_294_205_031)],
                                                    "clickCommand": [
                                                        "browseEndpoint": [
                                                            "browseId": "FEmusic_new_releases",
                                                            "params": "new_rel_params"
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            [
                                                "musicNavigationButtonRenderer": [
                                                    "buttonText": ["runs": [["text": "Moods & genres"]]],
                                                    "solid": ["leftStripeColor": Int64(4_281_558_783)],
                                                    "clickCommand": [
                                                        "browseEndpoint": [
                                                            "browseId": "FEmusic_moods_and_genres"
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let tiles = SwiftyTubeAdapter.parseCategoryTiles(from: exploreJSON)
    #expect(tiles.map(\.title) == ["New releases", "Moods & genres"])
    #expect(tiles.first?.browseID == "FEmusic_new_releases")
    #expect(tiles.first?.params == "new_rel_params")
    #expect(tiles.first?.accentColorARGB == 4_294_205_031)
    #expect(tiles.last?.browseID == "FEmusic_moods_and_genres")
}

@Test func parsesArtistAndAlbumBrowseIDsOnSearchTracks() {
    let renderer: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "Shinunoga E-Wa"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                [
                                    "text": "Fujii Kaze",
                                    "navigationEndpoint": [
                                        "browseEndpoint": [
                                            "browseId": "UC_artist_fujii",
                                            "browseEndpointContextSupportedConfigs": [
                                                "browseEndpointContextMusicConfig": [
                                                    "pageType": "MUSIC_PAGE_TYPE_ARTIST"
                                                ]
                                            ]
                                        ]
                                    ]
                                ],
                                ["text": " • "],
                                [
                                    "text": "HELP EVER HURT NEVER",
                                    "navigationEndpoint": [
                                        "browseEndpoint": [
                                            "browseId": "MPREb_album_hehn",
                                            "browseEndpointContextSupportedConfigs": [
                                                "browseEndpointContextMusicConfig": [
                                                    "pageType": "MUSIC_PAGE_TYPE_ALBUM"
                                                ]
                                            ]
                                        ]
                                    ]
                                ],
                                ["text": " • "],
                                ["text": "3:05"]
                            ]
                        ]
                    ]
                ]
            ],
            "overlay": [
                "musicItemThumbnailOverlayRenderer": [
                    "content": [
                        "musicPlayButtonRenderer": [
                            "playNavigationEndpoint": [
                                "watchEndpoint": [
                                    "videoId": "song_hehn_1",
                                    "watchEndpointMusicSupportedConfigs": [
                                        "watchEndpointMusicConfig": [
                                            "musicVideoType": "MUSIC_VIDEO_TYPE_ATV"
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let json: [String: Any] = ["contents": ["items": [renderer]]]
    let tracks = SwiftyTubeAdapter.parseSongSearchResults(from: json, audioTracksOnly: true)
    guard let track = tracks.first else {
        Issue.record("Expected parsed song track")
        return
    }
    #expect(track.artist == "Fujii Kaze")
    #expect(track.album == "HELP EVER HURT NEVER")
    #expect(track.artistID == "UC_artist_fujii")
    #expect(track.albumID == "MPREb_album_hehn")
}

@Test func resolvedRadioPlaylistIDDefaultsToRDAMVMAndPreservesExplicitRDPlaylist() {
    #expect(SwiftyTubeAdapter.resolvedRadioPlaylistID(videoID: "abc123", playlistID: nil) == "RDAMVMabc123")
    #expect(SwiftyTubeAdapter.resolvedRadioPlaylistID(videoID: "abc123", playlistID: "  ") == "RDAMVMabc123")
    #expect(
        SwiftyTubeAdapter.resolvedRadioPlaylistID(videoID: "abc123", playlistID: "RDAMPLxyz") == "RDAMPLxyz"
    )
}

@Test func parsesRadioPlaylistIDAndAudioVsVideoClassificationOnTwoRowItems() {
    let atvCard: [String: Any] = [
        "musicTwoRowItemRenderer": [
            "title": ["runs": [["text": "Masterpiece"]]],
            "subtitle": ["runs": [["text": "milet"]]],
            "navigationEndpoint": [
                "watchEndpoint": [
                    "videoId": "vid_atv",
                    "playlistId": "RDAMVMvid_atv",
                    "watchEndpointMusicSupportedConfigs": [
                        "watchEndpointMusicConfig": [
                            "musicVideoType": "MUSIC_VIDEO_TYPE_ATV"
                        ]
                    ]
                ]
            ]
        ]
    ]

    let ugcCard: [String: Any] = [
        "musicTwoRowItemRenderer": [
            "title": ["runs": [["text": "Live Cover"]]],
            "subtitle": ["runs": [["text": "Channel"]]],
            "navigationEndpoint": [
                "watchEndpoint": [
                    "videoId": "vid_ugc",
                    "watchEndpointMusicSupportedConfigs": [
                        "watchEndpointMusicConfig": [
                            "musicVideoType": "MUSIC_VIDEO_TYPE_UGC"
                        ]
                    ]
                ]
            ]
        ]
    ]

    let homeJSON: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Song mixes"]]]
                                                ]
                                            ],
                                            "contents": [atvCard, ugcCard]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let shelves = SwiftyTubeAdapter.parseFeedShelves(from: homeJSON)
    #expect(shelves.count == 1)
    let items = shelves[0].items
    guard items.count == 2,
          case let .song(atvTrack) = items[0],
          case let .song(ugcTrack) = items[1] else {
        Issue.record("Expected 2 parsed song items")
        return
    }

    #expect(atvTrack.radioPlaylistID == "RDAMVMvid_atv")
    #expect(atvTrack.isAudioTrack == true)
    #expect(atvTrack.isVideoOrUGC == false)

    #expect(ugcTrack.isAudioTrack == false)
    #expect(ugcTrack.isVideoOrUGC == true)
}

@Test func parseUpNextTracksUnwrapsWrapperPreferringATVAndExcludingCounterpartOfSeed() {
    func panelItem(videoID: String, title: String, videoType: String) -> [String: Any] {
        [
            "videoId": videoID,
            "title": ["runs": [["text": title]]],
            "shortBylineText": ["runs": [["text": "Artist"]]],
            "navigationEndpoint": [
                "watchEndpoint": [
                    "videoId": videoID,
                    "watchEndpointMusicSupportedConfigs": [
                        "watchEndpointMusicConfig": [
                            "musicVideoType": videoType
                        ]
                    ]
                ]
            ]
        ]
    }

    let nextJSON: [String: Any] = [
        "playlistPanelRenderer": [
            "contents": [
                [
                    "playlistPanelVideoWrapperRenderer": [
                        "primaryRenderer": [
                            "playlistPanelVideoRenderer": panelItem(
                                videoID: "seed_atv",
                                title: "Seed",
                                videoType: "MUSIC_VIDEO_TYPE_ATV"
                            )
                        ],
                        "counterpart": [
                            [
                                "counterpartRenderer": [
                                    "playlistPanelVideoRenderer": panelItem(
                                        videoID: "seed_omv",
                                        title: "Seed MV",
                                        videoType: "MUSIC_VIDEO_TYPE_OMV"
                                    )
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "playlistPanelVideoWrapperRenderer": [
                        "primaryRenderer": [
                            "playlistPanelVideoRenderer": panelItem(
                                videoID: "track1_omv",
                                title: "Track 1 MV",
                                videoType: "MUSIC_VIDEO_TYPE_OMV"
                            )
                        ],
                        "counterpart": [
                            [
                                "counterpartRenderer": [
                                    "playlistPanelVideoRenderer": panelItem(
                                        videoID: "track1_atv",
                                        title: "Track 1",
                                        videoType: "MUSIC_VIDEO_TYPE_ATV"
                                    )
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "playlistPanelVideoWrapperRenderer": [
                        "primaryRenderer": [
                            "playlistPanelVideoRenderer": panelItem(
                                videoID: "track2_atv",
                                title: "Track 2",
                                videoType: "MUSIC_VIDEO_TYPE_ATV"
                            )
                        ],
                        "counterpart": [
                            [
                                "counterpartRenderer": [
                                    "playlistPanelVideoRenderer": panelItem(
                                        videoID: "track2_omv",
                                        title: "Track 2 MV",
                                        videoType: "MUSIC_VIDEO_TYPE_OMV"
                                    )
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "playlistPanelVideoRenderer": panelItem(
                        videoID: "track3_atv",
                        title: "Track 3",
                        videoType: "MUSIC_VIDEO_TYPE_ATV"
                    )
                ]
            ]
        ]
    ]

    let tracks = SwiftyTubeAdapter.parseUpNextTracks(from: nextJSON, excluding: "seed_atv")
    #expect(tracks.map(\.id) == ["track1_atv", "track2_atv", "track3_atv"])
    #expect(tracks.first?.isAudioTrack == true)
}

@Test func filtersPlayAndViewCountsOutOfAlbumNameAndUsesExplicitAlbumColumn() {
    let playsTwoRow: [String: Any] = [
        "musicTwoRowItemRenderer": [
            "title": ["runs": [["text": "在這裡等你"]]],
            "subtitle": ["runs": [["text": "告五人"], ["text": " • "], ["text": "3M plays"]]],
            "navigationEndpoint": [
                "watchEndpoint": [
                    "videoId": "accusefive_1",
                    "watchEndpointMusicSupportedConfigs": [
                        "watchEndpointMusicConfig": [
                            "musicVideoType": "MUSIC_VIDEO_TYPE_ATV"
                        ]
                    ]
                ]
            ]
        ]
    ]

    let viewsTwoRow: [String: Any] = [
        "musicTwoRowItemRenderer": [
            "title": ["runs": [["text": "酸いも、甘いも"]]],
            "subtitle": ["runs": [["text": "Mitsuki Takahata"], ["text": " • "], ["text": "2.2M views"]]],
            "navigationEndpoint": [
                "watchEndpoint": [
                    "videoId": "mitsuki_1",
                    "watchEndpointMusicSupportedConfigs": [
                        "watchEndpointMusicConfig": [
                            "musicVideoType": "MUSIC_VIDEO_TYPE_UGC"
                        ]
                    ]
                ]
            ]
        ]
    ]

    let rowWithAlbumCol2: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "在這裡等你"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "告五人"], ["text": " • "], ["text": "3M plays"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                [
                                    "text": "帶你飛",
                                    "navigationEndpoint": [
                                        "browseEndpoint": [
                                            "browseId": "MPREb_album_1",
                                            "browseEndpointContextSupportedConfigs": [
                                                "browseEndpointContextMusicConfig": [
                                                    "pageType": "MUSIC_PAGE_TYPE_ALBUM"
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ],
            "playlistItemData": ["videoId": "accusefive_2"]
        ]
    ]

    let homeJSON: [String: Any] = [
        "contents": [
            "singleColumnBrowseResultsRenderer": [
                "tabs": [[
                    "tabRenderer": [
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    [
                                        "musicCarouselShelfRenderer": [
                                            "header": [
                                                "musicCarouselShelfBasicHeaderRenderer": [
                                                    "title": ["runs": [["text": "Quick picks"]]]
                                                ]
                                            ],
                                            "contents": [playsTwoRow, viewsTwoRow]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]]
            ]
        ]
    ]

    let shelves = SwiftyTubeAdapter.parseFeedShelves(from: homeJSON)
    #expect(shelves.count == 1)
    let shelfItems = shelves[0].items
    guard shelfItems.count == 2,
          case let .song(playsTrack) = shelfItems[0],
          case let .song(viewsTrack) = shelfItems[1] else {
        Issue.record("Expected 2 parsed two-row tracks")
        return
    }
    #expect(playsTrack.artist == "告五人")
    #expect(playsTrack.album == nil)
    #expect(viewsTrack.artist == "Mitsuki Takahata")
    #expect(viewsTrack.album == nil)

    let songSearchJSON: [String: Any] = ["contents": ["items": [rowWithAlbumCol2]]]
    let listTracks = SwiftyTubeAdapter.parseSongSearchResults(from: songSearchJSON, audioTracksOnly: false)
    #expect(listTracks.count == 1)
    #expect(listTracks.first?.artist == "告五人")
    #expect(listTracks.first?.album == "帶你飛")
    #expect(listTracks.first?.albumID == "MPREb_album_1")
}

@Test func filtersNBSPPlayCountAndReadsAlbumFromFourthFlexColumnInTopTracks() {
    let nbspInlinePlaysRow: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "まつり"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "藤井風"], ["text": " • "], ["text": "3M\u{00A0}plays"]]]
                    ]
                ]
            ],
            "playlistItemData": ["videoId": "top_nbsp_1"]
        ]
    ]

    let fourColTopSongsRow: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "まつり"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                [
                                    "text": "藤井風",
                                    "navigationEndpoint": [
                                        "browseEndpoint": [
                                            "browseId": "UC_artist_1",
                                            "browseEndpointContextSupportedConfigs": [
                                                "browseEndpointContextMusicConfig": [
                                                    "pageType": "MUSIC_PAGE_TYPE_ARTIST"
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "3M\u{00A0}plays"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                [
                                    "text": "LOVE ALL SERVE ALL",
                                    "navigationEndpoint": [
                                        "browseEndpoint": [
                                            "browseId": "MPREb_lasa",
                                            "browseEndpointContextSupportedConfigs": [
                                                "browseEndpointContextMusicConfig": [
                                                    "pageType": "MUSIC_PAGE_TYPE_ALBUM"
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ],
            "playlistItemData": ["videoId": "top_4col_1"]
        ]
    ]

    let artistTopJSON: [String: Any] = [
        "contents": [
            "items": [nbspInlinePlaysRow, fourColTopSongsRow]
        ]
    ]
    let parsed = SwiftyTubeAdapter.parseSongSearchResults(from: artistTopJSON, audioTracksOnly: false)
    #expect(parsed.count == 2)
    #expect(parsed[0].artist == "藤井風")
    #expect(parsed[0].album == nil)
    #expect(parsed[1].artist == "藤井風")
    #expect(parsed[1].artistID == "UC_artist_1")
    #expect(parsed[1].album == "LOVE ALL SERVE ALL")
    #expect(parsed[1].albumID == "MPREb_lasa")
}

@Test func parseTopSearchResultsExtractsCardHeroArtistAndPreservesNestedSongs() {
    let payload: [String: Any] = [
        "contents": [
            "tabbedSearchResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicCardShelfRenderer": [
                                                "title": ["runs": [["text": "Laufey"]]],
                                                "subtitle": ["runs": [["text": "Artist"], ["text": " • "], ["text": "1.2M monthly audience"]]],
                                                "onTap": [
                                                    "browseEndpoint": [
                                                        "browseId": "UClaufey123",
                                                        "browseEndpointContextSupportedConfigs": [
                                                            "browseEndpointContextMusicConfig": [
                                                                "pageType": "MUSIC_PAGE_TYPE_ARTIST"
                                                            ]
                                                        ]
                                                    ]
                                                ],
                                                "contents": [
                                                    makeRenderer(videoID: "trk_lover", title: "Lover Girl", artist: "Laufey", musicVideoType: "MUSIC_VIDEO_TYPE_ATV"),
                                                    makeRenderer(videoID: "trk_start", title: "From The Start", artist: "Laufey", musicVideoType: "MUSIC_VIDEO_TYPE_ATV")
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let parsed = SwiftyTubeAdapter.parseTopSearchResults(from: payload)
    #expect(parsed.featuredResult == .artist(ArtistSummary(id: "UClaufey123", name: "Laufey", subtitle: "Artist • 1.2M monthly audience")))
    let songIDs = parsed.items.compactMap { item -> String? in
        if case let .song(track) = item { return track.id }
        return nil
    }
    #expect(songIDs == ["trk_lover", "trk_start"])
}

@Test func parseCollabAndMultiColumnSongArtistsPreserveFullCredit() {
    let bulletCollabRow: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "No One Knows"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                ["text": "Song"],
                                ["text": " • "],
                                ["text": "Stephen Sanchez"],
                                ["text": " & "],
                                ["text": "Laufey"],
                                ["text": " • "],
                                ["text": "3:02"]
                            ]
                        ]
                    ]
                ]
            ],
            "playlistItemData": ["videoId": "song_collab_1"]
        ]
    ]

    let multiColumnFallbackRow: [String: Any] = [
        "musicResponsiveListItemRenderer": [
            "flexColumns": [
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": ["runs": [["text": "No One Knows (Live)"]]]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                ["text": "Song"],
                                ["text": " • "],
                                ["text": "2:55"]
                            ]
                        ]
                    ]
                ],
                [
                    "musicResponsiveListItemFlexColumnRenderer": [
                        "text": [
                            "runs": [
                                ["text": "Stephen Sanchez"],
                                ["text": " & "],
                                ["text": "Laufey"]
                            ]
                        ]
                    ]
                ]
            ],
            "playlistItemData": ["videoId": "song_collab_2"]
        ]
    ]

    let payload: [String: Any] = [
        "contents": [
            "tabbedSearchResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicShelfRenderer": [
                                                "contents": [bulletCollabRow, multiColumnFallbackRow]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let parsed = SwiftyTubeAdapter.parseSongSearchResults(from: payload, audioTracksOnly: false)
    #expect(parsed.count == 2)
    #expect(parsed[0].artist == "Stephen Sanchez & Laufey")
    #expect(parsed[0].album == nil)
    #expect(parsed[0].duration == 182)
    #expect(parsed[1].artist == "Stephen Sanchez & Laufey")
    #expect(parsed[1].duration == 175)
}

@Test func parseTopSearchCardShelfWatchSongExtractsCollabArtistAndBylineFallback() {
    let payloadWithSubtitle: [String: Any] = [
        "contents": [
            "tabbedSearchResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicCardShelfRenderer": [
                                                "title": ["runs": [["text": "No One Knows"]]],
                                                "subtitle": [
                                                    "runs": [
                                                        ["text": "Song"],
                                                        ["text": " • "],
                                                        ["text": "Stephen Sanchez"],
                                                        ["text": " & "],
                                                        ["text": "Laufey"],
                                                        ["text": " • "],
                                                        ["text": "2:58"]
                                                    ]
                                                ],
                                                "onTap": [
                                                    "watchEndpoint": ["videoId": "card_collab_1"]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let payloadWithBylineFallback: [String: Any] = [
        "contents": [
            "tabbedSearchResultsRenderer": [
                "tabs": [
                    [
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [
                                        [
                                            "musicCardShelfRenderer": [
                                                "title": ["runs": [["text": "No One Knows"]]],
                                                "subtitle": [
                                                    "runs": [
                                                        ["text": "Song"],
                                                        ["text": " • "],
                                                        ["text": "2:58"]
                                                    ]
                                                ],
                                                "shortBylineText": [
                                                    "runs": [
                                                        ["text": "Stephen Sanchez"],
                                                        ["text": " & "],
                                                        ["text": "Laufey"]
                                                    ]
                                                ],
                                                "onTap": [
                                                    "watchEndpoint": ["videoId": "card_collab_2"]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    let parsed1 = SwiftyTubeAdapter.parseTopSearchResults(from: payloadWithSubtitle)
    if case let .song(track1) = parsed1.featuredResult {
        #expect(track1.id == "card_collab_1")
        #expect(track1.title == "No One Knows")
        #expect(track1.artist == "Stephen Sanchez & Laufey")
        #expect(track1.album == nil)
        #expect(track1.duration == 178)
    } else {
        Issue.record("Expected featuredResult to be .song, got \(String(describing: parsed1.featuredResult))")
    }

    let parsed2 = SwiftyTubeAdapter.parseTopSearchResults(from: payloadWithBylineFallback)
    if case let .song(track2) = parsed2.featuredResult {
        #expect(track2.id == "card_collab_2")
        #expect(track2.title == "No One Knows")
        #expect(track2.artist == "Stephen Sanchez & Laufey")
        #expect(track2.album == nil)
        #expect(track2.duration == 178)
    } else {
        Issue.record("Expected featuredResult to be .song, got \(String(describing: parsed2.featuredResult))")
    }
}


