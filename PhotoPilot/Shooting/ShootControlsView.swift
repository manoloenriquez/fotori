import SwiftUI

/// "23 / 50", elapsed time, and hints while a shoot is running.
struct ShootProgressView: View {
    let state: ShootState

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            if let progress = state.progress {
                ShotCounter(progress: progress)
                HStack(spacing: Theme.Space.m) {
                    ElapsedTime(since: progress.startedAt)
                    if progress.limitedByDevice {
                        Label("Interval limited by device", systemImage: "tortoise")
                            .font(.caption)
                            .foregroundStyle(Theme.brandAccent)
                    }
                }
                if case .paused(_, let reason) = state {
                    switch reason {
                    case .cameraInterrupted(let message):
                        Text("Paused: \(message)")
                            .font(.footnote)
                            .foregroundStyle(Theme.brandAccent)
                            .multilineTextAlignment(.center)
                    }
                }
                if case .finishing = state {
                    Text("Finishing…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if case .countdown = state {
                Text("Get in position")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(minHeight: 72)
    }
}

struct ShotCounter: View {
    let progress: ShotProgress

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
            Text("\(progress.captured)")
                .font(.cameraValue(40))
                .contentTransition(.numericText())
            if let target = progress.target {
                Text("/ \(target)")
                    .font(.cameraValue(22))
                    .foregroundStyle(Theme.textSecondary)
            }
            if progress.failed > 0 {
                Text("\(progress.failed) failed")
                    .font(.caption)
                    .foregroundStyle(Theme.brandAccent)
                    .padding(.leading, Theme.Space.xs)
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .animation(Theme.quick, value: progress.captured)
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
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// Countdown number centred on the viewfinder; a small "recording" pill while shooting.
struct ShootOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: ShootState

    var body: some View {
        switch state {
        case .countdown(let remaining):
            Text("\(remaining)")
                .font(.countdown)
                .foregroundStyle(Theme.textPrimary)
                .shadow(color: .black.opacity(0.5), radius: 16)
                .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : Theme.settle, value: remaining)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityIdentifier("shoot.countdown")
        case .shooting, .finishing:
            VStack {
                HStack(spacing: 6) {
                    Circle().fill(Theme.destructive).frame(width: 8, height: 8)
                    Text("Shooting")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, Theme.Space.m)
                Spacer()
            }
            .transition(.opacity)
        default:
            EmptyView()
        }
    }
}

/// Shown when a shoot ends (unless the session auto-opens).
struct ShootSummaryCard: View {
    let summary: ShootSummary
    let onView: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Text(headline)
                .font(.headline)
                .multilineTextAlignment(.center)
            if summary.failed > 0 {
                Text("\(summary.failed) capture\(summary.failed == 1 ? "" : "s") failed")
                    .font(.footnote)
                    .foregroundStyle(Theme.brandAccent)
            }
            HStack(spacing: Theme.Space.l) {
                if summary.sessionID != nil {
                    Button("View session", action: onView)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brandAccent)
                        .foregroundStyle(Theme.onAccent)
                        .accessibilityIdentifier("shoot.viewSession")
                }
                Button("Done", action: onDismiss)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("shoot.done")
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity)
        .background(Theme.backgroundElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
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
