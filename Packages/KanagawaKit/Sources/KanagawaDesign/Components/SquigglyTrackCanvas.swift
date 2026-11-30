import SwiftUI

public struct SquigglyTrackCanvas: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let progress: Double
    private let isPlaying: Bool
    private let isDragging: Bool
    private let activeColor: Color
    private let inactiveColor: Color

    @State private var startDate = Date()

    public init(
        progress: Double,
        isPlaying: Bool,
        isDragging: Bool,
        activeColor: Color = .white,
        inactiveColor: Color = .white.opacity(0.28)
    ) {
        self.progress = min(max(progress, 0), 1)
        self.isPlaying = isPlaying
        self.isDragging = isDragging
        self.activeColor = activeColor
        self.inactiveColor = inactiveColor
    }

    public var body: some View {
        let shouldWave = isPlaying && !isDragging && !reduceMotion
        let targetAmplitude: CGFloat = shouldWave ? 2.8 : 0.0

        SquigglyAnimatedWave(
            progress: progress,
            amplitude: targetAmplitude,
            animatePhase: shouldWave,
            startDate: startDate,
            activeColor: activeColor,
            inactiveColor: inactiveColor
        )
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: targetAmplitude)
    }
}

private struct SquigglyAnimatedWave: View, @MainActor Animatable {
    let progress: Double
    var amplitude: CGFloat
    let animatePhase: Bool
    let startDate: Date
    let activeColor: Color
    let inactiveColor: Color

    var animatableData: CGFloat {
        get { amplitude }
        set { amplitude = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animatePhase)) { context in
            let phase = animatePhase ? CGFloat(context.date.timeIntervalSince(startDate)) * 5.2 : 0

            Canvas { graphics, size in
                let width = size.width
                let midY = size.height * 0.5
                guard width > 0 else { return }

                let thumbX = width * progress
                let gap: CGFloat = 5
                let trailingStart = min(width, thumbX + gap)

                // Inactive trailing track
                if trailingStart < width {
                    let trailingRect = CGRect(
                        x: trailingStart,
                        y: midY - 1.5,
                        width: max(0, width - trailingStart),
                        height: 3
                    )
                    graphics.fill(
                        Path(roundedRect: trailingRect, cornerRadius: 1.5),
                        with: .color(inactiveColor)
                    )
                }

                // Active squiggly path tapered cleanly at x = 0 and thumb edge
                let activeEnd = max(0, thumbX - gap)
                if activeEnd > 1 {
                    var path = Path()
                    let step: CGFloat = 2
                    let wavelength: CGFloat = 24
                    let taperSpan: CGFloat = min(12, activeEnd * 0.35)

                    var x: CGFloat = 0
                    while x <= activeEnd {
                        let startTaper = taperSpan > 0 ? smoothstep(0, taperSpan, x) : 1
                        let endTaper = taperSpan > 0 ? smoothstep(0, taperSpan, activeEnd - x) : 1
                        let localAmp = amplitude * startTaper * endTaper
                        let y = midY + sin((x / wavelength) * .pi * 2 - phase) * localAmp
                        if x == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                        x += step
                    }
                    path.addLine(to: CGPoint(x: activeEnd, y: midY))

                    graphics.stroke(
                        path,
                        with: .color(activeColor),
                        style: StrokeStyle(lineWidth: isDraggingLineWidth, lineCap: .round, lineJoin: .round)
                    )
                }

                // Vertical capsule thumb
                let thumbWidth: CGFloat = amplitude == 0 ? 5 : 4
                let thumbHeight: CGFloat = amplitude == 0 ? 20 : 17
                let thumbRect = CGRect(
                    x: min(max(thumbX - thumbWidth * 0.5, 0), width - thumbWidth),
                    y: midY - thumbHeight * 0.5,
                    width: thumbWidth,
                    height: thumbHeight
                )
                graphics.fill(
                    Path(roundedRect: thumbRect, cornerRadius: thumbWidth * 0.5),
                    with: .color(activeColor)
                )
            }
        }
    }

    private var isDraggingLineWidth: CGFloat { 3.2 }

    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return 1 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
