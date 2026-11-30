import Foundation
@testable import KanagawaCore
import Testing

@Test func eqPresetsHaveTenBandsInRange() {
    for preset in EQPreset.allCases {
        #expect(preset.defaultBands.count == EQConfiguration.frequencies.count)
        for gain in preset.defaultBands {
            #expect(gain >= -12 && gain <= 12)
        }
    }
}

@Test func eqConfigurationNormalizesAndRoundTrips() throws {
    let input = EQConfiguration(
        isEnabled: true,
        preset: .custom,
        bands: [-20, 4.5, 18]
    )

    #expect(input.bands.count == 10)
    #expect(input.bands[0] == -12)
    #expect(input.bands[1] == 4.5)
    #expect(input.bands[2] == 12)
    #expect(input.bands[9] == 0)

    let data = try JSONEncoder().encode(input)
    let decoded = try JSONDecoder().decode(EQConfiguration.self, from: data)
    #expect(decoded == input)
}

@Test func sessionAuthStateSignedInRequiresCookiesAndSapisid() {
    #expect(!SessionAuthState().isSignedIn)
    #expect(!SessionAuthState(cookies: ["SID": "abc"], sapisid: nil).isSignedIn)
    #expect(!SessionAuthState(cookies: [:], sapisid: "xyz").isSignedIn)
    #expect(SessionAuthState(cookies: ["SID": "abc"], sapisid: "xyz").isSignedIn)
}

@Test func authenticatedFallbackChainPrioritizesLoginClientsBeforeUnauthenticated() {
    let authed = SwiftyTubeAdapter.fallbackClientDescriptors(isAuthenticated: true)
    let guest = SwiftyTubeAdapter.fallbackClientDescriptors(isAuthenticated: false)

    #expect(authed.first?.clientName == "WEB_REMIX")
    #expect(authed.first?.loginSupported == true)

    let firstGuestIndex = authed.firstIndex { !$0.loginSupported }
    let lastLoginIndex = authed.lastIndex { $0.loginSupported }
    #expect(firstGuestIndex != nil)
    #expect(lastLoginIndex != nil)
    if let firstGuestIndex, let lastLoginIndex {
        #expect(lastLoginIndex < firstGuestIndex)
    }

    let visionIndex = authed.firstIndex { $0.clientName == "VISIONOS" }
    if let visionIndex, let lastLoginIndex {
        #expect(lastLoginIndex < visionIndex)
    }

    #expect(guest.first?.clientName == "VISIONOS")
}

@Test func librarySnapshotDefaultsAndEquality() {
    let empty = LibrarySnapshot()
    #expect(empty.likedTracks.isEmpty)
    #expect(empty.savedAlbums.isEmpty)
    #expect(empty.savedPlaylists.isEmpty)

    let track = Track(id: "t1", title: "Song", artist: "Artist")
    let album = AlbumSummary(id: "a1", title: "Album", artist: "Artist")
    let playlist = PlaylistSummary(id: "p1", title: "Playlist")
    let a = LibrarySnapshot(likedTracks: [track], savedAlbums: [album], savedPlaylists: [playlist])
    let b = LibrarySnapshot(likedTracks: [track], savedAlbums: [album], savedPlaylists: [playlist])
    #expect(a == b)
}
