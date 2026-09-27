import Foundation

nonisolated enum CameraError: Error, Sendable, Equatable {
    case permissionDenied
    case noCamera
    case notConfigured
    case configurationFailed(String)
    case captureFailed(String)
    case noPhotoData
    case unsupported(String)
}

extension CameraError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Camera access is off. Turn it on in Settings to take photos."
        case .noCamera: "No camera is available on this device."
        case .notConfigured: "The camera is not ready yet."
        case .configurationFailed(let reason): "Camera setup failed: \(reason)."
        case .captureFailed(let reason): "The photo could not be taken: \(reason)."
        case .noPhotoData: "The camera returned no image data."
        case .unsupported(let what): "\(what) is not supported on this camera."
        }
    }
}
