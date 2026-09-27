import Foundation

nonisolated struct CaptureRequest: Sendable, Equatable {
    /// `.speed` prioritization for sub-second intervals; `.balanced` otherwise.
    var prioritizeSpeed = false
    var mirrorFrontPhotos = true
    /// Replace iOS's shutter sound with PhotoPilot's capture tick. Honoured only where the
    /// jurisdiction allows suppression; elsewhere the system shutter plays as usual.
    var suppressShutterSound = false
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
    /// Numeric display zoom at capture, for restoring framing on Continue Shoot.
    var lensDisplayFactor: Double? = nil
    /// Suppression was requested *and* supported, so the system shutter did not play.
    /// (AVFoundation cannot report whether a sound actually played.)
    var shutterSoundSuppressed = false
}

/// The seam between the shoot loop and the camera. `CameraEngine` is the real one;
/// `SimulatedPhotoCapturer` stands in on the simulator and `FakeCapturer` in tests.
protocol PhotoCapturing: Sendable {
    func capture(_ request: CaptureRequest) async -> Result<CapturedPhoto, any Error>
}
