import CoreGraphics

public enum RubberBand {
    public static func offset(
        overshoot: CGFloat,
        dimension: CGFloat,
        constant: CGFloat = 0.55
    ) -> CGFloat {
        guard dimension > 0 else { return 0 }
        return (overshoot * dimension * constant) / (dimension + constant * abs(overshoot))
    }

    public static func clampWithResistance(
        _ value: CGFloat,
        min minValue: CGFloat,
        max maxValue: CGFloat,
        dimension: CGFloat,
        constant: CGFloat = 0.55
    ) -> CGFloat {
        if value < minValue {
            let overshoot = value - minValue
            return minValue + offset(overshoot: overshoot, dimension: dimension, constant: constant)
        }
        if value > maxValue {
            let overshoot = value - maxValue
            return maxValue + offset(overshoot: overshoot, dimension: dimension, constant: constant)
        }
        return value
    }
}
