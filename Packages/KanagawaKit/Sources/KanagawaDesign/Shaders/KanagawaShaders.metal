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

// Micro-harmonic fluid warp + radial primary-shaded tonal dispersion on DJ phase ring.
[[ stitchable ]] half4 djRingDispersion(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float time,
    float intensity,
    half4 outerTint,
    half4 innerTint,
    float sharpness
) {
    if (size.x <= 0.0 || size.y <= 0.0) {
        return half4(0.0h);
    }

    float clampedIntensity = clamp(intensity, 0.0, 1.0);
    float clampedSharpness = clamp(sharpness, 0.0, 1.0);
    float2 center = size * 0.5;
    float2 delta = position - center;
    float dist = length(delta);
    float2 dir = dist > 0.001 ? (delta / dist) : float2(0.0);
    float angle = atan2(delta.y, delta.x);

    float microRipple = sin(angle * 3.0 + time * 3.2) * cos(angle * 2.0 - time * 2.2);
    // Keep the center dot steady while allowing subtle fluid dispersion on the outer rim.
    float rimFocus = smoothstep(size.x * 0.12, size.x * 0.34, dist);
    float radialWarp = microRipple * (0.45 + clampedIntensity * 1.6) * rimFocus;

    float2 warpedPos = position + (dir * radialWarp);

    // Higher sharpness pulls dispersion tighter into the ring silhouette and crisps the halo.
    float spreadFactor = 1.45 - clampedSharpness * 1.05;
    float fringeGain = 1.15 - clampedSharpness * 0.65;
    float aberration = clampedIntensity * (1.5 + abs(microRipple) * 2.0) * spreadFactor * rimFocus;
    float2 outerOffset = dir * aberration;
    float2 innerOffset = -dir * aberration;

    half4 outerSample = layer.sample(warpedPos + outerOffset);
    half4 coreSample = layer.sample(warpedPos);
    half4 innerSample = layer.sample(warpedPos + innerOffset);

    half3 outerBase = outerTint.a > 0.001h ? (outerTint.rgb / outerTint.a) : half3(0.75h);
    half3 innerBase = innerTint.a > 0.001h ? (innerTint.rgb / innerTint.a) : half3(0.98h);

    half outerWeight = outerSample.a * half(0.72 * fringeGain) * (half(1.0h) - coreSample.a);
    half innerWeight = innerSample.a * half(0.68 * fringeGain) * (half(1.0h) - coreSample.a);

    half3 rgb = coreSample.rgb + (outerBase * outerWeight) + (innerBase * innerWeight);
    half alpha = clamp(coreSample.a + (outerWeight + innerWeight) * half(0.85h), half(0.0h), half(1.0h));
    rgb = min(rgb, half3(alpha));
    return half4(rgb, alpha);
}

// Acoustic shockwave lens that refracts cover art pixels behind the DJ phase ring.
[[ stitchable ]] half4 djArtworkShockwave(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float2 ringCenter,
    float ringRadius,
    float time,
    float intensity
) {
    if (size.x <= 0.0 || size.y <= 0.0 || ringRadius <= 0.0) {
        return layer.sample(position);
    }

    float clampedIntensity = clamp(intensity, 0.0, 1.0);
    float2 delta = position - ringCenter;
    float dist = length(delta);
    float2 dir = dist > 0.001 ? (delta / dist) : float2(0.0);
    float angle = atan2(delta.y, delta.x);

    float lobeOffset = sin(3.0 * angle + time * 2.1) * (1.2 + clampedIntensity * 2.6);
    float targetR = ringRadius + lobeOffset;

    float bandDelta = dist - targetR;
    float lensMask = exp(-(bandDelta * bandDelta) / (2.0 * 20.0 * 20.0));

    float outwardDist = max(dist - targetR, 0.0);
    float rippleEnvelope = exp(-outwardDist / 105.0) * smoothstep(0.0, 14.0, outwardDist);
    float outwardWave = sin(outwardDist * 0.065 - time * 2.0) * rippleEnvelope * (1.0 + clampedIntensity * 3.4);

    float refractStrength = lensMask * (2.5 + clampedIntensity * 6.5) * (-bandDelta / 20.0) + outwardWave;
    float2 offset = dir * refractStrength;
    float wavePrismMask = max(lensMask, rippleEnvelope * 0.30);
    float2 prism = dir * (wavePrismMask * clampedIntensity * 1.3);

    float2 minBound = float2(0.5);
    float2 maxBound = max(size - float2(0.5), minBound);

    half r = layer.sample(clamp(position + offset + prism, minBound, maxBound)).r;
    half4 g = layer.sample(clamp(position + offset, minBound, maxBound));
    half b = layer.sample(clamp(position + offset - prism, minBound, maxBound)).b;

    return half4(r, g.g, b, g.a);
}
