import AVFoundation
import SwiftUI
import UIKit

/// Hands the session to the preview layer without exposing `AVCaptureSession` as shared
/// mutable state: the layer only attaches to it; all configuration stays in the actor.
nonisolated struct CameraPreviewSource: @unchecked Sendable {
    let session: AVCaptureSession
}

/// Full-frame preview (`resizeAspect`, so the whole photo frame is visible like Apple's
/// Camera in photo mode) with UIKit gestures for accurate tap → device-point conversion.
struct CameraPreviewView: UIViewRepresentable {
    let source: CameraPreviewSource
    /// Tap: focus/expose at point. Long press: lock focus/exposure. Points are in device coordinates.
    var onTap: (CGPoint, CGPoint) -> Void = { _, _ in }
    var onLongPress: (CGPoint, CGPoint) -> Void = { _, _ in }
    /// Pinch magnification relative to the gesture start (1.0 = no change); `ended` on release.
    var onPinch: (CGFloat, Bool) -> Void = { _, _ in }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = source.session
        view.previewLayer.videoGravity = .resizeAspect
        // The UI is portrait-only, so the preview connection is pinned to portrait explicitly
        // rather than relying on the layer's default.
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        let long = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPressed(_:)))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinched(_:)))
        long.minimumPressDuration = 0.5
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(long)
        view.addGestureRecognizer(pinch)
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: CameraPreviewView
        init(parent: CameraPreviewView) { self.parent = parent }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? PreviewUIView else { return }
            let viewPoint = recognizer.location(in: view)
            guard view.previewLayer.frameForVisibleVideo.contains(viewPoint) else { return }
            parent.onTap(view.previewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint), viewPoint)
        }

        @objc func longPressed(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let view = recognizer.view as? PreviewUIView else { return }
            let viewPoint = recognizer.location(in: view)
            guard view.previewLayer.frameForVisibleVideo.contains(viewPoint) else { return }
            parent.onLongPress(view.previewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint), viewPoint)
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .changed: parent.onPinch(recognizer.scale, false)
            case .ended, .cancelled: parent.onPinch(recognizer.scale, true)
            default: break
            }
        }
    }
}

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private extension AVCaptureVideoPreviewLayer {
    /// The letterboxed video rect inside the layer, so taps on the black bands are ignored.
    var frameForVisibleVideo: CGRect {
        let full = CGRect(origin: .zero, size: bounds.size)
        let origin = layerPointConverted(fromCaptureDevicePoint: CGPoint(x: 0, y: 0))
        let end = layerPointConverted(fromCaptureDevicePoint: CGPoint(x: 1, y: 1))
        let rect = CGRect(x: min(origin.x, end.x), y: min(origin.y, end.y),
                          width: abs(end.x - origin.x), height: abs(end.y - origin.y))
        return rect.isNull || rect.isEmpty ? full : rect.intersection(full)
    }
}
