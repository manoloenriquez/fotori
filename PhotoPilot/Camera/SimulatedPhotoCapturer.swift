#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Simulator-only stand-in so the whole loop (countdown → session → review → export) can be
/// exercised without a camera. Renders a labelled frame; the simulator has no HEVC
/// encoder, so it is JPEG. Never compiled into device builds.
nonisolated final class SimulatedPhotoCapturer: PhotoCapturing, Sendable {
    private let width = 1200
    private let height = 1600
    private let latency: Duration

    init(latency: Duration = .milliseconds(120)) {
        self.latency = latency
    }

    func capture(_ request: CaptureRequest) async -> Result<CapturedPhoto, any Error> {
        try? await Task.sleep(for: latency)
        let number = Int(Date.now.timeIntervalSince1970 * 10) % 100_000
        let data = Self.render(width: width, height: height, number: number)
        return .success(CapturedPhoto(
            data: data, codec: .jpeg, pixelSize: PixelSize(width: width, height: height),
            capturedAt: .now, cameraPosition: .back, lensLabel: "1× (simulated)",
            lensDisplayFactor: 1,
            // No system shutter in the simulator, so behave like a region that allows suppression.
            shutterSoundSuppressed: request.suppressShutterSound
        ))
    }

    private static func render(width: Int, height: Int, number: Int) -> Data {
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let hue = CGFloat(number % 24) / 24
            UIColor(hue: hue, saturation: 0.45, brightness: 0.55, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.9, alpha: 1).setFill()
            let radius = CGFloat(200 + number % 200)
            context.cgContext.fillEllipse(in: CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius, width: radius * 2, height: radius * 2))
            let text = "SIMULATED \(number)"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 72, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: 80), withAttributes: attributes)
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }
}
#endif
