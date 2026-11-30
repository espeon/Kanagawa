import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

public struct RGBColor: Equatable, Hashable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    public var color: Color {
        Color(red: r, green: g, blue: b)
    }

    public var relativeLuminance: Double {
        let linR = Self.linearize(r)
        let linG = Self.linearize(g)
        let linB = Self.linearize(b)
        return 0.2126 * linR + 0.7152 * linG + 0.0722 * linB
    }

    private static func linearize(_ channel: Double) -> Double {
        channel <= 0.04045 ? (channel / 12.92) : pow((channel + 0.055) / 1.055, 2.4)
    }
}

public struct ArtworkAnalysis: Equatable, Hashable, Sendable {
    public let prominentColor: RGBColor
    public let averageLuminance: Double

    public static let lightBackdropLuminanceThreshold: Double = 0.36

    public var isLightBackdrop: Bool {
        averageLuminance >= Self.lightBackdropLuminanceThreshold
    }

    public init(prominentColor: RGBColor, averageLuminance: Double) {
        self.prominentColor = prominentColor
        self.averageLuminance = min(max(averageLuminance, 0), 1)
    }
}

public actor ArtworkColorExtractor {
    public static let shared = ArtworkColorExtractor()

    private var cache: [URL: ArtworkAnalysis] = [:]

    public init() {}

    public func prominentColor(for url: URL) async -> RGBColor? {
        await analyze(url: url)?.prominentColor
    }

    public func analyze(url: URL) async -> ArtworkAnalysis? {
        if let cached = cache[url] {
            return cached
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            let extracted = Self.analyze(cgImage: image)
            cache[url] = extracted
            return extracted
        } catch {
            return nil
        }
    }

    public static func extractProminentColor(from cgImage: CGImage) -> RGBColor {
        analyze(cgImage: cgImage).prominentColor
    }

    public static func analyze(cgImage: CGImage) -> ArtworkAnalysis {
        let fallbackColor = RGBColor(r: 0.08, g: 0.08, b: 0.08)
        let dimension = 24
        let bytesPerPixel = 4
        let bytesPerRow = dimension * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: dimension * bytesPerRow)

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: dimension,
            height: dimension,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return ArtworkAnalysis(prominentColor: fallbackColor, averageLuminance: 0.0)
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))

        struct Bucket {
            var sumR: Double = 0
            var sumG: Double = 0
            var sumB: Double = 0
            var count: Int = 0
        }

        var chromaticBuckets: [Int: Bucket] = [:]
        var neutralBucket = Bucket()
        var totalR = 0.0
        var totalG = 0.0
        var totalB = 0.0
        var validPixels = 0

        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[offset + 3]) / 255.0
            guard alpha > 0.08 else { continue }

            let r = min(Double(pixels[offset]) / 255.0 / alpha, 1.0)
            let g = min(Double(pixels[offset + 1]) / 255.0 / alpha, 1.0)
            let b = min(Double(pixels[offset + 2]) / 255.0 / alpha, 1.0)
            totalR += r
            totalG += g
            totalB += b
            validPixels += 1

            let (h, s, v) = rgbToHSV(r: r, g: g, b: b)
            if s < 0.20 {
                neutralBucket.sumR += r
                neutralBucket.sumG += g
                neutralBucket.sumB += b
                neutralBucket.count += 1
            } else {
                let hBin = min(Int(h * 18.0), 17)
                let sBin = min(Int(s * 3.0), 2)
                let vBin = min(Int(v * 3.0), 2)
                let key = (hBin << 4) | (sBin << 2) | vBin

                var bucket = chromaticBuckets[key] ?? Bucket()
                bucket.sumR += r
                bucket.sumG += g
                bucket.sumB += b
                bucket.count += 1
                chromaticBuckets[key] = bucket
            }
        }

        guard validPixels > 0 else {
            return ArtworkAnalysis(prominentColor: fallbackColor, averageLuminance: 0.0)
        }

        let meanR = totalR / Double(validPixels)
        let meanG = totalG / Double(validPixels)
        let meanB = totalB / Double(validPixels)
        // Mirror dreamySpiral's contrast boost when estimating rendered backdrop luminance.
        let contrastR = min(max((meanR - 0.5) * 1.12 + 0.5, 0), 1)
        let contrastG = min(max((meanG - 0.5) * 1.12 + 0.5, 0), 1)
        let contrastB = min(max((meanB - 0.5) * 1.12 + 0.5, 0), 1)
        let averageLuminance = RGBColor(r: contrastR, g: contrastG, b: contrastB).relativeLuminance

        var bestChromatic: RGBColor?
        var bestScore = -1.0

        for bucket in chromaticBuckets.values where bucket.count > 0 {
            let avgR = bucket.sumR / Double(bucket.count)
            let avgG = bucket.sumG / Double(bucket.count)
            let avgB = bucket.sumB / Double(bucket.count)

            let (_, avgSat, avgVal) = rgbToHSV(r: avgR, g: avgG, b: avgB)
            let luma = RGBColor(r: avgR, g: avgG, b: avgB).relativeLuminance
            let populationFraction = Double(bucket.count) / Double(validPixels)

            guard avgSat >= 0.22,
                  avgVal >= 0.16,
                  populationFraction >= 0.025,
                  !(luma > 0.92 && avgSat < 0.18) else {
                continue
            }

            let score = pow(populationFraction, 0.45) * pow(avgSat, 1.8) * (1.0 - abs(avgVal - 0.55) * 0.65)
            if score > bestScore {
                bestScore = score
                bestChromatic = RGBColor(r: avgR, g: avgG, b: avgB)
            }
        }

        let resolvedProminent: RGBColor
        if let bestChromatic {
            resolvedProminent = clampForWhiteForeground(bestChromatic)
        } else if neutralBucket.count > 0 {
            let fallbackNeutral = RGBColor(
                r: neutralBucket.sumR / Double(neutralBucket.count),
                g: neutralBucket.sumG / Double(neutralBucket.count),
                b: neutralBucket.sumB / Double(neutralBucket.count)
            )
            resolvedProminent = clampForWhiteForeground(fallbackNeutral)
        } else {
            resolvedProminent = fallbackColor
        }

        return ArtworkAnalysis(prominentColor: resolvedProminent, averageLuminance: averageLuminance)
    }

    private static func rgbToHSV(r: Double, g: Double, b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        var h = 0.0
        if delta > 1e-6 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0) / 6.0
            } else if maxC == g {
                h = (((b - r) / delta) + 2.0) / 6.0
            } else {
                h = (((r - g) / delta) + 4.0) / 6.0
            }
            if h < 0 { h += 1.0 }
        }

        let s = maxC > 1e-6 ? (delta / maxC) : 0.0
        return (h, s, maxC)
    }

    private static func clampForWhiteForeground(_ input: RGBColor) -> RGBColor {
        var r = input.r
        var g = input.g
        var b = input.b

        let maxChannel = max(r, max(g, b))
        let maxBrightness = 0.44
        if maxChannel > maxBrightness, maxChannel > 0 {
            let scale = maxBrightness / maxChannel
            r *= scale
            g *= scale
            b *= scale
        }

        var current = RGBColor(r: r, g: g, b: b)
        let maxLuminance = 0.16
        for _ in 0..<4 where current.relativeLuminance > maxLuminance {
            let factor = min(pow(maxLuminance / current.relativeLuminance, 1.0 / 2.4), 0.99)
            r *= factor
            g *= factor
            b *= factor
            current = RGBColor(r: r, g: g, b: b)
        }

        return current
    }
}
