import SwiftUI

public struct NowPlayingBarsIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let isPlaying: Bool
    private let barColor: Color

    public init(isPlaying: Bool, barColor: Color = .accentColor) {
        self.isPlaying = isPlaying
        self.barColor = barColor
    }

    public var body: some View {
        let shouldAnimate = isPlaying && !reduceMotion

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { context in
            let t = shouldAnimate ? context.date.timeIntervalSinceReferenceDate : 0.0

            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { idx in
                    let height = barHeight(for: idx, time: t, active: isPlaying)
                    Capsule()
                        .fill(barColor)
                        .frame(width: 2.5, height: height)
                }
            }
            .frame(width: 14, height: 14, alignment: .bottom)
        }
        .accessibilityLabel(isPlaying ? "Playing" : "Paused")
    }

    private func barHeight(for index: Int, time: TimeInterval, active: Bool) -> CGFloat {
        guard active else {
            return index == 1 ? 7 : 5
        }
        if reduceMotion {
            return index == 1 ? 12 : (index == 0 ? 8 : 10)
        }
        let speed = 5.4 + Double(index) * 1.35
        let phase = Double(index) * 1.4
        let wave = (sin(time * speed + phase) + 1.0) * 0.5
        return 4.0 + CGFloat(wave) * 10.0
    }
}
