import SwiftUI

/// Posely's capture control: one circle that changes with the shoot.
/// Idle → accent disc ("Start"). Countdown → the number inside a draining ring.
/// Shooting → stop square inside a progress ring. Finished → a brief check.
struct ShootButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mountRotation) private var mountRotation
    let state: ShootState
    let configuration: ShootConfiguration
    let isEnabled: Bool
    let onStart: () -> Void
    let onStop: () -> Void

    private let outer: CGFloat = 96
    private let inner: CGFloat = 78

    var body: some View {
        Button(action: tap) {
            ZStack {
                Circle()
                    .strokeBorder(Theme.textPrimary.opacity(0.35), lineWidth: 2)
                    .frame(width: outer, height: outer)
                ring
                core
                    .rotationEffect(mountRotation)
                    .animation(reduceMotion ? nil : Theme.settle, value: mountRotation)
            }
            .frame(width: outer, height: outer)
            .contentShape(Circle())
        }
        .buttonStyle(.pressable(scale: 0.93))
        .disabled(!isEnabled || isFinishing)
        .opacity(!isEnabled ? 0.4 : (isFinishing ? 0.7 : 1))
        .animation(reduceMotion ? nil : Theme.settle, value: state)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(state.isActive ? "shoot.stop" : "shoot.start")
    }

    private var isFinishing: Bool {
        if case .finishing = state { return true }
        return false
    }

    private func tap() {
        state.isActive ? onStop() : onStart()
    }

    // MARK: Pieces

    @ViewBuilder
    private var ring: some View {
        switch state {
        case .countdown(let remaining):
            let total = max(1, Int(configuration.startDelay.totalSeconds.rounded()))
            Circle()
                .trim(from: 0, to: Double(remaining) / Double(total))
                .stroke(Theme.brandAccent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: outer - 2, height: outer - 2)
                .animation(reduceMotion ? nil : .linear(duration: 1), value: remaining)
        case .shooting(let progress), .paused(let progress, _), .finishing(let progress):
            if let target = progress.target {
                Circle()
                    .trim(from: 0, to: Double(progress.captured) / Double(max(target, 1)))
                    .stroke(Theme.brandAccent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: outer - 2, height: outer - 2)
            } else {
                Circle()
                    .strokeBorder(Theme.destructive.opacity(0.6), lineWidth: 4)
                    .frame(width: outer - 2, height: outer - 2)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var core: some View {
        switch state {
        case .idle:
            Circle().fill(Theme.brandAccent).frame(width: inner, height: inner)
                .overlay {
                    Text("Start")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.onAccent)
                }
        case .countdown(let remaining):
            Circle().fill(Theme.backgroundElevated).frame(width: inner, height: inner)
                .overlay {
                    Text("\(remaining)")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.brandAccent)
                        .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                }
        case .shooting, .paused:
            Circle().fill(Theme.backgroundElevated).frame(width: inner, height: inner)
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Theme.destructive)
                        .frame(width: 30, height: 30)
                }
        case .finishing:
            Circle().fill(Theme.backgroundElevated).frame(width: inner, height: inner)
                .overlay { ProgressView().tint(Theme.textPrimary) }
        case .finished:
            Circle().fill(Theme.backgroundElevated).frame(width: inner, height: inner)
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.keep)
                        .transition(.scale.combined(with: .opacity))
                }
        }
    }

    private var accessibilityLabel: String {
        switch state {
        case .idle: "Start shoot"
        case .countdown(let remaining): "Starting in \(remaining). Double tap to cancel"
        case .shooting, .paused: "Stop shoot"
        case .finishing: "Finishing"
        case .finished: "Shoot finished. Double tap to start again"
        }
    }
}
