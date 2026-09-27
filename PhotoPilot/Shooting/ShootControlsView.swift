import SwiftUI

/// What the distance view says for a shoot state. Pure, so the wording is unit-tested.
nonisolated struct ShootStatusContent: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case countdown, shooting, paused, finishing, done, stopped }

    let kind: Kind
    /// Tracked caps, readable at 3 m: GET READY, SHOOTING, DONE, SHOOT STOPPED.
    let title: String
    /// The big number, if any.
    let value: String?
    /// Beside the number: "/ 25", "photos".
    let unit: String?
    /// One short line: "13 s left", "Storage full", "50 in this shoot".
    let detail: String?

    static func make(state: ShootState, configuration: ShootConfiguration) -> ShootStatusContent? {
        switch state {
        case .idle:
            return nil
        case .countdown:
            let shots = configuration.shotCount.map { "\($0) photos" } ?? "Photos until you tap Stop"
            let pace = configuration.interval == .zero ? "as fast as possible" : "every \(configuration.interval.shortLabel)"
            return ShootStatusContent(kind: .countdown, title: "GET READY", value: nil, unit: nil, detail: "\(shots) · \(pace)")
        case .shooting(let progress):
            return ShootStatusContent(kind: .shooting, title: "SHOOTING", value: "\(progress.captured)",
                                      unit: progress.target.map { "/ \($0)" },
                                      detail: timeLeft(progress, configuration) ?? (progress.target == nil ? "Tap Stop to finish" : nil))
        case .paused(let progress, let reason):
            let detail: String = switch reason { case .cameraInterrupted: "Camera interrupted" }
            return ShootStatusContent(kind: .paused, title: "PAUSED", value: "\(progress.captured)",
                                      unit: progress.target.map { "/ \($0)" }, detail: detail)
        case .finishing(let progress):
            return ShootStatusContent(kind: .finishing, title: "FINISHING", value: "\(progress.captured)",
                                      unit: progress.target.map { "/ \($0)" }, detail: "Saving photos")
        case .finished(let summary):
            return finished(summary)
        }
    }

    static func finished(_ summary: ShootSummary) -> ShootStatusContent? {
        let unit = summary.captured == 1 ? "photo" : "photos"
        let total = summary.continued ? summary.sessionPhotoCount.map { "\($0) in this shoot" } : nil
        switch summary.endReason {
        case .countReached, .stoppedByUser:
            if summary.captured == 0 { return nil }   // cancelled during the countdown
            return ShootStatusContent(kind: .done, title: "DONE", value: "\(summary.captured)",
                                      unit: summary.continued ? "more" : unit, detail: total)
        case .backgrounded:
            return ShootStatusContent(kind: .stopped, title: "SHOOT ENDED", value: "\(summary.captured)",
                                      unit: "saved", detail: "PhotoPilot was closed")
        case .storageFull:
            return ShootStatusContent(kind: .stopped, title: "SHOOT STOPPED", value: "\(summary.captured)",
                                      unit: "saved", detail: "Storage full")
        case .tooManyFailures:
            return ShootStatusContent(kind: .stopped, title: "SHOOT STOPPED", value: "\(summary.captured)",
                                      unit: "saved", detail: "Camera stopped working")
        case .sessionDeleted:
            return ShootStatusContent(kind: .stopped, title: "SHOOT STOPPED", value: nil, unit: nil,
                                      detail: "The shoot was deleted")
        }
    }

    private static func timeLeft(_ progress: ShotProgress, _ configuration: ShootConfiguration) -> String? {
        guard let target = progress.target, configuration.interval > .zero else { return nil }
        let seconds = Int((Double(max(0, target - progress.captured)) * configuration.interval.totalSeconds).rounded(.up))
        guard seconds > 0 else { return nil }
        return seconds < 60 ? "\(seconds) s left" : "\(seconds / 60) min \(seconds % 60) s left"
    }
}

/// The distance view: one status word, one huge number, one line. Readable from 3–5 m,
/// high contrast, colour-coded by state, rotated to how the phone is mounted.
struct ShootStatusPlate: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let content: ShootStatusContent
    var rotation: Angle = .zero
    var compact = false

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 16 : 20, weight: .bold))
                    .symbolEffect(.pulse, options: .repeating, isActive: content.kind == .shooting && !reduceMotion)
                Text(content.title)
                    .font(.system(size: compact ? 16 : 20, weight: .heavy))
                    .tracking(3)
            }
            .foregroundStyle(color)
            if let value = content.value {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Text(value)
                        .font(.system(size: compact ? 72 : 96, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                    if let unit = content.unit {
                        Text(unit)
                            .font(.system(size: compact ? 26 : 34, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            }
            if let detail = content.detail {
                Text(detail)
                    .font(.system(size: compact ? 17 : 20, weight: .semibold))
                    .foregroundStyle(content.kind == .stopped ? Theme.destructive : Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Theme.quick, value: content)
        .rotationEffect(rotation)
        .animation(reduceMotion ? nil : Theme.settle, value: rotation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([content.title.capitalized, content.value.map { v in content.unit.map { "\(v) \($0)" } ?? v }, content.detail]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("shoot.counter")
    }

    private var symbol: String {
        switch content.kind {
        case .countdown: "timer"
        case .shooting: "record.circle.fill"
        case .paused: "pause.circle.fill"
        case .finishing: "arrow.down.circle.fill"
        case .done: "checkmark.circle.fill"
        case .stopped: "exclamationmark.octagon.fill"
        }
    }

    private var color: Color {
        switch content.kind {
        case .countdown: Theme.brandAccent
        case .shooting: Theme.destructive
        case .paused: Color.orange
        case .finishing: Theme.textSecondary
        case .done: Theme.keep
        case .stopped: Theme.destructive
        }
    }
}

/// Countdown numeral centred on the viewfinder, sized for distance and rotated to the mount.
struct ShootOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: ShootState
    var rotation: Angle = .zero

    var body: some View {
        if case .countdown(let remaining) = state {
            VStack(spacing: 0) {
                Text("\(remaining)")
                    .font(.system(size: 200, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                    .animation(reduceMotion ? .easeInOut(duration: 0.15) : Theme.settle, value: remaining)
                    .minimumScaleFactor(0.5)
                Text("GET READY")
                    .font(.system(size: 22, weight: .heavy))
                    .tracking(4)
                    .foregroundStyle(Theme.brandAccent)
            }
            .shadow(color: .black.opacity(0.6), radius: 18)
            .rotationEffect(rotation)
            .animation(reduceMotion ? nil : Theme.settle, value: rotation)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Starting in \(remaining)")
            .accessibilityIdentifier("shoot.countdown")
        }
    }
}

/// A soft ring around the screen edge after each photo. Rear camera only: the screen faces
/// away from the subject, so it cannot light them or shift exposure. Never a flash.
struct CapturePulse: View {
    let count: Int
    let isEnabled: Bool

    @State private var intensity = 0.0

    var body: some View {
        RoundedRectangle(cornerRadius: 56)
            .strokeBorder(Color.white, lineWidth: 8)
            .opacity(intensity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: count) { old, new in
                guard isEnabled, new > old else { return }
                intensity = 0.55
                withAnimation(.easeOut(duration: 0.35)) { intensity = 0 }
            }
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
