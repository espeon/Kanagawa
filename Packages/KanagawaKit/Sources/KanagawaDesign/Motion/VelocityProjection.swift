import CoreGraphics

public enum VelocityProjection {
    public static func project(
        velocity: CGFloat,
        decelerationRate: CGFloat = 0.998
    ) -> CGFloat {
        guard decelerationRate > 0, decelerationRate < 1 else { return 0 }
        return (velocity / 1000.0) * decelerationRate / (1.0 - decelerationRate)
    }

    public static func projectedEndpoint(
        current: CGFloat,
        velocity: CGFloat,
        decelerationRate: CGFloat = 0.998
    ) -> CGFloat {
        current + project(velocity: velocity, decelerationRate: decelerationRate)
    }
}
