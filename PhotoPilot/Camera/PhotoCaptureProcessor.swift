import AVFoundation
import Foundation
import ImageIO

/// One instance per `capturePhoto` call. AVFoundation holds the delegate weakly, so
/// `CameraEngine` retains it in `inFlight` until `didFinishCaptureFor`, which is the
/// documented last callback and the single place the continuation is resumed.
///
/// `nonisolated`: callbacks arrive on AVFoundation's private queue. The stored state is
/// only ever touched from that one serial queue, hence `@unchecked Sendable`.
nonisolated final class PhotoCaptureProcessor: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    typealias Completion = @Sendable (Result<CapturedPhoto, any Error>) -> Void
    typealias Finished = @Sendable (Int64) -> Void

    private let codec: PhotoCodec
    private let position: CameraPosition
    private let lensLabel: String?
    private let lensDisplayFactor: Double?
    private let shutterSoundSuppressed: Bool
    private let completion: Completion
    private let finished: Finished
    private var result: Result<CapturedPhoto, any Error>?
    private var resumed = false

    init(codec: PhotoCodec, position: CameraPosition, lensLabel: String?, lensDisplayFactor: Double?,
         shutterSoundSuppressed: Bool, completion: @escaping Completion, finished: @escaping Finished) {
        self.codec = codec
        self.position = position
        self.lensLabel = lensLabel
        self.lensDisplayFactor = lensDisplayFactor
        self.shutterSoundSuppressed = shutterSoundSuppressed
        self.completion = completion
        self.finished = finished
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error {
            result = .failure(CameraError.captureFailed(error.localizedDescription))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            result = .failure(CameraError.noPhotoData)
            return
        }
        let dims = photo.resolvedSettings.photoDimensions
        // Orientation-aware size so portrait shots report portrait dimensions.
        let orientation = (photo.metadata[kCGImagePropertyOrientation as String] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let rotated = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let size = rotated
            ? PixelSize(width: Int(dims.height), height: Int(dims.width))
            : PixelSize(width: Int(dims.width), height: Int(dims.height))
        result = .success(CapturedPhoto(
            data: data,
            codec: codec,
            pixelSize: size,
            capturedAt: .now,
            cameraPosition: position,
            lensLabel: lensLabel,
            lensDisplayFactor: lensDisplayFactor,
            shutterSoundSuppressed: shutterSoundSuppressed
        ))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        defer { finished(resolvedSettings.uniqueID) }
        guard !resumed else { return }
        resumed = true
        if let error, result == nil {
            completion(.failure(CameraError.captureFailed(error.localizedDescription)))
        } else {
            completion(result ?? .failure(CameraError.noPhotoData))
        }
    }
}
