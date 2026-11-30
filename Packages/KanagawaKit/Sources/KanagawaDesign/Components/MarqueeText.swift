import SwiftUI

public struct MarqueeText: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let text: String
    private let font: Font
    private let speed: CGFloat
    private let spacing: CGFloat

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var startDate = Date()

    public init(
        _ text: String,
        font: Font = .title3.weight(.semibold),
        speed: CGFloat = 1.6,
        spacing: CGFloat = 48
    ) {
        self.text = text
        self.font = font
        self.speed = speed
        self.spacing = spacing
    }

    private var shouldScroll: Bool {
        !reduceMotion && textWidth > containerWidth + 2 && containerWidth > 0
    }

    public var body: some View {
        // Measure natural text width inside .background so it never inflates container width.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 1)
            .background(alignment: .leading) {
                Text(text)
                    .font(font)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { newWidth in
                        textWidth = newWidth
                    }
            }
            .overlay(alignment: .leading) {
                if shouldScroll {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let elapsed = context.date.timeIntervalSince(startDate)

                        Text(text)
                            .font(font)
                            .fixedSize()
                            .frame(width: textWidth + spacing, alignment: .leading)
                            .distortionEffect(
                                KanagawaShaders.marquee(
                                    time: elapsed,
                                    width: textWidth,
                                    speed: speed,
                                    spacing: spacing
                                ),
                                maxSampleOffset: CGSize(width: textWidth + spacing, height: 4)
                            )
                    }
                    .frame(width: containerWidth, alignment: .leading)
                    .clipped()
                    .mask(edgeMask)
                } else {
                    Text(text)
                        .font(font)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: containerWidth > 0 ? containerWidth : nil, alignment: .leading)
                }
            }
            .frame(height: 28)
            .clipped()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                containerWidth = newWidth
            }
            .onChange(of: text) {
                startDate = Date()
            }
    }

    private var edgeMask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 8)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 18)
        }
    }
}
