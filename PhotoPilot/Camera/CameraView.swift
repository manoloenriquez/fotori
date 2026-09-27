import SwiftUI
import UIKit

/// The viewfinder is the screen. Minimal floating controls on it; the lens selector at
/// its lower edge; presets, the three shoot values and the shoot button below. When a
/// shoot starts, everything but the viewfinder, progress and Stop fades away and the
/// tab bar hides.
struct CameraView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let camera: CameraModel

    @State private var editingParameter: ShootParameter?
    @State private var showingOptions = false
    @State private var didRestoreLens = false
    @State private var startError: String?
    @State private var mount = MountOrientationObserver()

    private var settings: AppSettings { environment.settings }
    private var shoot: ShootEngine { environment.shoot }
    private var isShooting: Bool { shoot.state.isActive }
    private var continuingSession: Session? { environment.continuingSessionID.flatMap { environment.library.session($0) } }
    /// The distance-view content for the current state (nil when idle or after a cancelled countdown).
    private var status: ShootStatusContent? { ShootStatusContent.make(state: shoot.state, configuration: settings.shootConfiguration) }
    /// Landscape tripod: status moves onto the viewfinder, rotated to read upright.
    private var statusOnViewfinder: Bool { mount.orientation.isLandscape }
    /// Idle cluster (presets, values, shoot button) plus the tab bar's room.
    private static let reservedBelowViewfinder: CGFloat = 300

    var body: some View {
        GeometryReader { proxy in
            // The viewfinder keeps one size whether or not the tab bar is showing, so
            // starting a shoot never makes the picture jump.
            let stableHeight = proxy.size.height + proxy.safeAreaInsets.bottom
            let viewfinderHeight = min(proxy.size.width * 4 / 3, stableHeight - Self.reservedBelowViewfinder)
            ZStack {
                Theme.backgroundPrimary.ignoresSafeArea()
                CapturePulse(count: shoot.state.progress?.captured ?? 0, isEnabled: camera.position == .back)
                VStack(spacing: 0) {
                    viewfinder
                        .frame(width: viewfinderHeight * 3 / 4, height: viewfinderHeight)
                        .clipped()
                        .overlay(alignment: .top) { topControls }
                        .overlay(alignment: .bottom) { lensSelectorAndHint }
                        .padding(.top, Theme.Space.xs)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: Theme.Space.s)
                    bottomCluster
                        .padding(.bottom, Theme.Space.m)
                }
            }
        }
        .environment(\.mountRotation, mount.orientation.contentRotation)
        .toolbarVisibility(isShooting ? .hidden : .visible, for: .tabBar)
        .animation(reduceMotion ? nil : Theme.settle, value: isShooting)
        .task { await camera.activate() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            mount.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            mount.stop()
        }
        .onChange(of: camera.capabilities) { _, capabilities in restoreLens(capabilities) }
        .onChange(of: camera.currentPreset) { _, preset in
            if settings.rememberLastLens, let preset { settings.lastLensDisplayFactor = preset.displayFactor }
        }
        .onChange(of: shoot.state) { _, state in
            guard case .finished(let summary) = state else { return }
            environment.cancelContinue()
            if summary.captured > 0 { settings.hasCompletedFirstShoot = true }
            // A countdown the user cancelled at the phone needs no completion state.
            if ShootStatusContent.finished(summary) == nil { shoot.dismissSummary() }
        }
        .task(id: shoot.state) { await autoOpenAfterCompletion() }
        .sheet(item: $editingParameter) { parameter in
            @Bindable var settings = settings
            ShootParameterSheet(parameter: parameter, configuration: $settings.shootConfiguration)
        }
        .sheet(isPresented: $showingOptions) {
            CameraOptionsSheet(camera: camera)
        }
        .alert("Can't start", isPresented: Binding(get: { startError != nil }, set: { if !$0 { startError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(startError ?? "")
        }
    }

    // MARK: Viewfinder

    @ViewBuilder
    private var viewfinder: some View {
        ZStack {
            switch camera.status {
            case .running, .paused:
                CameraPreviewView(
                    source: camera.previewSource,
                    onTap: { device, view in Task { await camera.focus(atDevicePoint: device, viewPoint: view, lock: false) } },
                    onLongPress: { device, view in Task { await camera.focus(atDevicePoint: device, viewPoint: view, lock: true) } },
                    onPinch: { scale, ended in Task { await camera.pinch(scale: scale, ended: ended) } }
                )
                if settings.showGrid { GridOverlay() }
                if let indicator = camera.focusIndicator {
                    FocusIndicatorView(isLocked: indicator.isLocked)
                        .position(indicator.viewPoint)
                        .transition(.opacity)
                }
                if camera.status == .paused {
                    Color.black.opacity(0.6)
                    ProgressView().tint(.white)
                }
            case .starting:
                Theme.backgroundElevated
                ProgressView().tint(.white)
            case .permissionNeeded:
                CameraPermissionPrimer { Task { await camera.requestAccess() } }
            case .denied:
                CameraUnavailableView(
                    symbol: "camera.fill",
                    title: "Camera access is off",
                    message: "PhotoPilot needs the camera to take your photos. Turn it on in Settings.",
                    showsSettingsLink: true
                )
            case .unavailable(let message):
                CameraUnavailableView(symbol: "camera.metering.unknown", title: "No camera", message: message, showsSettingsLink: false)
            case .failed(let message):
                CameraUnavailableView(symbol: "exclamationmark.triangle", title: "Camera error", message: message, showsSettingsLink: false)
            }
            ShootOverlay(state: shoot.state, rotation: mount.orientation.contentRotation)
            if statusOnViewfinder, let status, status.kind != .countdown {
                ShootStatusPlate(content: status, rotation: mount.orientation.contentRotation, compact: true)
                    .padding(Theme.Space.xl)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.Radius.large))
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: camera.focusIndicator)
    }

    private var topControls: some View {
        HStack {
            CameraControlButton(symbol: "grid", label: settings.showGrid ? "Hide grid" : "Show grid", isActive: settings.showGrid) {
                settings.showGrid.toggle()
            }
            Spacer()
            if camera.interruptionMessage == nil, camera.thermalState != .critical, let session = continuingSession {
                continuePill(session)
            } else {
                statusText
            }
            Spacer()
            ShootAudioMenu()
            CameraControlButton(symbol: "slider.horizontal.3", label: "Camera options", identifier: "camera.options") {
                showingOptions = true
            }
            .disabled(!camera.isPreviewAvailable)
            .opacity(camera.isPreviewAvailable ? 1 : 0.4)
        }
        .padding(Theme.Space.m)
        .opacity(isShooting ? 0 : 1)
        .allowsHitTesting(!isShooting)
    }

    @ViewBuilder
    private var statusText: some View {
        if let message = camera.interruptionMessage {
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.brandAccent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, Theme.Space.s)
                .background(.ultraThinMaterial, in: Capsule())
        } else if camera.thermalState == .critical {
            Label("Device is hot", systemImage: "thermometer.high")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.brandAccent)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, Theme.Space.s)
                .background(.ultraThinMaterial, in: Capsule())
        }
    }

    private func continuePill(_ session: Session) -> some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(Theme.brandAccent)
            VStack(alignment: .leading, spacing: 0) {
                Text("Adding to")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(session.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }
            Button {
                environment.cancelContinue()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Start a new shoot instead")
            .accessibilityIdentifier("continue.cancel")
        }
        .padding(.leading, Theme.Space.m)
        .padding(.trailing, Theme.Space.xs)
        .padding(.vertical, Theme.Space.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("continue.pill")
    }

    @ViewBuilder
    private var lensSelectorAndHint: some View {
        VStack(spacing: Theme.Space.s) {
            if !settings.hasCompletedFirstShoot, shoot.state == .idle {
                Text(firstShootHint)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.vertical, Theme.Space.s)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                    .padding(.horizontal, Theme.Space.xl)
                    .transition(.opacity)
                    .accessibilityIdentifier("camera.firstShootHint")
            }
            lensSelector
        }
        .padding(.bottom, Theme.Space.m)
    }

    /// "After you tap Start you'll have 10 s to get into position. PhotoPilot takes 25 photos."
    private var firstShootHint: String {
        let configuration = settings.shootConfiguration
        let delay = configuration.startDelay == .zero
            ? "Shooting starts as soon as you tap Start."
            : "After you tap Start you'll have \(configuration.startDelay.shortLabel) to get into position."
        let shots = configuration.shotCount.map { "PhotoPilot then takes \($0) photos." } ?? "PhotoPilot keeps taking photos until you tap Stop."
        return delay + " " + shots
    }

    @ViewBuilder
    private var lensSelector: some View {
        if camera.isPreviewAvailable, let capabilities = camera.capabilities, capabilities.presets.count > 1 {
            LensSelector(presets: capabilities.presets, current: camera.currentPreset, displayZoom: camera.displayZoom) { preset in
                Haptics.selection()
                Task { await camera.select(preset) }
            }
            .opacity(isShooting ? 0 : 1)
            .allowsHitTesting(!isShooting)
        }
    }

    // MARK: Bottom cluster

    @ViewBuilder
    private var bottomCluster: some View {
        VStack(spacing: Theme.Space.l) {
            // Landscape: the rotated plate / countdown numeral on the viewfinder carries it all.
            if let status, !statusOnViewfinder {
                // Countdown numeral lives on the viewfinder; the plate below explains it.
                ShootStatusPlate(content: status, compact: status.kind == .countdown)
                    .transition(.opacity)
            } else if status == nil {
                presetsRow
                    .transition(.opacity)
                parametersRow
                    .transition(.opacity)
            }
            if case .finished(let summary) = shoot.state {
                finishedActions(summary)
            } else {
                HStack {
                    Color.clear.frame(width: Theme.touchTarget, height: Theme.touchTarget)
                    Spacer()
                    ShootButton(
                        state: shoot.state,
                        configuration: settings.shootConfiguration,
                        isEnabled: canStart || isShooting,
                        onStart: start,
                        onStop: stop
                    )
                    Spacer()
                    CameraControlButton(symbol: "arrow.trianglehead.2.clockwise.rotate.90.camera", label: "Switch camera", size: Theme.touchTarget, identifier: "camera.flip") {
                        Haptics.selection()
                        Task { await camera.switchCamera() }
                    }
                    .disabled(!camera.canSwitchCamera || !camera.isPreviewAvailable || isShooting)
                    .opacity(isShooting ? 0 : (camera.canSwitchCamera && camera.isPreviewAvailable ? 1 : 0.3))
                }
                .padding(.horizontal, Theme.Space.xxl)
            }
        }
    }

    /// After a shoot: acknowledge it, or go straight to the photos. A normal finish also
    /// opens the shoot on its own after a few seconds (setting); a failure waits for the user.
    private func finishedActions(_ summary: ShootSummary) -> some View {
        HStack(spacing: Theme.Space.m) {
            Button {
                shoot.dismissSummary()
            } label: {
                Text("Done")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.bordered)
            .tint(Theme.textPrimary)
            .accessibilityIdentifier("shoot.done")
            if summary.sessionID != nil {
                Button {
                    openSession(summary.sessionID)
                } label: {
                    Text("View shoot")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brandAccent)
                .foregroundStyle(Theme.onAccent)
                .accessibilityIdentifier("shoot.viewSession")
            }
        }
        .padding(.horizontal, Theme.Space.xl)
        .frame(minHeight: 96)
        .transition(.opacity)
    }

    /// Holds the DONE state long enough to be seen from a distance, then opens the shoot.
    private func autoOpenAfterCompletion() async {
        guard case .finished(let summary) = shoot.state, let id = summary.sessionID,
              !summary.isFailure, summary.endReason != .backgrounded,
              settings.autoOpenSessionAfterShoot else { return }
        try? await Task.sleep(for: Self.completionHold)
        guard !Task.isCancelled, case .finished = shoot.state, environment.selectedTab == .camera else { return }
        openSession(id)
    }

    static let completionHold: Duration = .seconds(4)

    private var presetsRow: some View {
        let current = ShootPreset.matching(settings.shootConfiguration)
        return HStack(spacing: 0) {
            ForEach(ShootPreset.allCases) { preset in
                Button {
                    guard preset != .custom, let configuration = preset.configuration else { return }
                    Haptics.selection()
                    withAnimation(Theme.quick) { settings.shootConfiguration = configuration }
                } label: {
                    Text(preset.title)
                        .font(.subheadline.weight(preset == current ? .semibold : .regular))
                        .foregroundStyle(preset == current ? Theme.brandAccent : Theme.textSecondary)
                        .frame(minWidth: 64, minHeight: 36)
                        .padding(.horizontal, Theme.Space.xs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.95))
                .disabled(preset == .custom)
                .accessibilityAddTraits(preset == current ? .isSelected : [])
                .accessibilityIdentifier("shoot.preset.\(preset.rawValue)")
            }
        }
        .padding(.horizontal, Theme.Space.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .animation(reduceMotion ? nil : Theme.quick, value: current)
    }

    private var parametersRow: some View {
        let configuration = settings.shootConfiguration
        return HStack(spacing: Theme.Space.m) {
            ShootParameterControl(value: configuration.value(for: .delay), label: "Delay", identifier: "shoot.delay") { editingParameter = .delay }
            ShootParameterControl(value: configuration.value(for: .interval), label: "Interval", identifier: "shoot.interval") { editingParameter = .interval }
            ShootParameterControl(value: configuration.value(for: .shots), label: "Shots", identifier: "shoot.shots") { editingParameter = .shots }
        }
        .animation(reduceMotion ? nil : Theme.quick, value: configuration)
    }

    // MARK: Actions

    private var canStart: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        camera.isPreviewAvailable
        #endif
    }

    private func start() {
        do {
            if let id = environment.continuingSessionID, environment.library.session(id) == nil {
                environment.cancelContinue()   // the shoot was deleted meanwhile
            }
            try shoot.start(settings.shootConfiguration, continuing: environment.continuingSessionID,
                            mirrorFrontPhotos: settings.mirrorFrontPhotos,
                            // Suppress iOS's shutter when our tick replaces it, or when the user chose
                            // Silent. Voice-only keeps the system shutter as the per-photo cue.
                            suppressShutterSound: settings.countdownSounds || settings.shootAudio == .silent)
            Haptics.shoot()
        } catch {
            Haptics.warning()
            startError = error.localizedDescription
        }
    }

    private func stop() {
        Haptics.stop()
        shoot.stop()
    }

    private func openSession(_ id: UUID?) {
        shoot.dismissSummary()
        guard let id else { return }
        environment.sessionToOpen = id
        environment.selectedTab = .sessions
    }

    private func restoreLens(_ capabilities: CameraCapabilities?) {
        guard !didRestoreLens, settings.rememberLastLens, let capabilities,
              let wanted = settings.lastLensDisplayFactor,
              let preset = capabilities.presets.first(where: { abs($0.displayFactor - wanted) < 0.05 }) else { return }
        didRestoreLens = true
        Task { await camera.select(preset) }
    }
}

// MARK: - Components

/// Apple-Camera-style lens selector: only the lenses this phone has; the current one is
/// larger and shows the live zoom value while pinching.
struct LensSelector: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mountRotation) private var mountRotation
    let presets: [LensPreset]
    let current: LensPreset?
    let displayZoom: Double
    let select: (LensPreset) -> Void

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(presets) { preset in
                let isCurrent = preset == current
                Button {
                    select(preset)
                } label: {
                    Text(isCurrent ? zoomLabel : preset.compactLabel)
                        .font(.system(size: isCurrent ? 14 : 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isCurrent ? Theme.brandAccent : Theme.textPrimary)
                        .rotationEffect(mountRotation)
                        .animation(reduceMotion ? nil : Theme.settle, value: mountRotation)
                        .frame(minWidth: 34, minHeight: 34)
                        .padding(.horizontal, isCurrent ? Theme.Space.s : 0)
                        .background(isCurrent ? Theme.controlActive : Color.clear, in: Circle())
                }
                .buttonStyle(.pressable(scale: 0.9))
                .accessibilityLabel("\(preset.label) lens")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .padding(Theme.Space.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .animation(reduceMotion ? nil : Theme.settle, value: current)
    }

    private var zoomLabel: String {
        let digits = displayZoom.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
        return displayZoom.formatted(.number.precision(.fractionLength(digits))) + "×"
    }
}

private extension LensPreset {
    /// "0.5", "1×", "2", "5": the 1× carries the mark, the others just the number.
    var compactLabel: String {
        displayFactor == 1 ? "1×" : displayFactor.formatted(.number.precision(.fractionLength(displayFactor.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1)))
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let w = proxy.size.width, h = proxy.size.height
                for i in 1...2 {
                    path.move(to: CGPoint(x: w * CGFloat(i) / 3, y: 0))
                    path.addLine(to: CGPoint(x: w * CGFloat(i) / 3, y: h))
                    path.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 3))
                    path.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 3))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

struct FocusIndicatorView: View {
    let isLocked: Bool

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            Rectangle()
                .strokeBorder(Theme.brandAccent, lineWidth: 1)
                .frame(width: 72, height: 72)
            if isLocked {
                Text("AE/AF LOCK")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.brandAccent, in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Explains the camera permission before the system asks.
struct CameraPermissionPrimer: View {
    let allow: () -> Void

    var body: some View {
        ZStack {
            Theme.backgroundElevated
            VStack(spacing: Theme.Space.m) {
                Image(systemName: "camera")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Theme.textSecondary)
                Text("Allow camera access")
                    .font(.title3.weight(.semibold))
                Text("PhotoPilot takes your photos with the camera. They stay on this phone until you export them.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Continue", action: allow)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandAccent)
                    .foregroundStyle(Theme.onAccent)
                    .padding(.top, Theme.Space.xs)
                    .accessibilityIdentifier("camera.allow")
            }
            .padding(Theme.Space.xxl)
        }
    }
}

struct CameraUnavailableView: View {
    let symbol: String
    let title: String
    let message: String
    let showsSettingsLink: Bool

    var body: some View {
        ZStack {
            Theme.backgroundElevated
            VStack(spacing: Theme.Space.m) {
                Image(systemName: symbol)
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Theme.textSecondary)
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                if showsSettingsLink, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brandAccent)
                        .foregroundStyle(Theme.onAccent)
                        .padding(.top, Theme.Space.xs)
                }
            }
            .padding(Theme.Space.xl)
        }
    }
}

/// Secondary camera controls, out of the way of the main screen.
struct CameraOptionsSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let camera: CameraModel

    var body: some View {
        @Bindable var settings = environment.settings
        NavigationStack {
            Form {
                if let range = camera.capabilities?.exposureBiasRange {
                    Section("Exposure") {
                        ExposureBiasSlider(bias: camera.exposureBias, range: range) { value in
                            Task { await camera.setExposureBias(value) }
                        }
                    }
                }
                Section("Camera") {
                    Toggle("Grid", isOn: $settings.showGrid)
                    Toggle("Mirror front camera photos", isOn: $settings.mirrorFrontPhotos)
                    Picker("Format", selection: $settings.photoCodec) {
                        ForEach(PhotoCodec.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Resolution", selection: $settings.resolutionTier) {
                        Text("Standard").tag(ResolutionTier.standard)
                        Text("High").tag(ResolutionTier.high)
                        Text("Maximum").tag(ResolutionTier.maximum)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundElevated)
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .presentationBackground(Theme.backgroundElevated)
        .onChange(of: settings.cameraConfiguration) { _, configuration in
            Task { await camera.apply(configuration: configuration) }
        }
    }
}

struct ExposureBiasSlider: View {
    let bias: Float
    let range: ClosedRange<Float>
    let onChange: (Float) -> Void

    @State private var value: Float = 0

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "sun.min")
            Slider(value: $value, in: range, step: 0.1)
                .tint(Theme.brandAccent)
            Image(systemName: "sun.max")
            Text(value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())))
                .font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
            Button("Reset") { value = 0 }
                .font(.caption)
                .disabled(value == 0)
        }
        .onAppear { value = bias }
        .onChange(of: bias) { _, new in value = new }
        .onChange(of: value) { _, new in onChange(new) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Exposure compensation")
    }
}

/// Quick audio control on the viewfinder: the user is standing at the phone in a quiet
/// place and shouldn't have to go to Settings. Maps onto the two feedback settings.
struct ShootAudioMenu: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.mountRotation) private var mountRotation

    var body: some View {
        let settings = environment.settings
        Menu {
            Picker("Shoot audio", selection: Binding(get: { settings.shootAudio }, set: { settings.shootAudio = $0; Haptics.selection() })) {
                ForEach(AppSettings.ShootAudio.allCases) { mode in
                    Label {
                        Text(mode.title)
                        Text(mode.subtitle)
                    } icon: {
                        Image(systemName: mode.symbol)
                    }
                    .tag(mode)
                }
            }
        } label: {
            Image(systemName: settings.shootAudio.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(settings.shootAudio == .silent ? Theme.brandAccent : Theme.textPrimary)
                .rotationEffect(mountRotation)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Shoot audio: \(settings.shootAudio.title)")
        .accessibilityIdentifier("camera.audio")
    }
}
