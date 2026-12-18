import SwiftUI

/// Aspect-locked 1:1 (or circular) artwork tile that center-crops non-square imagery
/// such as 16:9 video thumbnails without expanding layout bounds or overlapping adjacent views.
public struct ArtworkTileView<Placeholder: View>: View {
    public let url: URL?
    public let cornerRadius: CGFloat
    public let isCircle: Bool
    public let placeholder: Placeholder

    public init(
        url: URL?,
        cornerRadius: CGFloat = 10,
        isCircle: Bool = false,
        @ViewBuilder placeholder: () -> Placeholder
    ) {
        self.url = url
        self.cornerRadius = cornerRadius
        self.isCircle = isCircle
        self.placeholder = placeholder()
    }

    public var body: some View {
        let shape = isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius))
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        placeholder
                    }
                }
            }
            .clipped()
            .clipShape(shape)
            .contentShape(shape)
    }
}

public extension ArtworkTileView where Placeholder == Color {
    init(
        url: URL?,
        cornerRadius: CGFloat = 10,
        isCircle: Bool = false
    ) {
        self.init(url: url, cornerRadius: cornerRadius, isCircle: isCircle) {
            Color.secondary.opacity(0.2)
        }
    }
}
