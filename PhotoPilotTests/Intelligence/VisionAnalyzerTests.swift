import Foundation
import Testing
import UIKit
@testable import PhotoPilot

/// Real Vision on generated fixtures (CPU-pinned on the simulator). Kept small: it proves the
/// wiring and the sharpness ordering, not model quality.
@Suite struct VisionAnalyzerTests {
    private func fixture(blur: CGFloat, name: String) throws -> URL {
        let size = CGSize(width: 800, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.85, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for i in 0..<30 {
                UIColor(hue: CGFloat(i) / 30, saturation: 0.8, brightness: 0.5, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(i) * 26, y: 100, width: 13, height: 400))
            }
            UIColor.black.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 300, y: 150, width: 200, height: 300))
        }
        var cg = image.cgImage!
        if blur > 0 {
            let ci = CIImage(cgImage: cg).applyingGaussianBlur(sigma: blur).cropped(to: CGRect(origin: .zero, size: size))
            cg = CIContext().createCGImage(ci, from: ci.extent)!
        }
        let url = URL.temporaryDirectory.appending(path: "vision fixtures").appending(path: "\(name)-\(UUID().uuidString).jpg")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try UIImage(cgImage: cg).jpegData(compressionQuality: 0.9)!.write(to: url)
        return url
    }

    @Test func sharpFixtureRanksAboveBlurredAndPrintsAreStable() async throws {
        let analyzer = VisionPhotoAnalyzer()
        let sharp = try await analyzer.analyze(photoAt: fixture(blur: 0, name: "sharp"))
        let blurred = try await analyzer.analyze(photoAt: fixture(blur: 12, name: "blurred"))
        #expect(sharp.stage.sharpness > blurred.stage.sharpness)
        #expect(blurred.stage.likelyBlurred)
        #expect(sharp.stage.pixelWidth == 800)
        #expect(sharp.stage.personCount == 0 && sharp.stage.framing == .noPerson)
        if let a = sharp.featurePrint, let b = blurred.featurePrint {
            #expect(a.count == b.count && a.count > 0)
            #expect(MomentClusterer.euclideanDistance(a, a) == 0)
            #expect(MomentClusterer.euclideanDistance(a, b) > 0)
        }
    }

    @Test func unreadableFileThrows() async {
        let url = URL.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).jpg")
        await #expect(throws: VisionAnalysisError.self) { _ = try await VisionPhotoAnalyzer().analyze(photoAt: url) }
    }
}
