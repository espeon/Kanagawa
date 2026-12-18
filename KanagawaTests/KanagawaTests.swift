//
//  KanagawaTests.swift
//  KanagawaTests
//
//  Created by Natalie on 11/28/26.
//

import KanagawaAudio
import KanagawaCore
import SwiftData
import SwiftUI
import XCTest
@testable import Kanagawa

final class KanagawaTests: XCTestCase {
    #if os(iOS)
    @MainActor
    func testTabViewBottomAccessoryDoesNotShiftScrollOrSearchLayouts() async throws {
        @MainActor
        func verifyTab(isSearchTab: Bool) async throws {
            let cache = ProgressiveRangeCache()
            let playback = PlaybackStore(pipeline: AudioPipeline(cache: cache))
            playback.stop()

            var centers: [CGFloat] = []
            var inners: [CGFloat] = []

            struct ProbeRoot: View {
                let isSearchTab: Bool
                @Environment(PlaybackStore.self) private var playbackStore
                @State private var accessoryMetrics = TabBottomAccessoryMetrics()
                @State private var selectedTab = 0
                @State private var query = ""
                @Namespace private var ns
                let record: (CGFloat, CGFloat) -> Void

                var body: some View {
                    TabView(selection: $selectedTab) {
                        if isSearchTab {
                            Tab(value: 0, role: .search) {
                                NavigationStack {
                                    List { Text("Row 1") }
                                        .overlay {
                                            ContentUnavailableView.search(text: query)
                                        }
                                        .overlay {
                                            GeometryReader { inner in
                                                Color.clear
                                                    .onAppear { record(inner.safeAreaInsets.bottom, inner.frame(in: .global).midY) }
                                                    .onChange(of: inner.safeAreaInsets.bottom) { _, b in record(b, inner.frame(in: .global).midY) }
                                                    .onChange(of: inner.frame(in: .global).midY) { _, y in record(inner.safeAreaInsets.bottom, y) }
                                            }
                                        }
                                        .contentMargins(.bottom, 64, for: .scrollContent)
                                        .stabilizeTabBottomAccessory()
                                        .searchable(text: $query, prompt: "Search")
                                }
                            }
                        } else {
                            Tab("Listen Now", systemImage: "play.circle", value: 0) {
                                NavigationStack {
                                    ZStack(alignment: .top) {
                                        ScrollView {
                                            VStack { Text("Top"); Spacer(minLength: 900); Text("Bottom") }
                                                .padding(.bottom, 100)
                                        }
                                        .overlay {
                                            GeometryReader { inner in
                                                Color.clear
                                                    .onAppear { record(inner.safeAreaInsets.bottom, inner.frame(in: .global).midY) }
                                                    .onChange(of: inner.safeAreaInsets.bottom) { _, b in record(b, inner.frame(in: .global).midY) }
                                                    .onChange(of: inner.frame(in: .global).midY) { _, y in record(inner.safeAreaInsets.bottom, y) }
                                            }
                                        }
                                    }
                                    .stabilizeTabBottomAccessory()
                                }
                            }
                        }
                    }
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory(isEnabled: playbackStore.currentTrack != nil) {
                        MiniPlayerView(namespace: ns)
                            .background {
                                TabBottomAccessoryProbe(metrics: accessoryMetrics)
                            }
                    }
                    .environment(accessoryMetrics)
                }
            }

            let windowScene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            let window = windowScene.map { UIWindow(windowScene: $0) }
                ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            if windowScene == nil {
                window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            }
            let host = UIHostingController(
                rootView: ProbeRoot(isSearchTab: isSearchTab) { b, y in
                    inners.append(b)
                    centers.append(y)
                }
                .environment(playback)
            )
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(350))

            let beforeCenter = try XCTUnwrap(centers.last)
            let beforeInner = try XCTUnwrap(inners.last)

            playback.play(
                track: Track(
                    id: "test-track",
                    title: "Test Track",
                    artist: "Test Artist",
                    duration: 180
                ),
                startRadio: false
            )
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(450))

            let afterCenter = try XCTUnwrap(centers.last)
            let afterInner = try XCTUnwrap(inners.last)

            XCTAssertEqual(afterCenter, beforeCenter, accuracy: 0.5)
            XCTAssertEqual(afterInner, beforeInner, accuracy: 0.5)

            playback.stop()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(450))

            let stoppedCenter = try XCTUnwrap(centers.last)
            let stoppedInner = try XCTUnwrap(inners.last)

            XCTAssertEqual(stoppedCenter, beforeCenter, accuracy: 0.5, "stoppedCenter(\(stoppedCenter)) != beforeCenter(\(beforeCenter)); centers=\(centers) inners=\(inners)")
            XCTAssertEqual(stoppedInner, beforeInner, accuracy: 0.5, "stoppedInner(\(stoppedInner)) != beforeInner(\(beforeInner)); centers=\(centers) inners=\(inners)")
        }

        try await verifyTab(isSearchTab: false)
        try await verifyTab(isSearchTab: true)
    }

    @MainActor
    func testAdaptiveFormFactorDistinguishesIPadFromIPhoneDuoAndCandybar() {
        // Regular candybar iPhone (portrait and short-height landscape)
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 402, height: 874), isPadIdiom: false, isDesktopOS: false),
            .compact
        )
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 956, height: 440), isPadIdiom: false, isDesktopOS: false),
            .compact
        )

        // Unfolded iPhone Duo (phone idiom, shortEdge >= 490)
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 580, height: 800), isPadIdiom: false, isDesktopOS: false),
            .duoPortrait
        )
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 800, height: 580), isPadIdiom: false, isDesktopOS: false),
            .duoLandscape
        )

        // iPad (full screen portrait/landscape and narrow Split View)
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 834, height: 1194), isPadIdiom: true, isDesktopOS: false),
            .padPortrait
        )
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 1194, height: 834), isPadIdiom: true, isDesktopOS: false),
            .padLandscape
        )
        XCTAssertEqual(
            KanagawaFormFactor.resolve(containerSize: CGSize(width: 390, height: 1024), isPadIdiom: true, isDesktopOS: false),
            .compact
        )

        let duoLandscapeMetrics = KanagawaAdaptiveMetrics(containerSize: CGSize(width: 800, height: 580), formFactor: .duoLandscape)
        let padLandscapeMetrics = KanagawaAdaptiveMetrics(containerSize: CGSize(width: 1194, height: 834), formFactor: .padLandscape)
        let compactMetrics = KanagawaAdaptiveMetrics(containerSize: CGSize(width: 402, height: 874), formFactor: .compact)

        XCTAssertTrue(duoLandscapeMetrics.usesTwoPaneAlbumSplit)
        XCTAssertFalse(padLandscapeMetrics.usesTwoPaneAlbumSplit)
        XCTAssertFalse(compactMetrics.usesTwoPaneAlbumSplit)

        XCTAssertTrue(padLandscapeMetrics.usesSideBySideAlbumHeader)
        XCTAssertTrue(padLandscapeMetrics.usesWideAlbumTrackTable)
        XCTAssertFalse(compactMetrics.usesWideAlbumTrackTable)
        XCTAssertTrue(duoLandscapeMetrics.usesAdaptiveGrid)
        XCTAssertFalse(compactMetrics.usesAdaptiveGrid)
    }

    @MainActor
    func testNowPlayingSheetRendersCleanlyAcrossIPadAndDuoSizes() async throws {
        let schema = Schema([
            SavedTrackEntity.self,
            SavedAlbumEntity.self,
            SavedPlaylistEntity.self,
            SavedArtistEntity.self,
            DislikedTrackEntity.self,
            PlayHistoryEntity.self,
            DownloadedTrackEntity.self,
            RecentlyViewedEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let cache = ProgressiveRangeCache()
        let playback = PlaybackStore(pipeline: AudioPipeline(cache: cache))
        let library = LibraryStore(modelContext: container.mainContext, backend: playback.backend)
        let downloads = DownloadStore(modelContext: container.mainContext, backend: playback.backend, cache: cache)
        let translation = LyricsTranslationStore()
        let dj = DJStore(playbackStore: playback, libraryStore: library, translationStore: translation)

        playback.play(
            track: Track(
                id: "np-test-1",
                title: "Lisztomania (Live Acoustic Session)",
                artist: "Phoenix",
                album: "Wolfgang Amadeus Phoenix",
                duration: 241
            ),
            startRadio: false
        )

        let cases: [(String, CGSize, NowPlayingMode)] = [
            ("ipad_portrait_artwork", CGSize(width: 834, height: 1194), .artwork),
            ("ipad_portrait_lyrics", CGSize(width: 834, height: 1194), .lyrics),
            ("ipad_landscape_artwork", CGSize(width: 1194, height: 834), .artwork),
            ("ipad_landscape_lyrics", CGSize(width: 1194, height: 834), .lyrics),
            ("ipad_landscape_queue", CGSize(width: 1194, height: 834), .queue),
            ("duo_portrait_artwork", CGSize(width: 580, height: 800), .artwork),
            ("duo_portrait_queue", CGSize(width: 580, height: 800), .queue),
            ("duo_landscape_artwork", CGSize(width: 800, height: 560), .artwork),
            ("duo_landscape_lyrics", CGSize(width: 800, height: 560), .lyrics),
            ("duo_landscape_queue", CGSize(width: 800, height: 560), .queue)
        ]

        for (name, size, mode) in cases {
            playback.activeNowPlayingMode = mode
            playback.isDJPagePresented = false
            let root = NowPlayingSheet()
                .environment(playback)
                .environment(library)
                .environment(downloads)
                .environment(translation)
                .environment(dj)
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()

            let host = UIHostingController(rootView: root)
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(150))

            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { _ in
                host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            XCTAssertGreaterThan(img.pngData()?.count ?? 0, 0, "Expected non-empty render for \(name)")
            XCTAssertEqual(host.view.bounds.size.width, size.width, accuracy: 1)
            XCTAssertEqual(host.view.bounds.size.height, size.height, accuracy: 1)
        }

        // Verify 2-column DJ stage inside NowPlayingSheet for landscape Duo & iPad sizes
        for (name, size) in [
            ("ipad_landscape_dj", CGSize(width: 1194, height: 834)),
            ("duo_landscape_dj", CGSize(width: 800, height: 560))
        ] {
            let djPlayback = PlaybackStore(pipeline: AudioPipeline(cache: ProgressiveRangeCache()))
            let djInstance = DJStore(playbackStore: djPlayback, libraryStore: library, translationStore: translation)
            djPlayback.play(
                track: Track(
                    id: "np-test-dj",
                    title: "Lisztomania (Live Acoustic Session)",
                    artist: "Phoenix",
                    album: "Wolfgang Amadeus Phoenix",
                    duration: 241
                ),
                startRadio: false
            )
            djPlayback.isDJPagePresented = true

            let root = NowPlayingSheet()
                .environment(djPlayback)
                .environment(library)
                .environment(downloads)
                .environment(translation)
                .environment(djInstance)
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()

            let host = UIHostingController(rootView: root)
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(150))

            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { _ in
                host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            XCTAssertGreaterThan(img.pngData()?.count ?? 0, 0, "Expected non-empty render for \(name)")
            XCTAssertEqual(host.view.bounds.size.width, size.width, accuracy: 1)
            XCTAssertEqual(host.view.bounds.size.height, size.height, accuracy: 1)
            djPlayback.stop()
        }
        playback.stop()
    }
    #endif

    func testHingePostureResolvesTabletopVsFlatAcrossAngles() {
        XCTAssertEqual(KanagawaHingePosture.resolve(isPartiallyOpen: false, angleDegrees: 95), .flat)
        XCTAssertEqual(KanagawaHingePosture.resolve(isPartiallyOpen: true, angleDegrees: 175), .flat)
        XCTAssertEqual(KanagawaHingePosture.resolve(isPartiallyOpen: true, angleDegrees: 20), .flat)

        let tabletop = KanagawaHingePosture.resolve(isPartiallyOpen: true, angleDegrees: 105)
        XCTAssertTrue(tabletop.isTabletop)
        XCTAssertEqual(tabletop, .tabletop(angleDegrees: 105))
    }

    @MainActor
    func testDJReferenceAudioPathSurvivesContainerRotation() throws {
        let fm = FileManager.default
        let djDir = DJStore.djSupportDirectoryURL()
        try fm.createDirectory(at: djDir, withIntermediateDirectories: true)

        let fileName = "test-ref-\(UUID().uuidString).wav"
        let realURL = djDir.appendingPathComponent(fileName)
        try Data("RIFF".utf8).write(to: realURL, options: .atomic)
        defer { try? fm.removeItem(at: realURL) }

        XCTAssertEqual(DJStore.resolveReferenceAudioPath(fileName), realURL.path)

        let staleAbsolute = "/var/mobile/Containers/Data/Application/OLD-UUID-1234/Library/Application Support/Kanagawa/DJ/\(fileName)"
        XCTAssertEqual(DJStore.resolveReferenceAudioPath(staleAbsolute), realURL.path)
        XCTAssertNil(DJStore.resolveReferenceAudioPath("missing-\(UUID().uuidString).wav"))
    }
}
