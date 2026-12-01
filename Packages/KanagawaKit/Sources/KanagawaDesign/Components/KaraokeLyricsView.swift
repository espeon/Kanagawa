import KanagawaCore
import SwiftUI

public struct KaraokeLyricsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private let lines: [LyricLine]
    private let currentTime: TimeInterval
    private let isPlaying: Bool
    private let fontScale: Double
    private let fadeOutPlayedLines: Bool
    private let onTapLine: (LyricLine) -> Void

    @State private var anchorTime: TimeInterval = 0
    @State private var anchorDate = Date()
    @State private var isUserScrolling = false
    @State private var resumeScrollTask: Task<Void, Never>?
    @State private var selectionTrigger = 0

    private static let scrollAnchor = UnitPoint(x: 0.5, y: 0.30)

    public init(
        lines: [LyricLine],
        currentTime: TimeInterval,
        isPlaying: Bool,
        fontScale: Double = 1.0,
        fadeOutPlayedLines: Bool = false,
        onTapLine: @escaping (LyricLine) -> Void
    ) {
        self.lines = lines
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.fontScale = fontScale
        self.fadeOutPlayedLines = fadeOutPlayedLines
        self.onTapLine = onTapLine
    }

    private var hasWordTiming: Bool {
        lines.contains { !$0.words.isEmpty }
    }

    public var body: some View {
        if lines.isEmpty {
            ContentUnavailableView(
                "No Synced Lyrics",
                systemImage: "quote.bubble",
                description: Text("Synced lyrics will populate here when available.")
            )
            .foregroundStyle(colorScheme == .light ? .black : .white)
        } else {
            GeometryReader { geometry in
                let baseWidthMultiplier = min(max(Double(geometry.size.width / 350.0), 0.92), 1.35)
                let maxByWidth = max(0.95, Double(geometry.size.width) / 360.0)
                let effectiveMultiplier = fontScale == 1.0
                    ? baseWidthMultiplier
                    : min(min(max(fontScale, 0.85), 1.85) * 1.18, maxByWidth)
                let topPadding = fontScale == 1.0 ? 64.0 : max(72.0, geometry.size.height * 0.22)
                let needsHighFreqTicks = isPlaying && !reduceMotion && hasWordTiming

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsHighFreqTicks)) { context in
                    let displayTime = interpolatedTime(at: context.date, highFreq: needsHighFreqTicks)
                    let activeIndex = activeLineIndex(for: displayTime)

                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 28 * fontScale) {
                                Spacer().frame(height: topPadding)

                                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                    let isActive = (index == activeIndex)
                                    let distance = index - activeIndex
                                    let activation = activationProgress(for: index, activeIndex: activeIndex, at: displayTime)

                                    SyncedLyricRow(
                                        line: line,
                                        isActive: isActive,
                                        activationProgress: activation,
                                        distanceFromActive: distance,
                                        displayTime: displayTime,
                                        widthMultiplier: effectiveMultiplier,
                                        isUserScrolling: isUserScrolling,
                                        fadeOutPlayedLines: fadeOutPlayedLines,
                                        reduceMotion: reduceMotion,
                                        reduceTransparency: reduceTransparency
                                    )
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectionTrigger += 1
                                        isUserScrolling = false
                                        resumeScrollTask?.cancel()
                                        onTapLine(line)
                                    }
                                }

                                Spacer().frame(height: max(180, geometry.size.height * 0.45))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .mask(edgeFadeMask)
                        .onScrollPhaseChange { _, newPhase in
                            handleScrollPhaseChange(newPhase, proxy: proxy, activeIndex: activeIndex)
                        }
                        .onChange(of: activeIndex) { _, newIndex in
                            guard !isUserScrolling, lines.indices.contains(newIndex) else { return }
                            scrollToLine(lines[newIndex].id, proxy: proxy)
                        }
                        .onAppear {
                            if lines.indices.contains(activeIndex) {
                                proxy.scrollTo(lines[activeIndex].id, anchor: Self.scrollAnchor)
                            }
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: selectionTrigger)
            .onAppear {
                anchorTime = currentTime
                anchorDate = Date()
            }
            .onChange(of: currentTime) { _, newTime in
                anchorTime = newTime
                anchorDate = Date()
            }
            .onChange(of: isPlaying) {
                anchorTime = currentTime
                anchorDate = Date()
            }
        }
    }

    private func activeLineIndex(for time: TimeInterval) -> Int {
        lines.lastIndex { $0.startTime <= time } ?? 0
    }

    /// Quadratic ease-in priming 1.5s before the next line activates (matches muse SyncedLyricsView).
    private func activationProgress(for index: Int, activeIndex: Int, at time: TimeInterval) -> Double {
        if index == activeIndex { return 1.0 }
        guard index == activeIndex + 1, lines.indices.contains(index) else { return 0.0 }
        let timeUntilActive = lines[index].startTime - time
        let primeWindow = 1.5
        guard timeUntilActive > 0, timeUntilActive <= primeWindow else { return 0.0 }
        let linear = 1.0 - (timeUntilActive / primeWindow)
        return 0.6 * linear * linear
    }

    private func interpolatedTime(at date: Date, highFreq: Bool) -> TimeInterval {
        guard highFreq else { return currentTime }
        let delta = max(0, min(date.timeIntervalSince(anchorDate), 0.45))
        return anchorTime + delta
    }

    private func scrollToLine(_ id: String, proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(id, anchor: Self.scrollAnchor)
        } else {
            withAnimation(KanagawaSprings.state) {
                proxy.scrollTo(id, anchor: Self.scrollAnchor)
            }
        }
    }

    private func handleScrollPhaseChange(
        _ phase: ScrollPhase,
        proxy: ScrollViewProxy,
        activeIndex: Int
    ) {
        switch phase {
        case .tracking, .interacting, .decelerating:
            resumeScrollTask?.cancel()
            isUserScrolling = true
        case .idle, .animating:
            resumeScrollTask?.cancel()
            resumeScrollTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                isUserScrolling = false
                if lines.indices.contains(activeIndex) {
                    scrollToLine(lines[activeIndex].id, proxy: proxy)
                }
            }
        @unknown default:
            break
        }
    }

    private var edgeFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.clear, .black.opacity(0.25), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 84)
            Color.black
            LinearGradient(
                colors: [.black, .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 72)
        }
    }
}

private struct SyncedLyricRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let line: LyricLine
    let isActive: Bool
    let activationProgress: Double
    let distanceFromActive: Int
    let displayTime: TimeInterval
    let widthMultiplier: Double
    let isUserScrolling: Bool
    let fadeOutPlayedLines: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    private var normalizedDistance: Double {
        Double(abs(distanceFromActive))
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private var lineOpacity: Double {
        if isActive { return 1.0 }
        if isUserScrolling { return 0.78 }
        if fadeOutPlayedLines, distanceFromActive < 0 {
            return distanceFromActive == -1 ? 0.16 : 0.0
        }
        let inactive = max(0.24, exp(-normalizedDistance * 0.38))
        return lerp(inactive, 1.0, activationProgress)
    }

    private var lineScale: Double {
        if reduceMotion { return 1.0 }
        let inactive = max(0.92, 1.0 - normalizedDistance * 0.02)
        return lerp(inactive, 1.0, activationProgress)
    }

    private var lineBlur: Double {
        if isActive || reduceTransparency || isUserScrolling { return 0.0 }
        if fadeOutPlayedLines, distanceFromActive < 0 {
            return distanceFromActive == -1 ? 1.4 : 2.6
        }
        let inactive: Double
        if normalizedDistance <= 1.0 {
            inactive = 0.25
        } else if normalizedDistance <= 2.0 {
            inactive = 1.0
        } else {
            inactive = min(1.0 + (normalizedDistance - 2.0) * 0.75, 2.6)
        }
        return lerp(inactive, 0.0, activationProgress)
    }

    private var yOffset: Double {
        if isActive || reduceMotion { return 0.0 }
        let direction = distanceFromActive > 0 ? 1.0 : -1.0
        let inactive = direction * min(normalizedDistance * 2.0, 8.0)
        return lerp(inactive, 0.0, activationProgress)
    }

    private var isInstrumentalBreak: Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "♪"
    }

    var body: some View {
        Group {
            if isInstrumentalBreak {
                instrumentalDots
            } else if !line.words.isEmpty {
                syllabicLine
            } else {
                Text(line.text)
                    .font(.system(size: 36 * widthMultiplier, weight: .bold))
                    .tracking(-0.5)
                    .lineSpacing(5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(ink)
        .opacity(lineOpacity)
        .scaleEffect(lineScale, anchor: .leading)
        .blur(radius: lineBlur)
        .offset(y: yOffset)
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: isActive)
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: isUserScrolling)
    }

    private var instrumentalDots: some View {
        HStack(spacing: isActive ? 14 : 10) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(ink)
                    .frame(width: isActive ? 14 : 10, height: isActive ? 14 : 10)
                    .scaleEffect(isActive ? 1.0 : 0.72)
                    .animation(
                        reduceMotion
                            ? nil
                            : KanagawaSprings.momentum.delay(Double(idx) * 0.05),
                        value: isActive
                    )
            }
            Spacer()
        }
        .padding(.vertical, 10)
    }

    private var syllabicLine: some View {
        let wordGroups = groupWordsForWrapping(line.words)

        return LyricsWrapLayout(horizontalSpacing: 0, lineSpacing: 6) {
            ForEach(Array(wordGroups.enumerated()), id: \.offset) { _, group in
                HStack(spacing: 0) {
                    ForEach(group) { word in
                        syllabicWordView(word)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func syllabicWordView(_ word: LyricWord) -> some View {
        let segmentDuration = max(0.01, word.endTime - word.startTime)
        let isLongSegment = segmentDuration >= 5.0
        let isSegmentActive = isActive && displayTime >= word.startTime && displayTime < word.endTime
        let progress: Double = if !isActive {
            0.0
        } else if displayTime >= word.endTime {
            1.0
        } else if isSegmentActive {
            min(max((displayTime - word.startTime) / segmentDuration, 0.0), 1.0)
        } else {
            0.0
        }

        if isActive {
            Text(word.text)
                .font(.system(size: 36 * widthMultiplier, weight: .bold))
                .tracking(-0.5)
                .fixedSize()
                .visualEffect { content, proxy in
                    let edgeWidth = 20.0 / max(Double(proxy.size.width), 1.0)
                    let gradientWidth = edgeWidth * 2.0
                    let sweep = progress * (1.0 + 2.0 * gradientWidth) - gradientWidth

                    let waveAmp: CGFloat = (isLongSegment && isSegmentActive && !reduceMotion)
                        ? CGFloat(4.0 * (0.5 - abs(progress - 0.5)))
                        : 0.0

                    return content
                        .colorEffect(
                            KanagawaShaders.karaokeSweep(
                                size: proxy.size,
                                sweep: sweep,
                                edgeWidthPixels: 20
                            )
                        )
                        .distortionEffect(
                            KanagawaShaders.karaokeWave(
                                size: proxy.size,
                                sweepProgress: progress,
                                waveAmplitude: waveAmp
                            ),
                            maxSampleOffset: CGSize(width: 0, height: 8)
                        )
                }
        } else {
            Text(word.text)
                .font(.system(size: 36 * widthMultiplier, weight: .bold))
                .tracking(-0.5)
                .fixedSize()
        }
    }

    private func groupWordsForWrapping(_ words: [LyricWord]) -> [[LyricWord]] {
        var groups: [[LyricWord]] = []
        var current: [LyricWord] = []

        for word in words {
            current.append(word)
            if word.text.hasSuffix(" ") || endsWithCJKOrKanaOrHangul(word.text) {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            groups.append(current)
        }
        return groups
    }

    private func endsWithCJKOrKanaOrHangul(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.last else { return false }
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }
}

private struct LyricsWrapLayout: Layout {
    let horizontalSpacing: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                measuredWidth = max(measuredWidth, x)
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }

        measuredWidth = max(measuredWidth, x)
        let totalHeight = y + lineHeight
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : measuredWidth,
            height: totalHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
