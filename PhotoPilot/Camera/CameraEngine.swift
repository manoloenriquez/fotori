import AVFoundation
import Foundation

/// Owns an Objective-C notification observer token and unregisters it on release.
nonisolated private final class NotificationObservation: @unchecked Sendable {
    private let center: NotificationCenter
    private let token: NSObjectProtocol

    init(center: NotificationCenter = .default, token: NSObjectProtocol) {
        self.center = center
        self.token = token
    }

    deinit { center.removeObserver(token) }
}

/// Owns the `AVCaptureSession`. Everything session-related happens inside this actor;
/// SwiftUI only ever talks to `CameraModel`. Lens changes are zoom changes on one virtual
/// device, so switching lenses never rebuilds the session graph.
actor CameraEngine: PhotoCapturing {
    /// The preview layer attaches to the session through this; nothing else leaves the actor.
    nonisolated let previewSource = CameraPreviewSource(session: AVCaptureSession())
    private var session: AVCaptureSession { previewSource.session }
    private let photoOutput = AVCapturePhotoOutput()

    private var configuration: CameraConfiguration
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var position: CameraPosition = .back
    private var presets: [LensPreset] = []
    private var displayMultiplier: Double = 1
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var inFlight: [Int64: PhotoCaptureProcessor] = [:]
    private var continuation: AsyncStream<CameraEvent>.Continuation?
    private var sessionObservations: [NotificationObservation] = []
    private var deviceObservations: [NotificationObservation] = []
    private var focusLockTask: Task<Void, Never>?
    private var isFocusLocked = false
    private var isConfigured = false
    private var stoppedByUs = true

    /// Digital zoom beyond the longest lens is capped here; tripod self-portraits gain
    /// nothing from 15× crops, and quality falls off fast.
    nonisolated static let maxDisplayZoom = 10.0

    init(configuration: CameraConfiguration = CameraConfiguration()) {
        self.configuration = configuration
    }

    // MARK: Events

    /// Single subscriber: calling this twice orphans the first stream.
    func events() -> AsyncStream<CameraEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: CameraEvent.self)
        self.continuation = continuation
        return stream
    }

    private func emit(_ event: CameraEvent) {
        continuation?.yield(event)
    }

    // MARK: Lifecycle

    /// Requests permission, picks the requested camera (falling back to the other side if
    /// that side does not exist), and builds the graph. Safe to call again: it reattaches.
    func configure(position requested: CameraPosition) async throws {
        // Device check first: a camera-less device (or the simulator) must not prompt for access.
        let position = CameraDevices.hasCamera(at: requested) ? requested : requested.toggled
        guard CameraDevices.hasCamera(at: position) else { throw CameraError.noCamera }
        guard await CameraPermissions.requestAccess() else { throw CameraError.permissionDenied }
        guard let device = CameraDevices.device(for: position) else { throw CameraError.noCamera }

        session.beginConfiguration()
        session.sessionPreset = .photo
        do {
            try attach(device: device, position: position)
            if !session.outputs.contains(photoOutput) {
                guard session.canAddOutput(photoOutput) else {
                    throw CameraError.configurationFailed("cannot add photo output")
                }
                session.addOutput(photoOutput)
            }
            configurePhotoOutput()
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()

        if sessionObservations.isEmpty { observeSession() }
        isConfigured = true
        emitConfigured()
        Log.camera.info("configured \(position.rawValue, privacy: .public) device=\(device.localizedName, privacy: .public)")
    }

    func start() {
        guard isConfigured, !session.isRunning else { return }
        stoppedByUs = false
        session.startRunning()
        emit(.running(session.isRunning))
        Log.camera.info("session running=\(self.session.isRunning)")
    }

    func stop() {
        guard session.isRunning else { return }
        stoppedByUs = true
        session.stopRunning()
        emit(.running(false))
    }

    func update(configuration: CameraConfiguration) {
        guard configuration != self.configuration else { return }
        self.configuration = configuration
        guard isConfigured else { return }
        session.beginConfiguration()
        configurePhotoOutput()
        session.commitConfiguration()
        emitConfigured()
    }

    func switchCamera() throws {
        guard isConfigured else { throw CameraError.notConfigured }
        let target = position.toggled
        guard let device = CameraDevices.device(for: target) else { throw CameraError.noCamera }
        session.beginConfiguration()
        do {
            try attach(device: device, position: target)
            configurePhotoOutput()
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()
        emitConfigured()
    }

    // MARK: Graph

    private func attach(device: AVCaptureDevice, position: CameraPosition) throws {
        let newInput = try AVCaptureDeviceInput(device: device)
        let previousInput = input
        if let previousInput { session.removeInput(previousInput) }
        guard session.canAddInput(newInput) else {
            // Keep the session usable with the camera it had.
            if let previousInput, session.canAddInput(previousInput) { session.addInput(previousInput) }
            throw CameraError.configurationFailed("cannot add camera input")
        }
        session.addInput(newInput)
        input = newInput
        self.device = device
        self.position = position
        displayMultiplier = device.displayVideoZoomFactorMultiplier
        presets = CameraDevices.presets(for: device)
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        focusLockTask?.cancel()
        isFocusLocked = false
        observe(device: device)

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        // Start on the 1× lens; on a virtual device that is the wide camera, not the widest constituent.
        let start = presets.first { $0.displayFactor == 1 } ?? presets.first
        if let start { device.videoZoomFactor = CGFloat(start.nativeFactor) }
        applyContinuousFocusAndExposure(on: device)
    }

    private func configurePhotoOutput() {
        guard let device else { return }
        let supported = device.activeFormat.supportedMaxPhotoDimensions
            .map { PixelSize(width: Int($0.width), height: Int($0.height)) }
        if let dims = PhotoFormatSelection.dimensions(from: supported, tier: configuration.resolutionTier) {
            photoOutput.maxPhotoDimensions = CMVideoDimensions(width: Int32(dims.width), height: Int32(dims.height))
        }
        // Order matters: quality prioritization, then zero-shutter-lag, then responsive
        // capture (needs ZSL), then fast-capture prioritization (needs responsive capture).
        photoOutput.maxPhotoQualityPrioritization = .balanced
        photoOutput.isZeroShutterLagEnabled = photoOutput.isZeroShutterLagSupported
        photoOutput.isResponsiveCaptureEnabled = photoOutput.isResponsiveCaptureSupported
        photoOutput.isFastCapturePrioritizationEnabled = photoOutput.isFastCapturePrioritizationSupported
    }

    private var currentCodec: PhotoCodec {
        PhotoFormatSelection.codec(
            preferred: configuration.preferredCodec,
            hevcAvailable: photoOutput.availablePhotoCodecTypes.contains(.hevc)
        )
    }

    private var currentDisplayZoom: Double {
        guard let device else { return 1 }
        return LensPresets.displayFactor(forNative: Double(device.videoZoomFactor), displayMultiplier: displayMultiplier)
    }

    private func preset(matchingDisplay display: Double) -> LensPreset? {
        presets.first { abs($0.displayFactor - display) < 0.05 }
    }

    private func emitConfigured() {
        guard let device else { return }
        let dims = photoOutput.maxPhotoDimensions
        let zoom = currentDisplayZoom
        let capabilities = CameraCapabilities(
            position: position,
            hasFrontCamera: CameraDevices.hasCamera(at: .front),
            hasBackCamera: CameraDevices.hasCamera(at: .back),
            presets: presets,
            currentPreset: preset(matchingDisplay: zoom),
            minDisplayZoom: presets.first?.displayFactor ?? 1,
            maxDisplayZoom: min(
                LensPresets.displayFactor(forNative: Double(device.maxAvailableVideoZoomFactor), displayMultiplier: displayMultiplier),
                Self.maxDisplayZoom
            ),
            codec: currentCodec,
            photoDimensions: dims.width > 0 ? PixelSize(width: Int(dims.width), height: Int(dims.height)) : nil,
            exposureBiasRange: device.minExposureTargetBias...device.maxExposureTargetBias,
            supportsFocusPoint: device.isFocusPointOfInterestSupported,
            supportsExposurePoint: device.isExposurePointOfInterestSupported
        )
        emit(.configured(capabilities))
        emit(.zoomChanged(displayFactor: zoom, preset: capabilities.currentPreset))
        emit(.exposureBiasChanged(device.exposureTargetBias))
    }

    // MARK: Zoom

    func select(preset: LensPreset) throws {
        guard let device else { throw CameraError.notConfigured }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = clampNative(preset.nativeFactor)
        emit(.zoomChanged(displayFactor: preset.displayFactor, preset: preset))
    }

    /// Continuous (pinch) zoom in display units.
    func setDisplayZoom(_ display: Double) throws {
        guard let device else { throw CameraError.notConfigured }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        let native = LensPresets.nativeFactor(forDisplay: display, displayMultiplier: displayMultiplier)
        device.videoZoomFactor = clampNative(native)
        let applied = currentDisplayZoom
        emit(.zoomChanged(displayFactor: applied, preset: preset(matchingDisplay: applied)))
    }

    private func clampNative(_ native: Double) -> CGFloat {
        guard let device else { return 1 }
        let minNative = Double(device.minAvailableVideoZoomFactor)
        let maxNative = min(
            Double(device.maxAvailableVideoZoomFactor),
            LensPresets.nativeFactor(forDisplay: Self.maxDisplayZoom, displayMultiplier: displayMultiplier)
        )
        return CGFloat(min(max(native, minNative), max(minNative, maxNative)))
    }

    /// Continue Shoot: return to the camera side and display zoom of the shoot's last photo.
    func restore(position target: CameraPosition, displayZoom: Double?) throws {
        guard isConfigured else { throw CameraError.notConfigured }
        if target != position, CameraDevices.hasCamera(at: target) {
            try switchCamera()
        }
        if let displayZoom {
            try setDisplayZoom(displayZoom)
        }
    }

    // MARK: Focus and exposure

    /// Tap: single-shot focus and exposure at the point, Apple-Camera style; the device
    /// returns to continuous mode when the subject area changes. Long press (`lock`):
    /// the same, then locks both once the single-shot pass has settled.
    func focus(at devicePoint: CGPoint, lock: Bool) throws {
        guard let device else { throw CameraError.notConfigured }
        focusLockTask?.cancel()
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
            device.focusPointOfInterest = devicePoint
            device.focusMode = .autoFocus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
            device.exposurePointOfInterest = devicePoint
            device.exposureMode = .autoExpose
        }
        device.isSubjectAreaChangeMonitoringEnabled = !lock
        isFocusLocked = lock
        emit(.focusChanged(FocusState(devicePoint: devicePoint, isLocked: lock)))
        if lock {
            focusLockTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                await self?.applyLock()
            }
        }
    }

    private func applyLock() {
        guard isFocusLocked, let device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
        } catch {
            Log.camera.error("lock failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func resetFocus() {
        guard let device else { return }
        focusLockTask?.cancel()
        isFocusLocked = false
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            applyContinuousFocusAndExposure(on: device)
        } catch {
            Log.camera.error("reset focus failed: \(error.localizedDescription, privacy: .public)")
        }
        emit(.focusChanged(nil))
    }

    /// Caller must hold the configuration lock.
    private func applyContinuousFocusAndExposure(on device: AVCaptureDevice) {
        let center = CGPoint(x: 0.5, y: 0.5)
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusPointOfInterest = center
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposurePointOfInterest = center
            device.exposureMode = .continuousAutoExposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
    }

    func setExposureBias(_ bias: Float) throws {
        guard let device else { throw CameraError.notConfigured }
        let clamped = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.setExposureTargetBias(clamped)
        emit(.exposureBiasChanged(clamped))
    }

    // MARK: Capture

    func capture(_ request: CaptureRequest) async -> Result<CapturedPhoto, any Error> {
        guard isConfigured, let device, let connection = photoOutput.connection(with: .video) else {
            return .failure(CameraError.notConfigured)
        }
        guard session.isRunning else { return .failure(CameraError.captureFailed("camera is not running")) }

        let codec = currentCodec
        let settings = codec == .heif
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            : AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        settings.photoQualityPrioritization = request.prioritizeSpeed ? .speed : .balanced
        if photoOutput.supportedFlashModes.contains(.off) { settings.flashMode = .off }
        // Setting this when unsupported throws inside capturePhoto, so always check first.
        let suppressShutter = request.suppressShutterSound && photoOutput.isShutterSoundSuppressionSupported
        if suppressShutter { settings.isShutterSoundSuppressionEnabled = true }

        // Orientation follows the physical device at this instant; the UI stays portrait.
        if let coordinator = rotationCoordinator {
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = position == .front && request.mirrorFrontPhotos
        }
        _ = device

        let displayZoom = currentDisplayZoom
        let lensLabel = preset(matchingDisplay: displayZoom)?.label
            ?? displayZoom.formatted(.number.precision(.fractionLength(1))) + "×"
        let position = position
        return await withCheckedContinuation { continuation in
            let processor = PhotoCaptureProcessor(
                codec: codec,
                position: position,
                lensLabel: lensLabel,
                lensDisplayFactor: displayZoom,
                shutterSoundSuppressed: suppressShutter,
                completion: { result in continuation.resume(returning: result) },
                finished: { [weak self] id in Task { await self?.forget(captureID: id) } }
            )
            inFlight[settings.uniqueID] = processor
            photoOutput.capturePhoto(with: settings, delegate: processor)
        }
    }

    private func forget(captureID: Int64) {
        inFlight[captureID] = nil
    }

    // MARK: Notifications

    private func observeSession() {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ handler: @escaping @Sendable (Notification) -> Void) {
            let token = center.addObserver(forName: name, object: session, queue: nil) { note in handler(note) }
            sessionObservations.append(NotificationObservation(center: center, token: token))
        }
        observe(AVCaptureSession.wasInterruptedNotification) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
                .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            Task { await self?.handleInterruption(reason) }
        }
        observe(AVCaptureSession.interruptionEndedNotification) { [weak self] _ in
            Task { await self?.handleInterruptionEnded() }
        }
        observe(AVCaptureSession.runtimeErrorNotification) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            Task { await self?.handleRuntimeError(error) }
        }
        let thermal = center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            let state = ProcessInfo.processInfo.thermalState
            Task { await self?.emit(.thermalState(state)) }
        }
        sessionObservations.append(NotificationObservation(center: center, token: thermal))
    }

    private func observe(device: AVCaptureDevice) {
        deviceObservations.removeAll()
        let center = NotificationCenter.default
        let subject = center.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: device, queue: nil) { [weak self] _ in
            Task { await self?.handleSubjectAreaChange() }
        }
        let disconnected = center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
            Task { await self?.emit(.runtimeError("The camera was disconnected.")) }
        }
        deviceObservations = [subject, disconnected].map { NotificationObservation(center: center, token: $0) }
    }

    private func handleSubjectAreaChange() {
        guard !isFocusLocked else { return }
        resetFocus()
    }

    private func handleInterruption(_ reason: AVCaptureSession.InterruptionReason?) {
        let message: String = switch reason {
        case .videoDeviceNotAvailableInBackground: "Camera paused while the app is in the background."
        case .audioDeviceInUseByAnotherClient, .videoDeviceInUseByAnotherClient: "The camera is being used by another app."
        case .videoDeviceNotAvailableWithMultipleForegroundApps: "The camera is unavailable in Split View."
        case .videoDeviceNotAvailableDueToSystemPressure: "Camera paused because the device is too hot."
        case .sensitiveContentMitigationActivated: "Camera paused by a system content restriction."
        default: "The camera was interrupted."
        }
        Log.camera.notice("interrupted: \(message, privacy: .public)")
        emit(.interrupted(reason: message))
    }

    private func handleInterruptionEnded() {
        Log.camera.notice("interruption ended")
        emit(.interruptionEnded)
    }

    private func handleRuntimeError(_ error: AVError?) {
        let description = error?.localizedDescription ?? "Unknown camera error"
        Log.camera.error("runtime error: \(description, privacy: .public)")
        if error?.code == .mediaServicesWereReset, !stoppedByUs, !session.isRunning {
            session.startRunning()
            emit(.running(session.isRunning))
            return
        }
        emit(.runtimeError(description))
    }
}
