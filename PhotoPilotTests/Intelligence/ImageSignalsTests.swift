import Foundation
import Testing
@testable import PhotoPilot

@Suite struct ImageSignalsTests {
    /// Checkerboard = maximal high frequency; flat = none; a soft gradient sits between.
    private func plane(_ size: Int, _ f: (Int, Int) -> UInt8) -> LuminancePlane {
        var px = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size { px[y * size + x] = f(x, y) } }
        return LuminancePlane(width: size, height: size, pixels: px)
    }

    @Test func sharpnessOrdersCheckerboardAboveGradientAboveFlat() {
        let checker = plane(64) { x, y in (x + y) % 2 == 0 ? 255 : 0 }
        let gradient = plane(64) { x, _ in UInt8(x * 4) }
        let flat = plane(64) { _, _ in 128 }
        let vc = ImageSignals.laplacianVariance(checker)
        let vg = ImageSignals.laplacianVariance(gradient)
        let vf = ImageSignals.laplacianVariance(flat)
        #expect(vc > vg)
        #expect(vg >= vf)
        #expect(vf == 0)
        #expect(ImageSignals.normalizedSharpness(variance: vc) > ImageSignals.normalizedSharpness(variance: vf))
        #expect(ImageSignals.normalizedSharpness(variance: 0) == 0)
        #expect(ImageSignals.normalizedSharpness(variance: 1e9) == 1)
    }

    @Test func exposureClassification() {
        #expect(ImageSignals.exposure(plane(32) { _, _ in 128 }).quality == .flat)
        #expect(ImageSignals.exposure(plane(32) { _, _ in 253 }).quality == .overexposed)
        #expect(ImageSignals.exposure(plane(32) { _, _ in 2 }).quality == .underexposed)
        let good = ImageSignals.exposure(plane(32) { x, y in UInt8((x * 7 + y * 5) % 200 + 20) })
        #expect(good.quality == .good)
        #expect(good.clippedHighlightFraction == 0)
        #expect(good.meanLuminance > 0.2 && good.meanLuminance < 0.8)
    }

    @Test func croppingUsesVisionCoordinates() {
        // Bottom half bright (Vision y < 0.5), top half dark.
        let p = plane(40) { _, y in y >= 20 ? 255 : 0 }   // rows grow downward: bottom rows bright
        let bottom = p.cropped(to: NormalizedBox(x: 0, y: 0, width: 1, height: 0.5))
        let top = p.cropped(to: NormalizedBox(x: 0, y: 0.5, width: 1, height: 0.5))
        #expect(bottom.pixels.allSatisfy { $0 == 255 })
        #expect(top.pixels.allSatisfy { $0 == 0 })
    }

    @Test func eyeAspectRatio() {
        let open = [CGPoint(x: 0, y: 0.5), CGPoint(x: 0.3, y: 0.8), CGPoint(x: 0.7, y: 0.8), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.7, y: 0.2), CGPoint(x: 0.3, y: 0.2)]
        let closed = open.map { CGPoint(x: $0.x, y: 0.5 + ($0.y - 0.5) * 0.1) }
        #expect(ImageSignals.eyeAspectRatio(open)! > ImageSignals.eyesOpenThreshold)
        #expect(ImageSignals.eyeAspectRatio(closed)! < ImageSignals.eyesOpenThreshold)
        #expect(ImageSignals.eyeAspectRatio([CGPoint(x: 0, y: 0)]) == nil)
    }
}
