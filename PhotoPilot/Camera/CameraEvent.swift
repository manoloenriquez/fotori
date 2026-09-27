import Foundation

nonisolated struct FocusState: Sendable, Equatable {
    /// Point in capture-device coordinates (0...1, landscape-right native orientation).
    var devicePoint: CGPoint
    var isLocked: Bool
}

nonisolated struct CameraCapabilities: Sendable, Equatable {
    var position: CameraPosition
    var hasFrontCamera: Bool
    var hasBackCamera: Bool
    var presets: [LensPreset]
    var currentPreset: LensPreset?
    var minDisplayZoom: Double
    var maxDisplayZoom: Double
    var codec: PhotoCodec
    var photoDimensions: PixelSize?
    var exposureBiasRange: ClosedRange<Float>
    var supportsFocusPoint: Bool
    var supportsExposurePoint: Bool
}

nonisolated enum CameraEvent: Sendable {
    case configured(CameraCapabilities)
    case running(Bool)
    case zoomChanged(displayFactor: Double, preset: LensPreset?)
    case focusChanged(FocusState?)
    case exposureBiasChanged(Float)
    case interrupted(reason: String)
    case interruptionEnded
    case runtimeError(String)
    case thermalState(ProcessInfo.ThermalState)
}
