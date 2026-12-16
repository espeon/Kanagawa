import KanagawaCore
import KanagawaDesign
import SwiftUI

struct DesignStorybookView: View {
    @Environment(PlaybackStore.self) private var playbackStore

    private enum DJBackdropPreviewStyle: String, CaseIterable, Identifiable {
        case dreamyTrack
        case prismGrid
        case sunsetWash

        var id: String { rawValue }
        var label: String {
            switch self {
            case .dreamyTrack: "Track Art"
            case .prismGrid: "Prism"
            case .sunsetWash: "Sunset"
            }
        }
    }

    @State private var djMode: KanagawaDJMarkMode = .speaking
    @State private var djAudioLevel: Double = 0.62
    @State private var djMarkSize: Double = 84
    @State private var djRingActive = true
    @State private var djShadersEnabled = true
    @State private var djRingSharpness: Double = 0.6
    @State private var shockwaveEnabled = true
    @State private var simulateSpeech = false
    @State private var backdropStyle: DJBackdropPreviewStyle = .dreamyTrack

    @State private var scrubberPosition: TimeInterval = 74
    @State private var scrubberPlaying = true
    @State private var scrubberStyle: ScrubberStyle = .squiggly
    @State private var showStoryRomanization = true
    @State private var showStoryTranslation = true
    @State private var simulateKaraoke = true

    @State private var speechSimStart = Date()
    @State private var karaokeStart = Date()
    @State private var storybookTrackColor: Color = .white

    var body: some View {
        Form {
            Section("DJ Phase Ring & Shaders") {
                djPreviewStage
                    .listRowInsets(EdgeInsets())

                Picker("Mode", selection: $djMode) {
                    Text("Silent").tag(KanagawaDJMarkMode.silent)
                    Text("Thinking").tag(KanagawaDJMarkMode.thinking)
                    Text("Speaking").tag(KanagawaDJMarkMode.speaking)
                }
                .pickerStyle(.segmented)

                Picker("Backdrop", selection: $backdropStyle) {
                    ForEach(DJBackdropPreviewStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                if djMode == .speaking {
                    Toggle("Simulate Speech Envelope", isOn: $simulateSpeech)
                    if !simulateSpeech {
                        LabeledContent("Audio Level") {
                            Slider(value: $djAudioLevel, in: 0...1)
                                .frame(maxWidth: 200)
                        }
                    }
                }

                LabeledContent("Ring Size (\(Int(djMarkSize.rounded()))pt)") {
                    Slider(value: $djMarkSize, in: 32...120, step: 2)
                        .frame(maxWidth: 200)
                }

                LabeledContent("Sharpness (\(Int((djRingSharpness * 100).rounded()))%)") {
                    Slider(value: $djRingSharpness, in: 0...1, step: 0.05)
                        .frame(maxWidth: 200)
                }

                Toggle("Active State", isOn: $djRingActive)
                Toggle("Metal Ring Dispersion", isOn: $djShadersEnabled)
                Toggle("Backdrop Acoustic Shockwave", isOn: $shockwaveEnabled)
            }

            Section("Playback Chrome") {
                VStack(alignment: .leading, spacing: 14) {
                    TactileScrubber(
                        position: scrubberPosition,
                        duration: 214,
                        isPlaying: scrubberPlaying,
                        style: scrubberStyle,
                        onSeek: { newPos in
                            scrubberPosition = newPos
                        },
                        onLongPressElapsed: {
                            scrubberStyle = scrubberStyle == .apple ? .squiggly : .apple
                        }
                    )

                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            NowPlayingBarsIndicator(isPlaying: scrubberPlaying)
                            Text(scrubberPlaying ? "Playing" : "Paused")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            scrubberPlaying.toggle()
                        } label: {
                            Label(scrubberPlaying ? "Pause" : "Play", systemImage: scrubberPlaying ? "pause.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.quaternary, in: .capsule)
                        }
                        .buttonStyle(.tactile)
                    }

                    MarqueeText(
                        "Kanagawa Shader Marquee — Long Track Title Overflow Stress Test (feat. Metal Modulo Wrap)",
                        font: .subheadline.weight(.semibold)
                    )
                }
                .padding(.vertical, 6)

                Picker("Scrubber Style", selection: $scrubberStyle) {
                    Text("Apple").tag(ScrubberStyle.apple)
                    Text("Squiggly (M3)").tag(ScrubberStyle.squiggly)
                }
            }

            Section("Karaoke & CJK Lyrics") {
                syncedLyricsPreview
                    .frame(height: 190)
                    .listRowInsets(EdgeInsets())

                Toggle("Simulate Karaoke Playback", isOn: $simulateKaraoke)
                Toggle("Show CJK Romanization", isOn: $showStoryRomanization)
                Toggle("Show Translation", isOn: $showStoryTranslation)

                PlainLyricsView(
                    plainText: "Waiting for you\n在這座城市裡等著你\n君が好きだよ Baby",
                    romanizations: showStoryRomanization
                        ? [
                            "1": "zài zhè zuò chéng shì lǐ děng zhe nǐ",
                            "2": "kimi ga suki da yo Baby"
                        ]
                        : [:],
                    translations: showStoryTranslation
                        ? [
                            "1": "Waiting for you in this city",
                            "2": "I like you, baby"
                        ]
                        : [:],
                    originalFont: .headline.weight(.bold),
                    originalLineSpacing: 6,
                    originalColor: .primary,
                    romanizationFont: .subheadline.weight(.medium),
                    romanizationColor: .secondary.opacity(0.85),
                    translationFont: .callout.weight(.medium),
                    translationColor: .secondary,
                    translationLineSpacing: 4,
                    stanzaSpacing: 10,
                    lineStackSpacing: 10
                )
                .padding(.vertical, 6)
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Design Storybook")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private var djPreviewStage: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { context in
            let elapsed = context.date.timeIntervalSince(speechSimStart)
            let liveLevel: Double = if djMode == .speaking && simulateSpeech {
                min(1.0, max(0.05, 0.45 + 0.35 * sin(elapsed * 5.2) + 0.20 * sin(elapsed * 13.7)))
            } else {
                djAudioLevel
            }
            let shockwaveIntensity: Double = switch djMode {
            case .speaking:
                min(1.0, 0.28 + liveLevel * 0.72)
            case .thinking:
                0.35
            case .silent:
                djRingActive ? 0.14 : 0.08
            }

            GeometryReader { proxy in
                let center = CGPoint(x: proxy.size.width * 0.5, y: proxy.size.height * 0.5)
                let radius = CGFloat(djMarkSize * 0.5)

                ZStack {
                    djBackdropCanvas(
                        size: proxy.size,
                        elapsed: elapsed,
                        ringCenter: center,
                        ringRadius: radius,
                        shockwaveIntensity: shockwaveIntensity
                    )

                    KanagawaDJMark(
                        mode: djMode,
                        audioLevel: liveLevel,
                        color: previewRingColor,
                        size: CGFloat(djMarkSize),
                        isActive: djRingActive,
                        shaderEnabled: djShadersEnabled,
                        sharpness: djRingSharpness
                    )
                }
            }
        }
        .frame(height: 230)
        .clipped()
        .task(id: playbackStore.currentTrack?.artworkURL) {
            guard let url = playbackStore.currentTrack?.artworkURL,
                  let extracted = await ArtworkColorExtractor.shared.prominentColor(for: url) else {
                storybookTrackColor = Color(red: 0.48, green: 0.62, blue: 0.96)
                return
            }
            storybookTrackColor = extracted.color
        }
    }

    private var previewRingColor: Color {
        switch backdropStyle {
        case .dreamyTrack:
            storybookTrackColor
        case .prismGrid:
            Color(red: 0.56, green: 0.44, blue: 0.95)
        case .sunsetWash:
            Color(red: 0.96, green: 0.46, blue: 0.34)
        }
    }

    @ViewBuilder
    private func djBackdropCanvas(
        size: CGSize,
        elapsed: TimeInterval,
        ringCenter: CGPoint,
        ringRadius: CGFloat,
        shockwaveIntensity: Double
    ) -> some View {
        switch backdropStyle {
        case .dreamyTrack:
            DreamyBackdrop(
                artworkURL: playbackStore.currentTrack?.artworkURL,
                isActive: true,
                shockwave: shockwaveEnabled
                    ? DJBackdropShockwave(
                        stageCenter: ringCenter,
                        ringRadius: ringRadius,
                        intensity: shockwaveIntensity
                    )
                    : nil
            )
            .frame(width: size.width, height: size.height)

        case .prismGrid:
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.12, green: 0.16, blue: 0.38),
                        Color(red: 0.42, green: 0.14, blue: 0.48),
                        Color(red: 0.09, green: 0.34, blue: 0.42)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                HStack(spacing: 14) {
                    ForEach(0..<10, id: \.self) { idx in
                        Capsule()
                            .fill(Color.white.opacity(idx.isMultiple(of: 2) ? 0.18 : 0.07))
                            .frame(width: 14, height: size.height * 1.3)
                            .rotationEffect(.degrees(18))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .djArtworkShockwave(
                isEnabled: shockwaveEnabled,
                ringCenter: ringCenter,
                ringRadius: ringRadius,
                time: elapsed,
                intensity: shockwaveIntensity
            )

        case .sunsetWash:
            LinearGradient(
                colors: [
                    Color(red: 0.85, green: 0.33, blue: 0.24),
                    Color(red: 0.56, green: 0.18, blue: 0.44),
                    Color(red: 0.12, green: 0.14, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay {
                Circle()
                    .fill(Color(red: 1.0, green: 0.72, blue: 0.32).opacity(0.45))
                    .frame(width: 140, height: 140)
                    .blur(radius: 26)
                    .offset(x: -55, y: -25)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .djArtworkShockwave(
                isEnabled: shockwaveEnabled,
                ringCenter: ringCenter,
                ringRadius: ringRadius,
                time: elapsed,
                intensity: shockwaveIntensity
            )
        }
    }

    private var syncedLyricsPreview: some View {
        let sampleLines: [LyricLine] = [
            LyricLine(
                id: "s0",
                startTime: 0.0,
                endTime: 3.5,
                text: "Waiting for you 在這座城市裡",
                words: []
            ),
            LyricLine(
                id: "s1",
                startTime: 3.5,
                endTime: 7.5,
                text: "世界でいちばんおひめさま",
                words: [
                    LyricWord(id: "w0", startTime: 3.5, endTime: 4.8, text: "世界で"),
                    LyricWord(id: "w1", startTime: 4.8, endTime: 6.0, text: "いちばん"),
                    LyricWord(id: "w2", startTime: 6.0, endTime: 7.5, text: "おひめさま")
                ]
            ),
            LyricLine(
                id: "s2",
                startTime: 7.5,
                endTime: 11.0,
                text: "사랑해 오늘 밤",
                words: []
            )
        ]

        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !simulateKaraoke)) { context in
            let loopTime = simulateKaraoke
                ? context.date.timeIntervalSince(karaokeStart).truncatingRemainder(dividingBy: 11.0)
                : 4.9

            ZStack {
                Color(white: 0.09)
                KaraokeLyricsView(
                    lines: sampleLines,
                    currentTime: loopTime,
                    isPlaying: simulateKaraoke,
                    fontScale: 0.85,
                    fadeOutPlayedLines: false,
                    romanizations: showStoryRomanization
                        ? [
                            "s0": "Waiting for you zài zhè zuò chéng shì lǐ",
                            "s1": "sekai de ichiban o hime sama",
                            "s2": "salanghae oneul bam"
                        ]
                        : [:],
                    translations: showStoryTranslation
                        ? [
                            "s0": "Waiting for you in this city",
                            "s1": "Number one princess in the world",
                            "s2": "Love you tonight"
                        ]
                        : [:],
                    onTapLine: { _ in }
                )
            }
            .environment(\.colorScheme, .dark)
        }
    }
}
