import SwiftUI

/// Bottom third of the camera screen: configuration chips and the big Start / Stop.
struct ShootControlsView: View {
    @Environment(AppEnvironment.self) private var environment
    let camera: CameraModel

    @State private var isConfiguring = false
    @State private var startError: String?
    @State private var startCount = 0

    private var shoot: ShootEngine { environment.shoot }
    private var settings: AppSettings { environment.settings }

    private var canStart: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        camera.isPreviewAvailable
        #endif
    }

    var body: some View {
        VStack(spacing: 14) {
            switch shoot.state {
            case .idle, .finished:
                idleControls
            case .countdown:
                countdownControls
            case .shooting(let progress):
                shootingControls(progress)
            case .paused(let progress, let reason):
                pausedControls(progress, reason: reason)
            case .finishing(let progress):
                finishingControls(progress)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .sheet(isPresented: $isConfiguring) {
            @Bindable var settings = settings
            ShootConfigurationSheet(configuration: $settings.shootConfiguration)
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.surface)   // solid: the yellow Start button must not bleed through
        }
        .alert("Can't start", isPresented: Binding(get: { startError != nil }, set: { if !$0 { startError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(startError ?? "")
        }
    }

    // MARK: Idle

    private var idleControls: some View {
        VStack(spacing: 16) {
            ConfigurationChips(configuration: settings.shootConfiguration) { isConfiguring = true }
                .disabled(shoot.state.isActive)
            HStack {
                Color.clear.frame(width: 52, height: 52)
                Spacer()
                Button(action: start) {
                    Text("Start")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 92, height: 92)
                        .background(Theme.accent, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 3).padding(-5))
                }
                .buttonStyle(.pressable(scale: 0.92))
                .sensoryFeedback(.impact(weight: .medium), trigger: startCount)
                .disabled(!canStart)
                .opacity(canStart ? 1 : 0.4)
                .accessibilityIdentifier("shoot.start")
                Spacer()
                switchCameraButton
            }
        }
    }

    private var switchCameraButton: some View {
        Button {
            Task { await camera.switchCamera() }
        } label: {
            Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90.camera")
                .font(.title2)
                .frame(width: 52, height: 52)
                .background(Theme.control, in: Circle())
        }
        .buttonStyle(.pressable)
        .foregroundStyle(.white)
        .disabled(!camera.canSwitchCamera || !camera.isPreviewAvailable)
        .opacity(camera.canSwitchCamera && camera.isPreviewAvailable ? 1 : 0.35)
        .accessibilityLabel("Switch camera")
    }

    private func start() {
        do {
            try shoot.start(settings.shootConfiguration, mirrorFrontPhotos: settings.mirrorFrontPhotos)
            startCount += 1
        } catch {
            startError = error.localizedDescription
        }
    }

    // MARK: Countdown

    private var countdownControls: some View {
        VStack(spacing: 12) {
            Text("Get ready")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            StopButton(title: "Cancel") { shoot.stop() }
        }
    }

    // MARK: Shooting

    private func shootingControls(_ progress: ShotProgress) -> some View {
        VStack(spacing: 10) {
            ShotCounter(progress: progress)
            HStack(spacing: 12) {
                ElapsedTime(since: progress.startedAt)
                if progress.limitedByDevice {
                    Label("Interval limited by device", systemImage: "tortoise")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            StopButton(title: "Stop") { shoot.stop() }
        }
    }

    private func pausedControls(_ progress: ShotProgress, reason: PauseReason) -> some View {
        VStack(spacing: 10) {
            ShotCounter(progress: progress)
            switch reason {
            case .cameraInterrupted(let message):
                Text("Paused: \(message)")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 24) {
                Button("Resume") { shoot.resume() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
                StopButton(title: "Stop") { shoot.stop() }
            }
        }
    }

    private func finishingControls(_ progress: ShotProgress) -> some View {
        VStack(spacing: 10) {
            ShotCounter(progress: progress)
            HStack(spacing: 8) {
                ProgressView().tint(.white)
                Text("Finishing…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}

// MARK: - Pieces

struct ConfigurationChips: View {
    let configuration: ShootConfiguration
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                chip("timer", configuration.startDelay == .zero ? "No delay" : configuration.startDelay.shortLabel + " delay")
                chip("metronome", configuration.interval == .zero ? "Fastest" : "Every " + configuration.interval.shortLabel)
                chip("photo.on.rectangle", configuration.shotCount.map { "\($0) shots" } ?? "Unlimited")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white)
        }
        .buttonStyle(.pressable(scale: 0.98))
        .accessibilityIdentifier("shoot.configure")
        .accessibilityLabel("Shoot settings")
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.control, in: Capsule())
    }
}

struct ShotCounter: View {
    let progress: ShotProgress

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(progress.captured)")
                .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            if let target = progress.target {
                Text("/ \(target)")
                    .font(.system(size: 24, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
            if progress.failed > 0 {
                Text("\(progress.failed) failed")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, 6)
            }
        }
        .foregroundStyle(.white)
        .accessibilityIdentifier("shoot.counter")
        .accessibilityLabel(progress.target.map { "\(progress.captured) of \($0)" } ?? "\(progress.captured) photos")
    }
}

struct ElapsedTime: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

struct StopButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.red)
                    .frame(width: 30, height: 30)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 92, height: 92)
            .background(Theme.control, in: Circle())
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityIdentifier("shoot.stop")
        .accessibilityLabel(title)
    }
}

/// Big number on the preview during the countdown; live counter pill while shooting.
struct ShootOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: ShootState

    var body: some View {
        switch state {
        case .countdown(let remaining):
            Text("\(remaining)")
                .font(.system(size: 160, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(radius: 12)
                .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy, value: remaining)
                .accessibilityIdentifier("shoot.countdown")
        case .shooting, .finishing:
            VStack {
                HStack {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                    Text("Shooting")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.5), in: Capsule())
                .padding(.top, 12)
                Spacer()
            }
        default:
            EmptyView()
        }
    }
}

/// Summary shown when a shoot ends (unless the session auto-opens).
struct ShootSummaryCard: View {
    let summary: ShootSummary
    let onView: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(headline)
                .font(.headline)
            if summary.failed > 0 {
                Text("\(summary.failed) capture\(summary.failed == 1 ? "" : "s") failed")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 16) {
                if summary.sessionID != nil {
                    Button("View session", action: onView)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .foregroundStyle(Theme.onAccent)
                        .accessibilityIdentifier("shoot.viewSession")
                }
                Button("Done", action: onDismiss)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("shoot.done")
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Theme.control, in: RoundedRectangle(cornerRadius: 16))
    }

    private var headline: String {
        switch summary.endReason {
        case .countReached, .stoppedByUser:
            summary.captured == 0 ? "No photos taken" : "\(summary.captured) photo\(summary.captured == 1 ? "" : "s") captured"
        case .backgrounded:
            "Shoot ended — app went to the background (\(summary.captured) captured)"
        case .tooManyFailures:
            "Shoot stopped — the camera kept failing (\(summary.captured) captured)"
        case .storageFull:
            "Shoot stopped — storage is full (\(summary.captured) captured)"
        case .sessionDeleted:
            "Shoot stopped — the session was deleted"
        }
    }
}
