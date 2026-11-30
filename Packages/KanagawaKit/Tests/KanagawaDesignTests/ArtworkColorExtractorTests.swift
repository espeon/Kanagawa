import CoreGraphics
@testable import KanagawaDesign
import Testing

private func makeSolidImage(r: UInt8, g: UInt8, b: UInt8, size: Int = 32) -> CGImage {
    let bytesPerRow = size * 4
    var pixels = [UInt8](repeating: 0, count: size * bytesPerRow)
    for idx in stride(from: 0, to: pixels.count, by: 4) {
        pixels[idx] = r
        pixels[idx + 1] = g
        pixels[idx + 2] = b
        pixels[idx + 3] = 255
    }
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let context = CGContext(
        data: &pixels,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: bitmapInfo
    )!
    return context.makeImage()!
}

@Test func extractsRedDominantProminentColor() {
    let image = makeSolidImage(r: 230, g: 35, b: 25)
    let color = ArtworkColorExtractor.extractProminentColor(from: image)

    #expect(color.r > color.g)
    #expect(color.r > color.b)
    #expect(color.relativeLuminance <= 0.22 + 1e-6)
}

@Test func clampsBrightPastelYellowForWhiteForegroundLegibility() {
    let image = makeSolidImage(r: 255, g: 248, b: 170)
    let color = ArtworkColorExtractor.extractProminentColor(from: image)

    #expect(color.relativeLuminance <= 0.23)
}

@Test func keepsDarkMonochromeCoverDeepDark() {
    let image = makeSolidImage(r: 18, g: 18, b: 20)
    let color = ArtworkColorExtractor.extractProminentColor(from: image)

    #expect(color.relativeLuminance < 0.05)
}

private func makeSplitImage(
    primary: (UInt8, UInt8, UInt8),
    accent: (UInt8, UInt8, UInt8),
    accentFraction: Double,
    size: Int = 40
) -> CGImage {
    let totalPixels = size * size
    let accentCount = Int((Double(totalPixels) * accentFraction).rounded())
    var pixels = [UInt8](repeating: 0, count: totalPixels * 4)

    for idx in 0..<totalPixels {
        let base = idx * 4
        let rgb = idx < accentCount ? accent : primary
        pixels[base] = rgb.0
        pixels[base + 1] = rgb.1
        pixels[base + 2] = rgb.2
        pixels[base + 3] = 255
    }

    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let context = CGContext(
        data: &pixels,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: bitmapInfo
    )!
    return context.makeImage()!
}

@Test func prefersProminentVividAccentOverLargerDarkGrayBackground() {
    let image = makeSplitImage(
        primary: (32, 34, 36),
        accent: (30, 120, 245),
        accentFraction: 0.20
    )
    let color = ArtworkColorExtractor.extractProminentColor(from: image)

    #expect(color.b > color.r)
    #expect(color.b > color.g)
}

@Test func ignoresTinyColorNoiseOnMonochromeCover() {
    let image = makeSplitImage(
        primary: (18, 18, 20),
        accent: (240, 30, 30),
        accentFraction: 0.01
    )
    let color = ArtworkColorExtractor.extractProminentColor(from: image)

    #expect(color.relativeLuminance < 0.05)
}

@Test func detectsLightBackdropFromBrightCovers() {
    let whiteCover = makeSolidImage(r: 245, g: 245, b: 245)
    let pastelYellowCover = makeSolidImage(r: 255, g: 248, b: 170)

    let whiteAnalysis = ArtworkColorExtractor.analyze(cgImage: whiteCover)
    let pastelAnalysis = ArtworkColorExtractor.analyze(cgImage: pastelYellowCover)

    #expect(whiteAnalysis.isLightBackdrop)
    #expect(whiteAnalysis.averageLuminance >= ArtworkAnalysis.lightBackdropLuminanceThreshold)
    #expect(pastelAnalysis.isLightBackdrop)
}

@Test func keepsDarkAndSaturatedCoversInDarkMode() {
    let darkCover = makeSolidImage(r: 18, g: 18, b: 20)
    let redCover = makeSolidImage(r: 230, g: 35, b: 25)
    let grayCover = makeSolidImage(r: 120, g: 120, b: 120)

    #expect(!ArtworkColorExtractor.analyze(cgImage: darkCover).isLightBackdrop)
    #expect(!ArtworkColorExtractor.analyze(cgImage: redCover).isLightBackdrop)
    #expect(!ArtworkColorExtractor.analyze(cgImage: grayCover).isLightBackdrop)
}

@Test func measuresOverallLightnessInsteadOfProminentAccentAlone() {
    let whiteCoverWithBlueAccent = makeSplitImage(
        primary: (245, 245, 245),
        accent: (20, 40, 140),
        accentFraction: 0.12
    )
    let analysis = ArtworkColorExtractor.analyze(cgImage: whiteCoverWithBlueAccent)

    #expect(analysis.prominentColor.b > analysis.prominentColor.r)
    #expect(analysis.isLightBackdrop)
}
