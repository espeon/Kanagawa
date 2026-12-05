import SwiftUI

public struct DreamyBackdrop: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let artworkURL: URL?
    private let isActive: Bool

    @State private var startDate = Date()

    public init(artworkURL: URL?, isActive: Bool = true) {
        self.artworkURL = artworkURL
        self.isActive = isActive
    }

    public var body: some View {
        let shouldAnimate = isActive && scenePhase == .active && !reduceMotion

        ZStack {
            Color(white: 0.07)

            if !reduceTransparency {
                TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !shouldAnimate)) { context in
                    let elapsed = shouldAnimate ? context.date.timeIntervalSince(startDate) : 0.0

                    GeometryReader { proxy in
                        let lowResSize = CGSize(
                            width: max(48, (proxy.size.width * 0.25).rounded()),
                            height: max(48, (proxy.size.height * 0.25).rounded())
                        )

                        artworkLayer(size: lowResSize)
                            .frame(width: lowResSize.width, height: lowResSize.height)
                            .clipped()
                            .layerEffect(
                                KanagawaShaders.dreamySpiral(time: elapsed, size: lowResSize),
                                maxSampleOffset: .zero
                            )
                            .blur(radius: 20, opaque: true)
                            .scaleEffect(x: (proxy.size.width / lowResSize.width) * 1.06, y: (proxy.size.height / lowResSize.height) * 1.06, anchor: .center)
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                            .clipped()
                    }
                }
                .id(artworkURL)
                .transition(.opacity)
                .animation(
                    reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.state,
                    value: artworkURL
                )
            }

            if contrast == .increased && !reduceTransparency {
                Color.black.opacity(0.35)
            } else {
                Color.black.opacity(0.15)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func artworkLayer(size: CGSize) -> some View {
        if let artworkURL {
            AsyncImage(url: artworkURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    fallbackGradient
                }
            }
            .frame(width: size.width, height: size.height)
        } else {
            fallbackGradient
        }
    }

    private var fallbackGradient: some View {
        LinearGradient(
            colors: [
                Color(red: 0.16, green: 0.20, blue: 0.34),
                Color(red: 0.09, green: 0.11, blue: 0.20)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
