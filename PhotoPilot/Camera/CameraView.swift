import SwiftUI
import UIKit

/// The camera screen: dark chrome, 4:3 preview, lens capsule, and (from Phase 2) the
/// shoot controls. Controls stay large because the phone is usually on a tripod.
struct CameraView: View {
    @Environment(AppEnvironment.self) private var environment
    let camera: CameraModel

    @State private var isExposureSliderVisible = false
    @State private var didRestoreLens = false

    private var settings: AppSettings { environment.settings }
    private var shoot: ShootEngine { environment.shoot }
    private var isGridVisible: Bool { settings.showGrid }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                    .frame(height: 44)
                preview
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay { ShootOverlay(state: shoot.state) }
                if isExposureSliderVisible, let range = camera.capabilities?.exposureBiasRange, !shoot.state.isActive {
                    ExposureBiasSlider(bias: camera.exposureBias, range: range) { value in
                        Task { await camera.setExposureBias(value) }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                }
                Spacer(minLength: 8)
                if case .finished(let summary) = shoot.state {
                    ShootSummaryCard(summary: summary) {
                        openSession(summary.sessionID)
                    } onDismiss: {
                        shoot.dismissSummary()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                } else if camera.isPreviewAvailable, !shoot.state.isActive,
                          let capabilities = camera.capabilities, capabilities.presets.count > 1 {
                    LensCapsule(presets: capabilities.presets, current: camera.currentPreset, displayZoom: camera.displayZoom) { preset in
                        Task { await camera.select(preset) }
                    }
                    .padding(.bottom, 12)
                }
                ShootControlsView(camera: camera)
                    .padding(.bottom, 16)
            }
        }
        .task { await camera.activate() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: camera.capabilities) { _, capabilities in restoreLens(capabilities) }
        .onChange(of: camera.currentPreset) { _, preset in
            if settings.rememberLastLens, let preset { settings.lastLensDisplayFactor = preset.displayFactor }
        }
        .onChange(of: shoot.state) { _, state in
            if case .finished(let summary) = state, let id = summary.sessionID, settings.autoOpenSessionAfterShoot {
                openSession(id)
            }
        }
    }

    private func openSession(_ id: UUID?) {
        shoot.dismissSummary()
        guard let id else { return }
        environment.sessionToOpen = id
        environment.selectedTab = .sessions
    }

    /// Re-applies the last used lens once per configuration, when the setting is on.
    private func restoreLens(_ capabilities: CameraCapabilities?) {
        guard !didRestoreLens, settings.rememberLastLens, let capabilities,
              let wanted = settings.lastLensDisplayFactor,
              let preset = capabilities.presets.first(where: { abs($0.displayFactor - wanted) < 0.05 }) else { return }
        didRestoreLens = true
        Task { await camera.select(preset) }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack {
            Button {
                settings.showGrid.toggle()
            } label: {
                Image(systemName: isGridVisible ? "grid" : "grid.circle")
                    .symbolVariant(isGridVisible ? .fill : .none)
            }
            .accessibilityLabel(isGridVisible ? "Hide grid" : "Show grid")
            Spacer()
            statusText
            Spacer()
            Button {
                isExposureSliderVisible.toggle()
            } label: {
                Image(systemName: "plusminus.circle")
                    .symbolVariant(isExposureSliderVisible ? .fill : .none)
            }
            .accessibilityLabel("Exposure compensation")
            .disabled(!camera.isPreviewAvailable)
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private var statusText: some View {
        if let message = camera.interruptionMessage {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.yellow)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if camera.thermalState == .critical {
            Text("Device is hot")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var preview: some View {
        ZStack {
            switch camera.status {
            case .running, .paused:
                CameraPreviewView(
                    source: camera.previewSource,
                    onTap: { device, view in Task { await camera.focus(atDevicePoint: device, viewPoint: view, lock: false) } },
                    onLongPress: { device, view in Task { await camera.focus(atDevicePoint: device, viewPoint: view, lock: true) } },
                    onPinch: { scale, ended in Task { await camera.pinch(scale: scale, ended: ended) } }
                )
                if isGridVisible { GridOverlay() }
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
                Color(white: 0.08)
                ProgressView().tint(.white)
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
        }
        .animation(.easeOut(duration: 0.15), value: camera.focusIndicator)
    }
}

// MARK: - Components

struct LensCapsule: View {
    let presets: [LensPreset]
    let current: LensPreset?
    let displayZoom: Double
    let select: (LensPreset) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(presets) { preset in
                let isCurrent = preset == current
                Button {
                    select(preset)
                } label: {
                    Text(isCurrent ? zoomLabel : preset.label)
                        .font(.system(size: isCurrent ? 14 : 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(isCurrent ? Theme.accent : Color.white)
                        .frame(minWidth: 34, minHeight: 34)
                        .padding(.horizontal, isCurrent ? 6 : 0)
                        .background(isCurrent ? Theme.controlPressed : Theme.control, in: Circle())
                }
                .buttonStyle(.pressable(scale: 0.9))
                .accessibilityLabel("\(preset.label) lens")
            }
        }
        .padding(6)
        .background(.black.opacity(0.45), in: Capsule())
        .animation(Theme.settle, value: current)
    }

    private var zoomLabel: String {
        let digits = displayZoom.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
        return displayZoom.formatted(.number.precision(.fractionLength(digits))) + "×"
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
            .stroke(Color.white.opacity(0.5), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

struct FocusIndicatorView: View {
    let isLocked: Bool

    var body: some View {
        VStack(spacing: 4) {
            Rectangle()
                .strokeBorder(Theme.accent, lineWidth: 1)
                .frame(width: 72, height: 72)
            if isLocked {
                Text("AE/AF LOCK")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .allowsHitTesting(false)
    }
}

struct ExposureBiasSlider: View {
    let bias: Float
    let range: ClosedRange<Float>
    let onChange: (Float) -> Void

    @State private var value: Float = 0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min")
            Slider(value: $value, in: range, step: 0.1) { editing in
                if !editing { onChange(value) }
            }
            .tint(Theme.accent)
            Image(systemName: "sun.max")
            Text(value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())))
                .font(.caption.monospacedDigit())
                .frame(width: 40, alignment: .trailing)
            Button("Reset") {
                value = 0
                onChange(0)
            }
            .font(.caption)
            .disabled(value == 0)
        }
        .foregroundStyle(.white)
        .onAppear { value = bias }
        .onChange(of: bias) { _, new in value = new }
        .onChange(of: value) { _, new in onChange(new) }
    }
}

struct CameraUnavailableView: View {
    let symbol: String
    let title: String
    let message: String
    let showsSettingsLink: Bool

    var body: some View {
        ZStack {
            Color(white: 0.08)
            VStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if showsSettingsLink, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                }
            }
            .padding(24)
        }
    }
}
