import Foundation
import SwiftUI

/// Main-actor facade over `CameraEngine` for SwiftUI. Consumes the engine's event stream
/// and exposes plain observable state; views never touch AVFoundation.
@Observable
final class CameraModel {
    enum Status: Equatable {
        case starting
        case running
        case paused
        /// Camera exists and access is undetermined: show the primer, don't prompt yet.
        case permissionNeeded
        case denied
        case unavailable(String)
        case failed(String)
    }

    struct FocusIndicator: Equatable {
        var viewPoint: CGPoint
        var isLocked: Bool
    }

    private(set) var status: Status = .starting
    private(set) var capabilities: CameraCapabilities?
    private(set) var displayZoom: Double = 1
    private(set) var currentPreset: LensPreset?
    private(set) var focusIndicator: FocusIndicator?
    private(set) var exposureBias: Float = 0
    private(set) var interruptionMessage: String?
    private(set) var thermalState: ProcessInfo.ThermalState = .nominal

    let engine: CameraEngine
    var previewSource: CameraPreviewSource { engine.previewSource }

    /// Bridges to the shoot engine, wired by `AppEnvironment`.
    @ObservationIgnored var onInterruption: ((String) -> Void)?
    @ObservationIgnored var onInterruptionEnded: (() -> Void)?

    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private var zoomAtPinchStart: Double?
    @ObservationIgnored private var focusIndicatorHideTask: Task<Void, Never>?
    @ObservationIgnored private var preferredPosition: CameraPosition
    @ObservationIgnored private var isConfigured = false
    @ObservationIgnored private var hasRequestedAccess = false
    @ObservationIgnored private var pendingZoom: Double?

    init(engine: CameraEngine, preferredPosition: CameraPosition = .back) {
        self.engine = engine
        self.preferredPosition = preferredPosition
    }

    var isPreviewAvailable: Bool {
        status == .running || status == .paused
    }

    var position: CameraPosition { capabilities?.position ?? preferredPosition }

    var canSwitchCamera: Bool {
        guard let capabilities else { return false }
        return capabilities.hasFrontCamera && capabilities.hasBackCamera
    }

    // MARK: Lifecycle

    /// Idempotent and single-flight: the view's `.task` and the scene-phase handler both call
    /// this on launch; the second caller awaits the first activation instead of racing it.
    func activate() async {
        if let activation {
            await activation.value
            return
        }
        let task = Task { await performActivation() }
        activation = task
        await task.value
        activation = nil
    }

    private func performActivation() async {
        if eventTask == nil {
            let stream = await engine.events()
            eventTask = Task { [weak self] in
                for await event in stream {
                    guard let self else { return }
                    self.handle(event)
                }
            }
        }
        if !isConfigured {
            let hasCamera = CameraDevices.hasCamera(at: .back) || CameraDevices.hasCamera(at: .front)
            if hasCamera, !hasRequestedAccess, CameraPermissions.status == .notDetermined {
                status = .permissionNeeded
                return
            }
            status = .starting
            do {
                try await engine.configure(position: preferredPosition)
                isConfigured = true
            } catch CameraError.permissionDenied {
                status = .denied
                return
            } catch CameraError.noCamera {
                #if targetEnvironment(simulator)
                status = .unavailable("Camera preview needs a physical iPhone.")
                #else
                status = .unavailable("No camera is available on this device.")
                #endif
                return
            } catch {
                status = .failed(error.localizedDescription)
                Log.camera.error("configure failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        await engine.start()
        if let zoom = pendingZoom {
            pendingZoom = nil
            try? await engine.setDisplayZoom(zoom)
        }
    }

    /// Continue Shoot: restore camera side and zoom. No-op when the camera isn't running
    /// (simulator, permission denied); the shoot still continues with the current camera.
    func restore(position: CameraPosition, displayZoom: Double?) async {
        guard isConfigured else {
            // Not running yet (permission primer, first launch): apply once it is.
            preferredPosition = position
            pendingZoom = displayZoom
            return
        }
        do {
            try await engine.restore(position: position, displayZoom: displayZoom)
            preferredPosition = position
        } catch {
            Log.camera.error("restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Called from the primer's button: prompts, then configures.
    func requestAccess() async {
        hasRequestedAccess = true
        await activate()
    }

    func suspend() async {
        guard isConfigured else { return }
        await engine.stop()
    }

    // MARK: Controls

    func switchCamera() async {
        guard canSwitchCamera else { return }
        do {
            try await engine.switchCamera()
            preferredPosition = position
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func select(_ preset: LensPreset) async {
        try? await engine.select(preset: preset)
    }

    func pinch(scale: CGFloat, ended: Bool) async {
        guard let capabilities else { return }
        let start = zoomAtPinchStart ?? displayZoom
        zoomAtPinchStart = start
        let target = min(max(start * Double(scale), capabilities.minDisplayZoom), capabilities.maxDisplayZoom)
        try? await engine.setDisplayZoom(target)
        if ended { zoomAtPinchStart = nil }
    }

    func focus(atDevicePoint devicePoint: CGPoint, viewPoint: CGPoint, lock: Bool) async {
        guard isPreviewAvailable else { return }
        do {
            try await engine.focus(at: devicePoint, lock: lock)
            showFocusIndicator(at: viewPoint, locked: lock)
        } catch {
            Log.camera.error("focus failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func resetFocus() async {
        await engine.resetFocus()
    }

    func setExposureBias(_ bias: Float) async {
        try? await engine.setExposureBias(bias)
    }

    func apply(configuration: CameraConfiguration) async {
        await engine.update(configuration: configuration)
    }

    // MARK: Events

    private func handle(_ event: CameraEvent) {
        switch event {
        case .configured(let capabilities):
            self.capabilities = capabilities
            currentPreset = capabilities.currentPreset
        case .running(let running):
            if running {
                status = .running
            } else if status == .running {
                status = .paused
            }
        case .zoomChanged(let display, let preset):
            displayZoom = display
            currentPreset = preset
        case .focusChanged(let focus):
            if focus == nil { hideFocusIndicator() }
        case .exposureBiasChanged(let bias):
            exposureBias = bias
        case .interrupted(let reason):
            interruptionMessage = reason
            onInterruption?(reason)
        case .interruptionEnded:
            interruptionMessage = nil
            onInterruptionEnded?()
        case .runtimeError(let description):
            interruptionMessage = description
        case .thermalState(let state):
            thermalState = state
        }
    }

    private func showFocusIndicator(at point: CGPoint, locked: Bool) {
        focusIndicatorHideTask?.cancel()
        focusIndicator = FocusIndicator(viewPoint: point, isLocked: locked)
        guard !locked else { return }
        focusIndicatorHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.focusIndicator = nil
        }
    }

    private func hideFocusIndicator() {
        focusIndicatorHideTask?.cancel()
        focusIndicator = nil
    }
}
