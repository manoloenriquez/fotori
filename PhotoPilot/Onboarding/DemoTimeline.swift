import Foundation

/// Pure description of the three onboarding demos over time, so the views stay dumb and the
/// motion is testable. `still` returns the composed final frame used for Reduce Motion and
/// VoiceOver: the same information, no movement.
nonisolated enum DemoPage: Int, CaseIterable, Sendable {
    case set, shoot, pick

    var loopDuration: TimeInterval {
        switch self {
        case .set: 5.5
        case .shoot: 6.4
        case .pick: 5.8
        }
    }
}

nonisolated enum DemoTimeline {
    // MARK: Page 1 — set your shoot

    enum Control: Sendable, Equatable { case delay, interval, shots, start }

    struct SetFrame: Sendable, Equatable {
        var highlighted: Control?
        var delaySeconds: Int
        /// 0…1, the Start button's single pulse.
        var startPulse: Double
    }

    static func setFrame(at time: TimeInterval, still: Bool = false) -> SetFrame {
        if still { return SetFrame(highlighted: .start, delaySeconds: 10, startPulse: 0) }
        let t = time.truncatingRemainder(dividingBy: DemoPage.set.loopDuration)
        switch t {
        case ..<1.2: return SetFrame(highlighted: .delay, delaySeconds: t < 0.6 ? 3 : 10, startPulse: 0)
        case ..<2.2: return SetFrame(highlighted: .interval, delaySeconds: 10, startPulse: 0)
        case ..<3.2: return SetFrame(highlighted: .shots, delaySeconds: 10, startPulse: 0)
        case ..<4.6: return SetFrame(highlighted: .start, delaySeconds: 10, startPulse: sin((t - 3.2) / 1.4 * .pi))
        default: return SetFrame(highlighted: nil, delaySeconds: 10, startPulse: 0)
        }
    }

    // MARK: Page 2 — Fotori takes the photos

    static let demoShotCount = 25
    static let demoCapturedMax = 9

    struct ShootFrame: Sendable, Equatable {
        /// 3, 2, 1 during the countdown, nil once shooting.
        var countdown: Int?
        var captured: Int
        /// A capture just happened (edge pulse).
        var flash: Bool
    }

    static func shootFrame(at time: TimeInterval, still: Bool = false) -> ShootFrame {
        if still { return ShootFrame(countdown: nil, captured: demoCapturedMax, flash: false) }
        let t = time.truncatingRemainder(dividingBy: DemoPage.shoot.loopDuration)
        if t < 2.4 { return ShootFrame(countdown: 3 - Int(t / 0.8), captured: 0, flash: false) }
        if t < 5.6 {
            let step = (t - 2.4) / 0.4
            return ShootFrame(countdown: nil, captured: min(demoCapturedMax, 1 + Int(step)), flash: step.truncatingRemainder(dividingBy: 1) < 0.25)
        }
        return ShootFrame(countdown: nil, captured: demoCapturedMax, flash: false)
    }

    // MARK: Page 3 — keep the best

    enum Decision: Sendable, Equatable, CaseIterable { case keep, reject, favorite }
    static let pickSequence: [Decision] = [.keep, .reject, .favorite]

    struct PickFrame: Sendable, Equatable {
        /// Cards already decided (0…3).
        var decided: Int
        /// The card currently leaving, and how far (0…1).
        var leaving: Decision?
        var progress: Double
    }

    static func pickFrame(at time: TimeInterval, still: Bool = false) -> PickFrame {
        if still { return PickFrame(decided: pickSequence.count, leaving: nil, progress: 0) }
        let t = time.truncatingRemainder(dividingBy: DemoPage.pick.loopDuration)
        let slot = 1.6
        let index = Int(t / slot)
        guard index < pickSequence.count else { return PickFrame(decided: pickSequence.count, leaving: nil, progress: 0) }
        let local = (t - Double(index) * slot) / slot
        // Rest for the first 40 % of each slot, then leave.
        let progress = max(0, (local - 0.4) / 0.6)
        return PickFrame(decided: index, leaving: progress > 0 ? pickSequence[index] : nil, progress: progress)
    }
}
