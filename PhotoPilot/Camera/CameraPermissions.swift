import AVFoundation

nonisolated enum CameraPermissions {
    enum Status: Sendable, Equatable { case authorized, denied, notDetermined }

    static var status: Status {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    /// Prompts only when undetermined; never re-prompts a denial.
    static func requestAccess() async -> Bool {
        switch status {
        case .authorized: return true
        case .denied: return false
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        }
    }
}
