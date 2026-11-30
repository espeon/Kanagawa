import CoreGraphics
import Testing
@testable import KanagawaDesign

@Test func rubberBandProgressivelyResistsOvershoot() {
    let small = RubberBand.offset(overshoot: 20, dimension: 300)
    let large = RubberBand.offset(overshoot: 400, dimension: 300)

    #expect(small > 0 && small < 20)
    #expect(large > small)
    #expect(large < 300)

    let negative = RubberBand.offset(overshoot: -60, dimension: 300)
    #expect(negative < 0 && negative > -60)

    let clamped = RubberBand.clampWithResistance(350, min: 0, max: 300, dimension: 300)
    #expect(clamped > 300 && clamped < 350)
}

@Test func velocityProjectionUsesExponentialDecayFormula() {
    let projected = VelocityProjection.project(velocity: 1000, decelerationRate: 0.998)
    #expect(abs(projected - 499.0) < 0.01)

    let endpoint = VelocityProjection.projectedEndpoint(current: 40, velocity: 1000)
    #expect(abs(endpoint - 539.0) < 0.01)

    #expect(VelocityProjection.project(velocity: 0) == 0)
}
