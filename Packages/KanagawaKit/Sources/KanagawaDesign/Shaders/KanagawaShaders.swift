import SwiftUI

public enum KanagawaShaders {
    public static func dreamySpiral(time: TimeInterval, size: CGSize) -> Shader {
        ShaderLibrary.bundle(.module).dreamySpiral(
            .float(time),
            .float2(size)
        )
    }

    public static func marquee(
        time: TimeInterval,
        width: CGFloat,
        speed: CGFloat = 1.6,
        spacing: CGFloat = 48
    ) -> Shader {
        ShaderLibrary.bundle(.module).marquee(
            .float(time),
            .float(width),
            .float(speed),
            .float(spacing)
        )
    }

    public static func karaokeWave(
        size: CGSize,
        sweepProgress: Double,
        waveAmplitude: CGFloat
    ) -> Shader {
        ShaderLibrary.bundle(.module).karaokeWave(
            .float2(size),
            .float(sweepProgress),
            .float(waveAmplitude)
        )
    }

    public static func karaokeSweep(
        size: CGSize,
        sweep: Double,
        edgeWidthPixels: CGFloat = 18
    ) -> Shader {
        ShaderLibrary.bundle(.module).karaokeSweep(
            .float2(size),
            .float(sweep),
            .float(edgeWidthPixels)
        )
    }
}
