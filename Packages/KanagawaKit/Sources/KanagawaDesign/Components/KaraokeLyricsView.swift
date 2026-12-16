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
    private let attributionText: String?
    private let romanizations: [String: String]
    private let translations: [String: String]
    private let onTapLine: (LyricLine) -> Void

    @State private var anchorTime: TimeInterval = 0
    @State private var anchorDate = Date()
    @State private var activeIndices: Set<Int> = []
    @State private var primaryIndex: Int = 0
    @State private var isUserScrolling = false
    @State private var resumeScrollTask: Task<Void, Never>?
    @State private var nextBoundaryTask: Task<Void, Never>?
    @State private var selectionTrigger = 0

    private static let scrollAnchor = UnitPoint(x: 0.5, y: 0.30)
    private static let lyricScrollAnimation: Animation = .spring(duration: 0.62, bounce: 0.0)

    public init(
        lines: [LyricLine],
        currentTime: TimeInterval,
        isPlaying: Bool,
        fontScale: Double = 1.0,
        fadeOutPlayedLines: Bool = false,
        attributionText: String? = nil,
        romanizations: [String: String] = [:],
        translations: [String: String] = [:],
        onTapLine: @escaping (LyricLine) -> Void
    ) {
        self.lines = lines
        self.currentTime = currentTime
        self.isPlaying = isPlaying
        self.fontScale = fontScale
        self.fadeOutPlayedLines = fadeOutPlayedLines
        self.attributionText = attributionText
        self.romanizations = romanizations
        self.translations = translations
        self.onTapLine = onTapLine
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

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        let bottomPadding = max(180, geometry.size.height * 0.45)

                        Group {
                            if lines.count <= 250 {
                                VStack(alignment: .leading, spacing: 0) {
                                    lyricRows(
                                        topPadding: topPadding,
                                        bottomPadding: bottomPadding,
                                        widthMultiplier: effectiveMultiplier,
                                        proxy: proxy
                                    )
                                }
                            } else {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    lyricRows(
                                        topPadding: topPadding,
                                        bottomPadding: bottomPadding,
                                        widthMultiplier: effectiveMultiplier,
                                        proxy: proxy
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .mask(edgeFadeMask)
                    .onScrollPhaseChange { _, newPhase in
                        handleScrollPhaseChange(newPhase, proxy: proxy)
                    }
                    .onChange(of: primaryIndex) { _, newIndex in
                        guard !isUserScrolling, lines.indices.contains(newIndex) else { return }
                        scrollToLine(lines[newIndex].id, proxy: proxy)
                    }
                    .onAppear {
                        syncAnchorAndSchedule(time: currentTime, allowBackwardSnap: true)
                        if lines.indices.contains(primaryIndex) {
                            proxy.scrollTo(lines[primaryIndex].id, anchor: Self.scrollAnchor)
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: selectionTrigger)
            .onDisappear {
                nextBoundaryTask?.cancel()
                resumeScrollTask?.cancel()
            }
            .onChange(of: currentTime) { _, newTime in
                syncAnchorAndSchedule(time: newTime, allowBackwardSnap: false)
            }
            .onChange(of: isPlaying) {
                syncAnchorAndSchedule(time: currentTime, allowBackwardSnap: !isPlaying)
            }
            .onChange(of: lines) {
                syncAnchorAndSchedule(time: currentTime, allowBackwardSnap: true)
            }
        }
    }

    @ViewBuilder
    private func lyricRows(
        topPadding: Double,
        bottomPadding: Double,
        widthMultiplier: Double,
        proxy: ScrollViewProxy
    ) -> some View {
        Spacer().frame(height: topPadding)

        ForEach(lines.indices, id: \.self) { index in
            let line = lines[index]
            let isActive = activeIndices.contains(index)
            let clampedDistance = min(max(index - primaryIndex, -2), 4)
            let tightFollow = line.isBackground && index > 0 && !lines[index - 1].isBackground

            SyncedLyricRow(
                line: line,
                romanizedText: romanizations[line.id],
                translatedText: translations[line.id],
                isActive: isActive,
                distanceFromActive: clampedDistance,
                widthMultiplier: widthMultiplier,
                isUserScrolling: isUserScrolling,
                fadeOutPlayedLines: fadeOutPlayedLines,
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency,
                anchorTime: anchorTime,
                anchorDate: anchorDate,
                isPlaying: isPlaying
            )
            .equatable()
            .padding(.top, index == 0 ? 0 : (tightFollow ? 10 * fontScale : 26 * fontScale))
            .id(line.id)
            .contentShape(Rectangle())
            .onTapGesture {
                selectionTrigger += 1
                isUserScrolling = false
                resumeScrollTask?.cancel()
                activeIndices = [index]
                primaryIndex = index
                scrollToLine(line.id, proxy: proxy)
                onTapLine(line)
            }
        }

        if let attributionText, !attributionText.isEmpty {
            Text(attributionText)
                .font(.system(size: 12 * fontScale, weight: .regular))
                .foregroundStyle((colorScheme == .light ? Color.black : Color.white).opacity(0.45))
                .padding(.top, 36 * fontScale)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        Spacer().frame(height: bottomPadding)
    }

    private func lastStartedIndex(for time: TimeInterval) -> Int {
        guard !lines.isEmpty else { return 0 }
        var low = 0
        var high = lines.count - 1
        var result = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    private func activeLineIndices(for time: TimeInterval) -> Set<Int> {
        guard !lines.isEmpty else { return [] }
        let upper = lastStartedIndex(for: time)
        var result: Set<Int> = []

        for index in 0...upper {
            let line = lines[index]
            guard line.startTime <= time else { break }

            if line.endTime > line.startTime {
                if time < line.endTime {
                    result.insert(index)
                }
            } else {
                let nextStart = lines.indices.contains(index + 1) ? lines[index + 1].startTime : .infinity
                if time < nextStart {
                    result.insert(index)
                }
            }
        }
        return result
    }

    private func primaryFocusIndex(for time: TimeInterval, active: Set<Int>) -> Int {
        if let latestLead = active.filter({ !lines[$0].isBackground }).max() {
            return latestLead
        }
        if let latestActive = active.max() {
            return latestActive
        }
        return lastStartedIndex(for: time)
    }

    private func syncAnchorAndSchedule(time: TimeInterval, allowBackwardSnap: Bool) {
        anchorTime = time
        anchorDate = Date()

        let isRecentForwardAdvance = !allowBackwardSnap
            && isPlaying
            && lines.indices.contains(primaryIndex)
            && time < lines[primaryIndex].startTime
            && (lines[primaryIndex].startTime - time) <= 0.45

        if !isRecentForwardAdvance {
            let computedActive = activeLineIndices(for: time)
            activeIndices = computedActive
            primaryIndex = primaryFocusIndex(for: time, active: computedActive)
        }

        scheduleNextBoundary()
    }

    private func nextBoundaryTime(after time: TimeInterval) -> TimeInterval? {
        var nextTime: TimeInterval?

        for index in activeIndices where lines.indices.contains(index) {
            let endTime = lines[index].endTime
            if endTime > time {
                nextTime = min(nextTime ?? endTime, endTime)
            }
        }

        var low = 0
        var high = lines.count - 1
        var firstStartIndex: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime > time {
                firstStartIndex = mid
                high = mid - 1
            } else {
                low = mid + 1
            }
        }

        if let firstStartIndex {
            let startTime = lines[firstStartIndex].startTime
            nextTime = min(nextTime ?? startTime, startTime)
        }

        return nextTime
    }

    private func scheduleNextBoundary() {
        nextBoundaryTask?.cancel()
        nextBoundaryTask = nil

        guard isPlaying, !lines.isEmpty else { return }

        let nowTime = anchorTime + max(0, Date().timeIntervalSince(anchorDate))
        guard let targetTime = nextBoundaryTime(after: nowTime) else { return }

        let delay = max(0.01, targetTime - nowTime)
        nextBoundaryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, isPlaying else { return }
            let wokenTime = anchorTime + max(0, Date().timeIntervalSince(anchorDate))
            let updatedActive = activeLineIndices(for: wokenTime)
            activeIndices = updatedActive
            primaryIndex = primaryFocusIndex(for: wokenTime, active: updatedActive)
            scheduleNextBoundary()
        }
    }

    private func scrollToLine(_ id: String, proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(id, anchor: Self.scrollAnchor)
        } else {
            withAnimation(Self.lyricScrollAnimation) {
                proxy.scrollTo(id, anchor: Self.scrollAnchor)
            }
        }
    }

    private func handleScrollPhaseChange(
        _ phase: ScrollPhase,
        proxy: ScrollViewProxy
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
                if lines.indices.contains(primaryIndex) {
                    scrollToLine(lines[primaryIndex].id, proxy: proxy)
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

private struct SyncedLyricRow: View, Equatable {
    @Environment(\.colorScheme) private var colorScheme

    let line: LyricLine
    let romanizedText: String?
    let translatedText: String?
    let isActive: Bool
    let distanceFromActive: Int
    let widthMultiplier: Double
    let isUserScrolling: Bool
    let fadeOutPlayedLines: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let anchorTime: TimeInterval
    let anchorDate: Date
    let isPlaying: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.line.id == rhs.line.id,
              lhs.line.text == rhs.line.text,
              lhs.line.words == rhs.line.words,
              lhs.line.alignment == rhs.line.alignment,
              lhs.line.isBackground == rhs.line.isBackground,
              lhs.romanizedText == rhs.romanizedText,
              lhs.translatedText == rhs.translatedText,
              lhs.isActive == rhs.isActive,
              lhs.distanceFromActive == rhs.distanceFromActive,
              lhs.widthMultiplier == rhs.widthMultiplier,
              lhs.isUserScrolling == rhs.isUserScrolling,
              lhs.fadeOutPlayedLines == rhs.fadeOutPlayedLines,
              lhs.reduceMotion == rhs.reduceMotion,
              lhs.reduceTransparency == rhs.reduceTransparency else {
            return false
        }
        if lhs.isActive && !lhs.line.words.isEmpty {
            return lhs.anchorTime == rhs.anchorTime
                && lhs.anchorDate == rhs.anchorDate
                && lhs.isPlaying == rhs.isPlaying
        }
        return true
    }

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    private var normalizedDistance: Double {
        Double(abs(distanceFromActive))
    }

    private var baseFontSize: Double {
        (line.isBackground ? 24.5 : 36.0) * widthMultiplier
    }

    private var fontWeight: Font.Weight {
        line.isBackground ? .semibold : .bold
    }

    private var rowAlignment: Alignment {
        line.alignment == .trailing ? .trailing : .leading
    }

    private var textAlignment: TextAlignment {
        line.alignment == .trailing ? .trailing : .leading
    }

    private var scaleAnchor: UnitPoint {
        line.alignment == .trailing ? .trailing : .leading
    }

    private var lineOpacity: Double {
        if isActive {
            return line.isBackground ? 0.78 : 1.0
        }
        if isUserScrolling {
            return line.isBackground ? 0.62 : 0.78
        }
        if fadeOutPlayedLines, distanceFromActive < 0 {
            return distanceFromActive == -1 ? 0.16 : 0.0
        }
        let inactive = max(0.24, exp(-normalizedDistance * 0.38))
        return line.isBackground ? inactive * 0.85 : inactive
    }

    private static let lyricRowAnimation: Animation = .spring(duration: 0.48, bounce: 0.0)

    private var lineScale: Double {
        if reduceMotion || isActive { return 1.0 }
        return max(0.96, 1.0 - normalizedDistance * 0.012)
    }

    private var lineBlur: Double {
        if isActive || reduceTransparency || isUserScrolling { return 0.0 }
        if fadeOutPlayedLines, distanceFromActive < 0 {
            return distanceFromActive == -1 ? 1.4 : 2.6
        }
        if normalizedDistance <= 1.0 {
            return 0.25
        } else if normalizedDistance <= 2.0 {
            return 1.0
        }
        return min(1.0 + (normalizedDistance - 2.0) * 0.75, 2.6)
    }

    private var isInstrumentalBreak: Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "♪"
    }

    private var visibleRomanization: String? {
        normalizedSecondaryText(romanizedText)
    }

    private var visibleTranslation: String? {
        normalizedSecondaryText(translatedText)
    }

    private func normalizedSecondaryText(_ candidate: String?) -> String? {
        guard let candidate else { return nil }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let trimmedOriginal = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.caseInsensitiveCompare(trimmedOriginal) != .orderedSame else {
            return nil
        }
        return trimmed
    }

    var body: some View {
        let opacity = lineOpacity
        let blurRadius = (lineBlur > 0.01 && opacity > 0.01) ? lineBlur : 0.0

        Group {
            if isInstrumentalBreak {
                instrumentalDots
            } else {
                VStack(alignment: line.alignment == .trailing ? .trailing : .leading, spacing: 4 * widthMultiplier) {
                    if !line.words.isEmpty {
                        if isActive {
                            ActiveSyllabicLineView(
                                words: line.words,
                                fontSize: baseFontSize,
                                fontWeight: fontWeight,
                                alignment: line.alignment,
                                anchorTime: anchorTime,
                                anchorDate: anchorDate,
                                isPlaying: isPlaying,
                                reduceMotion: reduceMotion
                            )
                        } else {
                            StaticSyllabicLineView(
                                words: line.words,
                                fontSize: baseFontSize,
                                fontWeight: fontWeight,
                                alignment: line.alignment
                            )
                        }
                    } else {
                        Text(line.text)
                            .font(.system(size: baseFontSize, weight: fontWeight))
                            .tracking(-0.5)
                            .lineSpacing(line.isBackground ? 3 : 5)
                            .multilineTextAlignment(textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: rowAlignment)
                    }

                    if let visibleRomanization {
                        Text(visibleRomanization)
                            .font(.system(size: max(12, baseFontSize * 0.46), weight: .medium))
                            .lineSpacing(2)
                            .foregroundStyle(ink.opacity(isActive ? 0.64 : 0.40))
                            .multilineTextAlignment(textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: rowAlignment)
                    }

                    if let visibleTranslation {
                        Text(visibleTranslation)
                            .font(.system(size: max(13, baseFontSize * 0.52), weight: .medium))
                            .lineSpacing(2)
                            .foregroundStyle(ink.opacity(isActive ? 0.78 : 0.48))
                            .multilineTextAlignment(textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: rowAlignment)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: rowAlignment)
        .foregroundStyle(ink)
        .opacity(opacity)
        .scaleEffect(lineScale, anchor: scaleAnchor)
        .blur(radius: blurRadius)
        .animation(reduceMotion ? nil : Self.lyricRowAnimation, value: isActive)
        .animation(reduceMotion ? nil : Self.lyricRowAnimation, value: distanceFromActive)
        .animation(reduceMotion ? nil : Self.lyricRowAnimation, value: isUserScrolling)
    }

    private var instrumentalDots: some View {
        HStack(spacing: isActive ? 14 : 10) {
            if line.alignment == .trailing {
                Spacer()
            }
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
            if line.alignment != .trailing {
                Spacer()
            }
        }
        .padding(.vertical, 10)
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

private struct StaticSyllabicLineView: View {
    let wordGroups: [[LyricWord]]
    let fontSize: Double
    let fontWeight: Font.Weight
    let alignment: LyricAlignment

    init(
        words: [LyricWord],
        fontSize: Double,
        fontWeight: Font.Weight,
        alignment: LyricAlignment
    ) {
        self.wordGroups = groupWordsForWrapping(words)
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.alignment = alignment
    }

    var body: some View {
        LyricsWrapLayout(horizontalSpacing: 0, lineSpacing: 6, alignment: alignment) {
            ForEach(Array(wordGroups.enumerated()), id: \.offset) { _, group in
                HStack(spacing: 0) {
                    ForEach(group) { word in
                        Text(word.text)
                            .font(.system(size: fontSize, weight: fontWeight))
                            .tracking(-0.5)
                            .fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
    }
}

private struct ActiveSyllabicLineView: View {
    let wordGroups: [[LyricWord]]
    let fontSize: Double
    let fontWeight: Font.Weight
    let alignment: LyricAlignment
    let anchorTime: TimeInterval
    let anchorDate: Date
    let isPlaying: Bool
    let reduceMotion: Bool

    init(
        words: [LyricWord],
        fontSize: Double,
        fontWeight: Font.Weight,
        alignment: LyricAlignment,
        anchorTime: TimeInterval,
        anchorDate: Date,
        isPlaying: Bool,
        reduceMotion: Bool
    ) {
        self.wordGroups = groupWordsForWrapping(words)
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.alignment = alignment
        self.anchorTime = anchorTime
        self.anchorDate = anchorDate
        self.isPlaying = isPlaying
        self.reduceMotion = reduceMotion
    }

    var body: some View {
        let shouldAnimate = isPlaying && !reduceMotion

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldAnimate)) { context in
            let displayTime = anchorTime + (shouldAnimate ? max(0, min(context.date.timeIntervalSince(anchorDate), 0.6)) : 0)

            LyricsWrapLayout(horizontalSpacing: 0, lineSpacing: 6, alignment: alignment) {
                ForEach(Array(wordGroups.enumerated()), id: \.offset) { _, group in
                    HStack(spacing: 0) {
                        ForEach(group) { word in
                            syllabicWordView(word, displayTime: displayTime)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
        }
    }

    private func syllabicWordView(_ word: LyricWord, displayTime: TimeInterval) -> some View {
        let segmentDuration = max(0.01, word.endTime - word.startTime)
        let isLongSegment = segmentDuration >= 5.0
        let isSegmentActive = isActiveSegment(word, at: displayTime)
        let progress: Double = if displayTime >= word.endTime {
            1.0
        } else if isSegmentActive {
            min(max((displayTime - word.startTime) / segmentDuration, 0.0), 1.0)
        } else {
            0.0
        }

        return Text(word.text)
            .font(.system(size: fontSize, weight: fontWeight))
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
    }

    private func isActiveSegment(_ word: LyricWord, at time: TimeInterval) -> Bool {
        time >= word.startTime && time < word.endTime
    }
}

private struct LyricsWrapLayout: Layout {
    let horizontalSpacing: CGFloat
    let lineSpacing: CGFloat
    let alignment: LyricAlignment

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
        struct Row {
            var items: [(LayoutSubview, CGSize)] = []
            var width: CGFloat = 0
            var height: CGFloat = 0
        }

        var rows: [Row] = []
        var current = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !current.items.isEmpty, current.width + horizontalSpacing + size.width > bounds.width {
                rows.append(current)
                current = Row()
            }
            if !current.items.isEmpty {
                current.width += horizontalSpacing
            }
            current.items.append((subview, size))
            current.width += size.width
            current.height = max(current.height, size.height)
        }
        if !current.items.isEmpty {
            rows.append(current)
        }

        var y = bounds.minY
        for row in rows {
            var x = (alignment == .trailing) ? max(bounds.minX, bounds.maxX - row.width) : bounds.minX
            for (subview, size) in row.items {
                subview.place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
                )
                x += size.width + horizontalSpacing
            }
            y += row.height + lineSpacing
        }
    }
}
