import Foundation

/// The whole first-run policy, pure so it can be tested without UI. Three facts, all in
/// `AppSettings`: the intro was finished or skipped, the first shoot saved photos, the
/// review hint was shown. No onboarding version: a future intro that must reach existing
/// users adds its own key.
nonisolated enum FirstRun {
    static func showsIntro(hasCompletedOnboarding: Bool) -> Bool {
        !hasCompletedOnboarding
    }

    /// A library that already holds shoots means an existing user even if the flag is missing
    /// (belt and braces for installs that predate the flag).
    static func isExistingUser(hasCompletedOnboarding: Bool, sessionCount: Int) -> Bool {
        hasCompletedOnboarding || sessionCount > 0
    }

    /// The review hint is for someone who has never decided a photo. Existing users who have
    /// reviewed before never see it, with no migration step.
    static func showsReviewHint(hasSeenReviewHint: Bool, sessions: [Session]) -> Bool {
        !hasSeenReviewHint && !sessions.contains { $0.reviewedCount > 0 }
    }
}

/// Product events. No analytics backend exists; this is the one seam a future privacy-
/// respecting counter would plug into. Today it only logs.
nonisolated enum ProductEvent: String, Sendable, CaseIterable {
    case onboardingStarted, onboardingSkipped, onboardingCompleted, onboardingReplayed
    case reviewHintShown, firstShootStarted, firstShootCompleted
}

nonisolated enum ProductEvents {
    static func record(_ event: ProductEvent) {
        Log.events.info("event \(event.rawValue, privacy: .public)")
    }
}

/// Wraps the shoot feedback so first-shoot events are recorded wherever a shoot is started
/// from (camera today, a Watch or remote later): every trigger goes through `ShootEngine`.
final class FirstShootTracker: ShootFeedback {
    private let wrapped: any ShootFeedback
    private let settings: AppSettings
    /// A zero-delay shoot has no countdown, so "started" is noted by whichever comes first.
    private var runStarted = false

    init(wrapping wrapped: any ShootFeedback, settings: AppSettings) {
        self.wrapped = wrapped
        self.settings = settings
    }

    func countdownStarted(seconds: Int) {
        noteRunStarted()
        wrapped.countdownStarted(seconds: seconds)
    }
    func countdownTick(_ remaining: Int) { wrapped.countdownTick(remaining) }
    func shootStarted(target: Int?) {
        noteRunStarted()
        wrapped.shootStarted(target: target)
    }
    func photoCaptured(count: Int, target: Int?, shutterSoundSuppressed: Bool) {
        wrapped.photoCaptured(count: count, target: target, shutterSoundSuppressed: shutterSoundSuppressed)
    }
    func shootPaused() { wrapped.shootPaused() }
    func shootResumed() { wrapped.shootResumed() }
    func shootFinished(_ summary: ShootSummary) {
        runStarted = false
        if summary.captured > 0, !settings.hasCompletedFirstShoot {
            settings.hasCompletedFirstShoot = true
            ProductEvents.record(.firstShootCompleted)
        }
        wrapped.shootFinished(summary)
    }

    private func noteRunStarted() {
        guard !runStarted else { return }
        runStarted = true
        if !settings.hasCompletedFirstShoot { ProductEvents.record(.firstShootStarted) }
    }
}
