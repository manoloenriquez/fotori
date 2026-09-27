import AVFoundation

/// Dynamic discovery. The richest rear virtual device wins so lens switching is a zoom
/// change on one device rather than an input swap; the order of `deviceTypes` is the
/// preference order the discovery session honours.
nonisolated enum CameraDevices {
    static let backTypes: [AVCaptureDevice.DeviceType] = [
        .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
    ]
    static let frontTypes: [AVCaptureDevice.DeviceType] = [.builtInTrueDepthCamera, .builtInWideAngleCamera]

    static func device(for position: CameraPosition) -> AVCaptureDevice? {
        let types = position == .back ? backTypes : frontTypes
        let avPosition: AVCaptureDevice.Position = position == .back ? .back : .front
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: avPosition)
            .devices.first
    }

    static func hasCamera(at position: CameraPosition) -> Bool {
        device(for: position) != nil
    }

    /// Presets for a device: virtual devices report their lens switch-over factors; a
    /// 48 MP-capable format reports the native factor of its full-quality 12 MP crop.
    static func presets(for device: AVCaptureDevice) -> [LensPreset] {
        let secondary: [Double]
        if #available(iOS 17.0, *) {
            secondary = device.activeFormat.secondaryNativeResolutionZoomFactors.map { Double($0) }
        } else {
            secondary = []
        }
        return LensPresets.compute(
            switchOverFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
            secondaryNativeFactors: secondary,
            displayMultiplier: device.displayVideoZoomFactorMultiplier,
            nativeRange: Double(device.minAvailableVideoZoomFactor)...Double(device.maxAvailableVideoZoomFactor)
        )
    }
}
