//
//  KanagawaTests.swift
//  KanagawaTests
//
//  Created by Natalie on 11/28/26.
//

import KanagawaAudio
import KanagawaCore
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

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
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
            try? await Task.sleep(for: .milliseconds(250))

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
            try? await Task.sleep(for: .milliseconds(350))

            let afterCenter = try XCTUnwrap(centers.last)
            let afterInner = try XCTUnwrap(inners.last)

            XCTAssertEqual(afterCenter, beforeCenter, accuracy: 0.5)
            XCTAssertEqual(afterInner, beforeInner, accuracy: 0.5)

            playback.stop()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(250))

            let stoppedCenter = try XCTUnwrap(centers.last)
            let stoppedInner = try XCTUnwrap(inners.last)

            XCTAssertEqual(stoppedCenter, beforeCenter, accuracy: 0.5)
            XCTAssertEqual(stoppedInner, beforeInner, accuracy: 0.5)
        }

        try await verifyTab(isSearchTab: false)
        try await verifyTab(isSearchTab: true)
    }
    #endif
}
