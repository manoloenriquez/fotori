import Foundation

/// Builds the long-lived objects once and hands them to the view tree. Plain wiring, no
/// container framework.
@Observable
final class AppEnvironment {
    let cameraEngine: CameraEngine
    let camera: CameraModel

    init() {
        cameraEngine = CameraEngine()
        camera = CameraModel(engine: cameraEngine)
    }
}
