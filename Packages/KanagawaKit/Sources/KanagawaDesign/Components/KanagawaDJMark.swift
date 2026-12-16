#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import SwiftUI

public enum KanagawaDJMarkMode: Equatable, Sendable {
    case silent
    case thinking
    case speaking
}

public struct PhaseRingShape: Shape {
    public var warp: CGFloat
    public var phase: CGFloat
    public var lobes: CGFloat
    public var skew: CGFloat
    public var inset: CGFloat

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(warp, phase) }
        set {
            warp = newValue.first
            phase = newValue.second
        }
    }

    public init(
        warp: CGFloat,
        phase: CGFloat,
        lobes: CGFloat,
        skew: CGFloat,
        inset: CGFloat = 7.0
    ) {
        self.warp = warp
        self.phase = phase
        self.lobes = lobes
        self.skew = skew
        self.inset = inset
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseR = max(2.0, (min(rect.width, rect.height) * 0.5) - inset)
        let steps = 72
        for i in 0...steps {
            let theta = (CGFloat(i) / CGFloat(steps)) * 2.0 * .pi
            let wave = sin(lobes * theta + phase) + 0.42 * cos((lobes - 1) * theta - skew)
            let r = baseR + warp * wave * 0.72
            let point = CGPoint(x: center.x + r * cos(theta), y: center.y + r * sin(theta))
            if i == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

public struct KanagawaDJMark: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let mode: KanagawaDJMarkMode
    private let audioLevel: Double
    private let color: Color
    private let size: CGFloat
    private let isActive: Bool
    private let shaderEnabled: Bool
    private let sharpness: Double

    @State private var phaseAnchorDate = Date()
    @State private var accumulatedPhaseTime: Double = 0
    @State private var activeSpeed: Double = 0.85

    public init(
        mode: KanagawaDJMarkMode,
        audioLevel: Double = 0,
        color: Color = .white,
        size: CGFloat = 72,
        isActive: Bool = true,
        shaderEnabled: Bool = true,
        sharpness: Double = 0.6
    ) {
        self.mode = mode
        self.audioLevel = min(max(audioLevel, 0), 1)
        self.color = color
        self.size = size
        self.isActive = isActive
        self.shaderEnabled = shaderEnabled
        self.sharpness = min(max(sharpness, 0), 1)
    }

    private var targetSpeed: Double {
        guard isActive else { return 0.45 }
        switch mode {
        case .silent:
            return 0.75
        case .thinking:
            return 2.4
        case .speaking:
            return 1.85
        }
    }

    // Expressive outer contour with a calmer inner ring & center dot so it reads poised rather than jiggly.
    private var targetWarp: CGFloat {
        let scale = max(0.75, min(size / 46.0, 1.4))
        let baseWarp: CGFloat = if !isActive {
            0.85
        } else {
            switch mode {
            case .silent:
                1.15
            case .thinking:
                2.1
            case .speaking:
                1.35 + CGFloat(audioLevel) * 2.8
            }
        }
        return baseWarp * scale
    }

    private var shaderIntensity: Double {
        guard shaderEnabled, isActive, !reduceMotion, !reduceTransparency else { return 0 }
        switch mode {
        case .silent:
            return 0.10
        case .thinking:
            return 0.42
        case .speaking:
            return min(1.0, 0.25 + audioLevel * 0.75)
        }
    }

    public var body: some View {
        let shouldAnimate = scenePhase == .active && !reduceMotion && (isActive || mode != .silent)
        let useShader = shaderEnabled && shouldAnimate
        let scale = max(0.75, min(size / 46.0, 1.4))
        let inset = 6.0 * scale
        let pad = useShader ? max(6.0, min(12.0, 8.0 * scale)) : 0
        let shades = PrimaryShades(from: color)

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldAnimate)) { context in
            let t = shouldAnimate
                ? accumulatedPhaseTime + max(0, context.date.timeIntervalSince(phaseAnchorDate)) * activeSpeed
                : accumulatedPhaseTime

            ZStack {
                // Inner ghost ring: calmed amplitude & speed to anchor the eye against the expressive outer contour
                SoftPhaseRingShape(
                    warp: targetWarp * 0.45,
                    phase: CGFloat(-t * 1.0),
                    lobeCount: 3,
                    tiltPhase: CGFloat(t * 0.55),
                    inset: inset + 1.5 * scale
                )
                .stroke(
                    shades.midShade.opacity(isActive ? 1.0 : 0.65),
                    style: StrokeStyle(lineWidth: 2.0 * scale, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: useShader ? 0 : (1.15 - sharpness) * 0.9 * scale)

                // Primary outer contour: expressive harmonic breath & crest
                SoftPhaseRingShape(
                    warp: targetWarp,
                    phase: CGFloat(t * 2.0),
                    lobeCount: 3,
                    tiltPhase: CGFloat(-t * 0.75),
                    inset: inset
                )
                .stroke(
                    shades.lightCrest.opacity(isActive ? 1.0 : 0.72),
                    style: StrokeStyle(lineWidth: 3.0 * scale, lineCap: .round, lineJoin: .round)
                )

                // Steady center dot
                if mode != .thinking {
                    let dotSize = 4.5 * scale
                    Circle()
                        .fill(shades.lightCrest.opacity(isActive ? 0.9 : 0.55))
                        .frame(width: dotSize, height: dotSize)
                        .scaleEffect(1.0 + (targetWarp / 36.0))
                }
            }
            .frame(width: size, height: size)
            .padding(pad)
            .drawingGroup()
            .djRingDispersion(
                isEnabled: useShader,
                time: t,
                intensity: shaderIntensity,
                outerTint: shades.outerShade,
                innerTint: shades.lightCrest,
                sharpness: sharpness
            )
            .padding(-pad)
            .animation(reduceMotion ? nil : KanagawaSprings.state, value: mode)
            .animation(reduceMotion ? nil : KanagawaSprings.state, value: isActive)
        }
        .onAppear {
            phaseAnchorDate = Date()
            activeSpeed = targetSpeed
        }
        .onChange(of: targetSpeed) { _, newSpeed in
            let now = Date()
            accumulatedPhaseTime += max(0, now.timeIntervalSince(phaseAnchorDate)) * activeSpeed
            phaseAnchorDate = now
            activeSpeed = newSpeed
        }
    }
}

// MARK: - Soft Shaded Phase Ring

private struct SoftPhaseRingShape: Shape {
    var warp: CGFloat
    var phase: CGFloat
    var lobeCount: CGFloat
    var tiltPhase: CGFloat
    var inset: CGFloat

    var animatableData: CGFloat {
        get { warp }
        set { warp = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = max(2.0, (min(rect.width, rect.height) * 0.5) - inset)
        let steps = 64

        for i in 0...steps {
            let theta = (CGFloat(i) / CGFloat(steps)) * 2.0 * .pi
            let primaryLobe = sin(lobeCount * theta + phase)
            let gentleSkew = 0.20 * cos((lobeCount - 1) * theta - tiltPhase)
            let r = baseRadius + warp * (primaryLobe + gentleSkew) * 0.65

            let pt = CGPoint(
                x: center.x + r * cos(theta),
                y: center.y + r * sin(theta)
            )
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

// Pulls two clean shades straight from the active primary artwork color.
private struct PrimaryShades {
    let outerShade: Color
    let midShade: Color
    let lightCrest: Color

    init(from base: Color) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0

        #if canImport(UIKit)
        UIColor(base).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        #elseif canImport(AppKit)
        if let rgb = NSColor(base).usingColorSpace(.deviceRGB) {
            rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        }
        #endif

        let neutral = s < 0.06
        let saturatedOuter = Color(
            hue: Double(h),
            saturation: neutral ? 0 : Double(min(1.0, s * 0.90)),
            brightness: Double(min(0.95, max(0.50, b * 1.15)))
        )
        self.outerShade = saturatedOuter
        self.midShade = saturatedOuter.opacity(0.55)

        self.lightCrest = Color(
            hue: Double(h),
            saturation: neutral ? 0 : Double(s * 0.22),
            brightness: 0.98
        )
    }
}

public struct DJRingDispersionModifier: ViewModifier {
    private let isEnabled: Bool
    private let time: TimeInterval
    private let intensity: Double
    private let outerTint: Color
    private let innerTint: Color
    private let sharpness: Double

    public init(
        isEnabled: Bool,
        time: TimeInterval,
        intensity: Double,
        outerTint: Color = Color(white: 0.72),
        innerTint: Color = .white,
        sharpness: Double = 0.6
    ) {
        self.isEnabled = isEnabled
        self.time = time
        self.intensity = intensity
        self.outerTint = outerTint
        self.innerTint = innerTint
        self.sharpness = min(max(sharpness, 0), 1)
    }

    public func body(content: Content) -> some View {
        if isEnabled {
            content.visualEffect { view, proxy in
                view.layerEffect(
                    KanagawaShaders.djRingDispersion(
                        size: proxy.size,
                        time: time,
                        intensity: intensity,
                        outerTint: outerTint,
                        innerTint: innerTint,
                        sharpness: sharpness
                    ),
                    maxSampleOffset: CGSize(width: 10, height: 10)
                )
            }
        } else {
            content
        }
    }
}

public struct DJArtworkShockwaveModifier: ViewModifier {
    private let isEnabled: Bool
    private let ringCenter: CGPoint
    private let ringRadius: CGFloat
    private let time: TimeInterval
    private let intensity: Double

    public init(
        isEnabled: Bool,
        ringCenter: CGPoint,
        ringRadius: CGFloat,
        time: TimeInterval,
        intensity: Double
    ) {
        self.isEnabled = isEnabled
        self.ringCenter = ringCenter
        self.ringRadius = ringRadius
        self.time = time
        self.intensity = intensity
    }

    public func body(content: Content) -> some View {
        if isEnabled && ringRadius > 0 {
            content.visualEffect { view, proxy in
                view.layerEffect(
                    KanagawaShaders.djArtworkShockwave(
                        size: proxy.size,
                        ringCenter: ringCenter,
                        ringRadius: ringRadius,
                        time: time,
                        intensity: intensity
                    ),
                    maxSampleOffset: CGSize(width: 28, height: 28)
                )
            }
        } else {
            content
        }
    }
}

public struct DJWavePill: View {
    public enum Style: Equatable, Sendable {
        case flat
        case working
        case speaking
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let style: Style
    private let color: Color
    private let audioLevel: Double
    private let isBreathing: Bool

    public init(style: Style, color: Color, audioLevel: Double = 0, isBreathing: Bool = false) {
        self.style = style
        self.color = color
        self.audioLevel = min(max(audioLevel, 0), 1)
        self.isBreathing = isBreathing
    }

    private var pillWidth: CGFloat {
        switch style {
        case .flat: 36
        case .working: 48
        case .speaking: 48
        }
    }

    public var body: some View {
        let shouldAnimate = scenePhase == .active && !reduceMotion && (style != .flat || isBreathing)

        Group {
            if style == .flat || reduceMotion {
                if style == .flat && isBreathing && !reduceMotion && scenePhase == .active {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let pulse = 0.5 + 0.5 * sin(t * 2.2)
                        Capsule()
                            .fill(color.opacity(0.68 + 0.32 * pulse))
                            .frame(width: 36 + CGFloat(pulse) * 2.5, height: 4.5)
                    }
                } else {
                    Capsule()
                        .fill(color)
                        .frame(width: pillWidth, height: 4.5)
                }
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { context in
                    let t = shouldAnimate ? context.date.timeIntervalSinceReferenceDate : 0
                    Canvas { ctx, canvasSize in
                        let midY = canvasSize.height * 0.5
                        let pad: CGFloat = 3
                        let span = max(1, canvasSize.width - pad * 2)
                        let steps = 40
                        var primary = Path()
                        var harmonic = Path()

                        for i in 0...steps {
                            let u = CGFloat(i) / CGFloat(steps)
                            let x = pad + u * span
                            // Pin endpoints cleanly to 0 so stroke ends form crisp rounded caps matching SquigglyTrackCanvas.
                            let envelope = sin(u * .pi)
                            let amp: CGFloat = style == .speaking
                                ? (2.2 + CGFloat(audioLevel) * 4.0) * envelope
                                : 2.8 * envelope
                            let freq: CGFloat = style == .speaking ? 3.5 : 3.0
                            let phase = CGFloat(t * (style == .speaking ? 9.0 : 6.0))
                            let y = midY + sin(u * freq * 2.0 * .pi + phase) * amp
                            if i == 0 {
                                primary.move(to: CGPoint(x: x, y: y))
                            } else {
                                primary.addLine(to: CGPoint(x: x, y: y))
                            }

                            if style == .speaking {
                                let y2 = midY + sin(u * 5.5 * 2.0 * .pi - phase * 1.3) * (amp * 0.55)
                                if i == 0 {
                                    harmonic.move(to: CGPoint(x: x, y: y2))
                                } else {
                                    harmonic.addLine(to: CGPoint(x: x, y: y2))
                                }
                            }
                        }

                        let strokeStyle = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
                        if style == .speaking {
                            ctx.stroke(harmonic, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        }
                        ctx.stroke(primary, with: .color(color), style: strokeStyle)
                    }
                    .frame(width: pillWidth, height: 14)
                }
            }
        }
        .frame(width: pillWidth, height: 14)
        .animation(reduceMotion ? nil : KanagawaSprings.state, value: style)
    }
}

public extension View {
    func djRingDispersion(
        isEnabled: Bool,
        time: TimeInterval,
        intensity: Double,
        outerTint: Color = Color(white: 0.72),
        innerTint: Color = .white,
        sharpness: Double = 0.6
    ) -> some View {
        modifier(
            DJRingDispersionModifier(
                isEnabled: isEnabled,
                time: time,
                intensity: intensity,
                outerTint: outerTint,
                innerTint: innerTint,
                sharpness: sharpness
            )
        )
    }

    func djArtworkShockwave(
        isEnabled: Bool,
        ringCenter: CGPoint,
        ringRadius: CGFloat,
        time: TimeInterval,
        intensity: Double
    ) -> some View {
        modifier(
            DJArtworkShockwaveModifier(
                isEnabled: isEnabled,
                ringCenter: ringCenter,
                ringRadius: ringRadius,
                time: time,
                intensity: intensity
            )
        )
    }
}
