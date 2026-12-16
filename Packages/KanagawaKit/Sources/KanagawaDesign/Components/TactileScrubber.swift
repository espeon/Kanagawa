import SwiftUI

public enum ScrubberStyle: String, CaseIterable, Codable, Sendable {
    case apple
    case squiggly
}

public struct TactileScrubber: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private let position: TimeInterval
    private let duration: TimeInterval
    private let isPlaying: Bool
    private let style: ScrubberStyle
    private let onSeek: (TimeInterval) -> Void
    private let onLongPressElapsed: (() -> Void)?
    private let onDragStateChange: ((Bool) -> Void)?

    private var ink: Color {
        colorScheme == .light ? .black : .white
    }

    @State private var isDragging = false
    @State private var dragStartProgress: Double?
    @State private var dragProgress: Double = 0
    @State private var rubberOvershootOffset: CGFloat = 0
    @State private var atLowerBoundary = false
    @State private var atUpperBoundary = false
    @State private var boundaryHitCount = 0

    public init(
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        style: ScrubberStyle = .apple,
        onSeek: @escaping (TimeInterval) -> Void,
        onLongPressElapsed: (() -> Void)? = nil,
        onDragStateChange: ((Bool) -> Void)? = nil
    ) {
        self.position = position
        self.duration = duration
        self.isPlaying = isPlaying
        self.style = style
        self.onSeek = onSeek
        self.onLongPressElapsed = onLongPressElapsed
        self.onDragStateChange = onDragStateChange
    }

    private var playbackProgress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    private var displayedProgress: Double {
        isDragging ? dragProgress : playbackProgress
    }

    private var displayedSeconds: TimeInterval {
        displayedProgress * max(duration, 0)
    }

    private var remainingSeconds: TimeInterval {
        max(0, duration - displayedSeconds)
    }

    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)

                ZStack {
                    Group {
                        switch style {
                        case .apple:
                            appleTrack(width: width)
                        case .squiggly:
                            SquigglyTrackCanvas(
                                progress: displayedProgress,
                                isPlaying: isPlaying,
                                isDragging: isDragging,
                                activeColor: ink,
                                inactiveColor: ink.opacity(0.28)
                            )
                        }
                    }
                    .offset(x: rubberOvershootOffset)
                    .frame(height: 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleDragChanged(value, width: width)
                        }
                        .onEnded { value in
                            handleDragEnded(value, width: width)
                        }
                )
            }
            .frame(height: 44)
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.75), trigger: boundaryHitCount)

            HStack {
                Text(formatTime(displayedSeconds))
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.45) {
                        onLongPressElapsed?()
                    }
                Spacer()
                Text("-\(formatTime(remainingSeconds))")
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(ink.opacity(isDragging ? 0.92 : 0.65))
            .animation(reduceMotion ? nil : KanagawaSprings.state, value: isDragging)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(formatTime(displayedSeconds)) of \(formatTime(duration))")
        .accessibilityAdjustableAction { direction in
            let step = max(5.0, duration * 0.05)
            switch direction {
            case .increment:
                onSeek(min(duration, position + step))
            case .decrement:
                onSeek(max(0, position - step))
            @unknown default:
                break
            }
        }
    }

    private func appleTrack(width: CGFloat) -> some View {
        let trackHeight: CGFloat = isDragging ? 11 : 6
        let fillWidth = max(0, width * displayedProgress)

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(ink.opacity(0.24))
                .frame(height: trackHeight)

            Capsule()
                .fill(ink.opacity(isDragging ? 0.96 : 0.80))
                .frame(width: max(trackHeight, fillWidth), height: trackHeight)
        }
        .frame(maxHeight: .infinity)
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: isDragging)
    }

    private func handleDragChanged(_ value: DragGesture.Value, width: CGFloat) {
        if dragStartProgress == nil {
            dragStartProgress = playbackProgress
            isDragging = true
            onDragStateChange?(true)
            atLowerBoundary = playbackProgress <= 0
            atUpperBoundary = playbackProgress >= 1
        }

        let start = dragStartProgress ?? playbackProgress
        let rawProgress = start + Double(value.translation.width / width)
        let clamped = min(max(rawProgress, 0), 1)
        dragProgress = clamped

        if rawProgress < 0 {
            let overshootPx = CGFloat(rawProgress) * width
            rubberOvershootOffset = RubberBand.offset(overshoot: overshootPx, dimension: width) * 0.14
            if !atLowerBoundary {
                atLowerBoundary = true
                boundaryHitCount += 1
            }
            atUpperBoundary = false
        } else if rawProgress > 1 {
            let overshootPx = CGFloat(rawProgress - 1) * width
            rubberOvershootOffset = RubberBand.offset(overshoot: overshootPx, dimension: width) * 0.14
            if !atUpperBoundary {
                atUpperBoundary = true
                boundaryHitCount += 1
            }
            atLowerBoundary = false
        } else {
            rubberOvershootOffset = 0
            atLowerBoundary = false
            atUpperBoundary = false
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, width: CGFloat) {
        let start = dragStartProgress ?? playbackProgress
        let rawProgress = start + Double(value.translation.width / width)
        let finalProgress = min(max(rawProgress, 0), 1)

        dragStartProgress = nil
        isDragging = false
        onDragStateChange?(false)

        if reduceMotion {
            rubberOvershootOffset = 0
        } else {
            withAnimation(KanagawaSprings.momentum) {
                rubberOvershootOffset = 0
            }
        }

        if duration > 0 {
            onSeek(finalProgress * duration)
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
