import Foundation

nonisolated struct CaptureRequest: Sendable, Equatable {
    /// `.speed` prioritization for sub-second intervals; `.balanced` otherwise.
    var prioritizeSpeed = false
    var mirrorFrontPhotos = true
}

/// Everything the session needs to store one shot. The photo bytes already embed EXIF and
/// orientation; nothing else from `AVCapturePhoto` is retained.
nonisolated struct CapturedPhoto: Sendable {
    let data: Data
    let codec: PhotoCodec
    let pixelSize: PixelSize
    let capturedAt: Date
    let cameraPosition: CameraPosition
    let lensLabel: String?
}

/// The seam between the shoot loop and the camera. `CameraEngine` is the real one;
/// `SimulatedPhotoCapturer` stands in on the simulator and `FakeCapturer` in tests.
protocol PhotoCapturing: Sendable {
    func capture(_ request: CaptureRequest) async -> Result<CapturedPhoto, any Error>
}
