import SwiftUI

public struct ArtworkAmbientBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let artworkURL: URL?
    private let darkening: Double

    @State private var extractedColor: RGBColor?

    public init(artworkURL: URL?, darkening: Double = 0.42) {
        self.artworkURL = artworkURL
        self.darkening = darkening
    }

    public var body: some View {
        let baseColor: Color = if reduceTransparency {
            Color(white: 0.08)
        } else {
            extractedColor?.color ?? Color(white: 0.08)
        }

        ZStack {
            baseColor

            if contrast == .increased {
                Color.black.opacity(0.25)
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : KanagawaSprings.state,
            value: extractedColor
        )
        .ignoresSafeArea()
        .task(id: artworkURL) {
            guard let artworkURL else {
                extractedColor = nil
                return
            }
            extractedColor = await ArtworkColorExtractor.shared.prominentColor(for: artworkURL)
        }
    }
}
