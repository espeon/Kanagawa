#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// Ported from https://github.com/espeon/muse/blob/main/muse/muse/Shaders.metal (MIT)
// with size/bounds guards, edge sample clamping, floor-based modulo wrapping,
// valid MSL smoothstep ordering, and Rec.709 saturation/contrast boost.

[[ stitchable ]] half4 dreamySpiral(
    float2 position,
    SwiftUI::Layer layer,
    float time,
    float2 size
) {
    if (size.x <= 0.0 || size.y <= 0.0) {
        return half4(0.0);
    }

    constexpr int layers = 5;
    float2 baseCenter = size * 0.5;
    float2 minBound = float2(0.5);
    float2 maxBound = max(size - float2(0.5), minBound);
    half4 accumulated = half4(0.0);

    for (int i = 0; i < layers; i++) {
        float fi = float(i);

        float speed = 0.08 + fi * 0.05;
        float rotSpeed = 0.15 + fi * 0.12 * (i % 2 == 1 ? -1.0 : 1.0);
        float radius = size.x * (0.05 + fi * 0.03);
        float zoom = 1.6 + fi * 0.12;

        float2 localCenter =
            baseCenter +
            float2(
                cos(fi * 1.7),
                sin(fi * 2.3)
            ) * size * 0.12;

        float t = time * speed + fi * 2.1;
        float2 spiralOffset = float2(cos(t), sin(t)) * radius;
        float2 rel = position - localCenter + spiralOffset;

        float rot = time * rotSpeed + fi;
        float c = cos(rot);
        float s = sin(rot);
        float2 rotated = float2(
            rel.x * c - rel.y * s,
            rel.x * s + rel.y * c
        );

        float dynamicZoom = zoom + sin(time * (0.1 + fi * 0.03)) * 0.25;
        float2 samplePos = clamp(localCenter + rotated / dynamicZoom, minBound, maxBound);

        accumulated += layer.sample(samplePos);
    }

    half4 averaged = accumulated / half(layers);

    // Rec.709 luminance saturation + gentle contrast boost so overlapping layers stay vivid.
    half luma = dot(averaged.rgb, half3(0.2126h, 0.7152h, 0.0722h));
    half3 saturated = mix(half3(luma), averaged.rgb, half(1.35h));
    half3 contrasted = clamp((saturated - half(0.5h)) * half(1.12h) + half(0.5h), half3(0.0h), half3(1.0h));

    return half4(contrasted, averaged.a);
}

[[ stitchable ]] float2 marquee(
    float2 position,
    float time,
    float width,
    float speed,
    float spacing
) {
    float period = width + spacing;
    if (period <= 0.0) {
        return position;
    }

    float shifted = position.x + time * 20.0 * speed;
    float wrapped = shifted - period * floor(shifted / period);
    return float2(wrapped, position.y);
}

[[ stitchable ]] float2 karaokeWave(
    float2 position,
    float2 size,
    float sweepProgress,
    float waveAmplitude
) {
    if (waveAmplitude <= 0.0 || size.x <= 0.0 || size.y <= 0.0) {
        return position;
    }

    float2 uv = position / size;
    float waveX = (uv.x - sweepProgress) * 10.0;
    float wave = sin(waveX) * waveAmplitude;
    float entryEnvelope = smoothstep(0.0, 0.3, sweepProgress);
    float exitEnvelope = 1.0 - smoothstep(0.7, 1.0, uv.x);
    wave *= entryEnvelope * exitEnvelope;

    return float2(position.x, position.y + wave);
}

[[ stitchable ]] half4 karaokeSweep(
    float2 position,
    half4 color,
    float2 size,
    float sweep,
    float edgeWidthPixels
) {
    if (size.x <= 0.0) {
        return color;
    }

    float uvX = position.x / size.x;
    float gradientWidth = max((edgeWidthPixels / size.x) * 2.0, 1e-4);
    float sweepEdge = smoothstep(sweep - gradientWidth, sweep + gradientWidth, uvX);

    return color * mix(half(1.0h), half(0.42h), half(sweepEdge));
}
