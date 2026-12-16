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

@Test func phaseRingShapeGeneratesClosedLoopWithinBoundsAndDJShadersResolve() {
    let calm = PhaseRingShape(warp: 1.5, phase: 0.4, lobes: 3, skew: 0.2, inset: 7.0)
    let calmPath = calm.path(in: CGRect(x: 0, y: 0, width: 84, height: 84))
    let bounds = calmPath.boundingRect
    #expect(!calmPath.isEmpty)
    #expect(bounds.width > 60 && bounds.height > 60)

    let speaking = PhaseRingShape(warp: 8.5, phase: 2.1, lobes: 5, skew: -0.9, inset: 7.0)
    let speakingPath = speaking.path(in: CGRect(x: 0, y: 0, width: 84, height: 84))
    #expect(speakingPath.boundingRect.width > bounds.width)

    _ = KanagawaShaders.djRingDispersion(size: CGSize(width: 120, height: 120), time: 1.25, intensity: 0.65)
    _ = KanagawaShaders.djArtworkShockwave(
        size: CGSize(width: 400, height: 800),
        ringCenter: CGPoint(x: 200, y: 260),
        ringRadius: 42,
        time: 1.25,
        intensity: 0.65
    )
}
