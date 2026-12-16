import SwiftUI

public struct DJBackdropShockwave: Equatable, Sendable {
    public let stageCenter: CGPoint
    public let ringRadius: CGFloat
    public let intensity: Double

    public init(stageCenter: CGPoint, ringRadius: CGFloat, intensity: Double) {
        self.stageCenter = stageCenter
        self.ringRadius = ringRadius
        self.intensity = intensity
    }
}

public struct DreamyBackdrop: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let artworkURL: URL?
    private let isActive: Bool
    private let shockwave: DJBackdropShockwave?
    private let stageCoordinateSpaceName: String?

    @State private var startDate = Date()

    public init(
        artworkURL: URL?,
        isActive: Bool = true,
        shockwave: DJBackdropShockwave? = nil,
        stageCoordinateSpaceName: String? = nil
    ) {
        self.artworkURL = artworkURL
        self.isActive = isActive
        self.shockwave = shockwave
        self.stageCoordinateSpaceName = stageCoordinateSpaceName
    }

    public var body: some View {
        let shouldAnimate = isActive && scenePhase == .active && !reduceMotion

        ZStack {
            Color(white: 0.07)

            if !reduceTransparency {
                GeometryReader { proxy in
                    let lowResSize = CGSize(
                        width: max(48, (proxy.size.width * 0.25).rounded()),
                        height: max(48, (proxy.size.height * 0.25).rounded())
                    )
                    let overscanX = (proxy.size.width / lowResSize.width) * 1.06
                    let overscanY = (proxy.size.height / lowResSize.height) * 1.06
                    let stageOrigin: CGPoint = if let space = stageCoordinateSpaceName {
                        proxy.frame(in: .named(space)).origin
                    } else {
                        .zero
                    }
                    let localRingCenter: CGPoint = if let shockwave {
                        CGPoint(
                            x: shockwave.stageCenter.x - stageOrigin.x,
                            y: shockwave.stageCenter.y - stageOrigin.y
                        )
                    } else {
                        .zero
                    }
                    let mappedRingCenter = CGPoint(
                        x: lowResSize.width * 0.5 + (localRingCenter.x - proxy.size.width * 0.5) / max(overscanX, 0.01),
                        y: lowResSize.height * 0.5 + (localRingCenter.y - proxy.size.height * 0.5) / max(overscanY, 0.01)
                    )
                    let mappedRadius = (shockwave?.ringRadius ?? 0) / max(min(overscanX, overscanY), 0.01)
                    let baseArtwork = artworkLayer(size: lowResSize)
                        .frame(width: lowResSize.width, height: lowResSize.height)
                        .clipped()

                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldAnimate)) { context in
                        let elapsed = shouldAnimate ? context.date.timeIntervalSince(startDate) : 0.0

                        baseArtwork
                            .layerEffect(
                                KanagawaShaders.dreamySpiral(time: elapsed, size: lowResSize),
                                maxSampleOffset: .zero
                            )
                            .blur(radius: 20, opaque: true)
                            .djArtworkShockwave(
                                isEnabled: shouldAnimate && shockwave != nil,
                                ringCenter: mappedRingCenter,
                                ringRadius: mappedRadius,
                                time: elapsed,
                                intensity: shockwave?.intensity ?? 0
                            )
                            .scaleEffect(x: overscanX, y: overscanY, anchor: .center)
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
