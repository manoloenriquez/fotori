import Foundation
import CoreGraphics

/// Pure, testable measurements on an 8-bit luminance plane. No Vision request measures
/// sharpness or exposure, so PhotoPilot computes them itself.
nonisolated struct LuminancePlane: Sendable {
    let width: Int
    let height: Int
    /// Row-major, `width * height` bytes.
    let pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Grayscale render of a CGImage at most `maxPixelSize` on the long edge.
    init?(image: CGImage, maxPixelSize: Int) {
        let scale = min(1, Double(maxPixelSize) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// Sub-plane for a normalised box (Vision coordinates: origin bottom-left).
    func cropped(to box: NormalizedBox) -> LuminancePlane {
        let x0 = max(0, min(width - 1, Int(box.minX * Double(width))))
        let x1 = max(x0 + 1, min(width, Int(box.maxX * Double(width))))
        // Vision's y grows upward; rows grow downward.
        let y0 = max(0, min(height - 1, Int((1 - box.maxY) * Double(height))))
        let y1 = max(y0 + 1, min(height, Int((1 - box.minY) * Double(height))))
        var out = [UInt8]()
        out.reserveCapacity((x1 - x0) * (y1 - y0))
        for row in y0..<y1 {
            out.append(contentsOf: pixels[(row * width + x0)..<(row * width + x1)])
        }
        return LuminancePlane(width: x1 - x0, height: y1 - y0, pixels: out)
    }
}

nonisolated enum ImageSignals {
    /// Variance of the 3×3 Laplacian. Larger = more high-frequency detail = sharper.
    static func laplacianVariance(_ plane: LuminancePlane) -> Double {
        let w = plane.width, h = plane.height
        guard w >= 3, h >= 3 else { return 0 }
        let p = plane.pixels
        var sum = 0.0, sumSq = 0.0
        let n = Double((w - 2) * (h - 2))
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let center = Int(p[row + x]) * 4
                let lap = Double(center - Int(p[row + x - 1]) - Int(p[row + x + 1]) - Int(p[row - w + x]) - Int(p[row + w + x]))
                sum += lap
                sumSq += lap * lap
            }
        }
        let mean = sum / n
        return max(0, sumSq / n - mean * mean)
    }

    /// Maps Laplacian variance onto 0…1 on a log scale: ≈ 0.33 at 10, 0.67 at 100, 1 at 1000+.
    static func normalizedSharpness(variance: Double) -> Double {
        min(1, max(0, log10(1 + variance) / 3))
    }

    /// Below this variance the frame is soft regardless of its siblings (tuned on 1024 px decodes).
    static let blurVarianceFloor = 12.0

    struct Exposure: Equatable, Sendable {
        var meanLuminance: Double
        var clippedHighlightFraction: Double
        var crushedShadowFraction: Double
        var quality: ExposureQuality
    }

    static func exposure(_ plane: LuminancePlane) -> Exposure {
        var histogram = [Int](repeating: 0, count: 256)
        for value in plane.pixels { histogram[Int(value)] += 1 }
        let total = Double(max(1, plane.pixels.count))
        let mean = histogram.enumerated().reduce(0.0) { $0 + Double($1.offset) * Double($1.element) } / total / 255
        let clipped = Double(histogram[250...].reduce(0, +)) / total
        let crushed = Double(histogram[...5].reduce(0, +)) / total
        // Contrast proxy: fraction of pixels inside the middle third.
        let middle = Double(histogram[85...170].reduce(0, +)) / total
        let quality: ExposureQuality
        if clipped > 0.12 || (mean > 0.8 && clipped > 0.04) { quality = .overexposed }
        else if crushed > 0.35 || mean < 0.16 { quality = .underexposed }
        else if middle > 0.92 { quality = .flat }
        else { quality = .good }
        return Exposure(meanLuminance: mean, clippedHighlightFraction: clipped, crushedShadowFraction: crushed, quality: quality)
    }

    /// Eye aspect ratio from six landmark points (Vision's per-eye contour). Open eyes ≈ 0.25+,
    /// closed < 0.15. Returns nil when the points don't form a usable contour.
    static func eyeAspectRatio(_ points: [CGPoint]) -> Double? {
        guard points.count >= 6 else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        let horizontal = (xs.max() ?? 0) - (xs.min() ?? 0)
        let vertical = (ys.max() ?? 0) - (ys.min() ?? 0)
        guard horizontal > 0 else { return nil }
        return vertical / horizontal
    }

    static let eyesOpenThreshold = 0.16
}
