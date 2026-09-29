import Foundation
import Testing
@testable import PhotoPilot

@Suite struct FirstRunTests {
    private func session(decided: Bool) -> Session {
        var session = Session(id: UUID(), title: "t", createdAt: .now, configuration: .default)
        var photo = SessionPhoto(id: UUID(), sequence: 1, capturedAt: .now, fileName: "000001.jpg", thumbnailFileName: "000001.jpg",
                                 pixelWidth: 1, pixelHeight: 1, cameraPosition: .back, lensLabel: nil)
        if decided { photo.reviewedAt = .now }
        session.photos = [photo]
        return session
    }

    @Test func introOnlyUntilCompleted() {
        #expect(FirstRun.showsIntro(hasCompletedOnboarding: false))
        #expect(!FirstRun.showsIntro(hasCompletedOnboarding: true))
    }

    @Test func aLibraryWithShootsIsAnExistingUser() {
        #expect(!FirstRun.isExistingUser(hasCompletedOnboarding: false, sessionCount: 0))
        #expect(FirstRun.isExistingUser(hasCompletedOnboarding: false, sessionCount: 2))
        #expect(FirstRun.isExistingUser(hasCompletedOnboarding: true, sessionCount: 0))
    }

    @Test func reviewHintOnlyForSomeoneWhoHasNeverDecided() {
        #expect(FirstRun.showsReviewHint(hasSeenReviewHint: false, sessions: []))
        #expect(FirstRun.showsReviewHint(hasSeenReviewHint: false, sessions: [session(decided: false)]))
        #expect(!FirstRun.showsReviewHint(hasSeenReviewHint: false, sessions: [session(decided: false), session(decided: true)]))
        #expect(!FirstRun.showsReviewHint(hasSeenReviewHint: true, sessions: []))
    }

    /// "Relaunch": a second AppSettings over the same defaults sees what the first wrote.
    @Test func firstRunStateSurvivesRelaunch() throws {
        let suite = "onboarding-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fresh = AppSettings(defaults: defaults)
        #expect(!fresh.hasCompletedOnboarding && !fresh.hasSeenReviewHint && !fresh.hasCompletedFirstShoot)
        fresh.hasCompletedOnboarding = true      // Skip and Open Camera both write this
        fresh.hasSeenReviewHint = true
        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.hasCompletedOnboarding && relaunched.hasSeenReviewHint)
        #expect(!FirstRun.showsIntro(hasCompletedOnboarding: relaunched.hasCompletedOnboarding))
    }
}

@Suite struct DemoTimelineTests {
    @Test func setPageHighlightsEachControlThenStart() {
        #expect(DemoTimeline.setFrame(at: 0.1) == .init(highlighted: .delay, delaySeconds: 3, startPulse: 0))
        #expect(DemoTimeline.setFrame(at: 0.9).delaySeconds == 10)
        #expect(DemoTimeline.setFrame(at: 1.5).highlighted == .interval)
        #expect(DemoTimeline.setFrame(at: 2.5).highlighted == .shots)
        let pulse = DemoTimeline.setFrame(at: 3.9)
        #expect(pulse.highlighted == .start && pulse.startPulse > 0.9)
        #expect(DemoTimeline.setFrame(at: 5.0).highlighted == nil)
        #expect(DemoTimeline.setFrame(at: 0.1 + DemoPage.set.loopDuration) == DemoTimeline.setFrame(at: 0.1))   // loops
    }

    @Test func shootPageCountsDownThenCaptures() {
        #expect(DemoTimeline.shootFrame(at: 0.1).countdown == 3)
        #expect(DemoTimeline.shootFrame(at: 0.9).countdown == 2)
        #expect(DemoTimeline.shootFrame(at: 1.7).countdown == 1)
        let first = DemoTimeline.shootFrame(at: 2.45)
        #expect(first.countdown == nil && first.captured == 1 && first.flash)
        #expect(DemoTimeline.shootFrame(at: 4.0).captured == 5)
        #expect(DemoTimeline.shootFrame(at: 6.0) == .init(countdown: nil, captured: DemoTimeline.demoCapturedMax, flash: false))
    }

    @Test func pickPageDecidesKeepRejectFavoriteInOrder() {
        #expect(DemoTimeline.pickFrame(at: 0.2) == .init(decided: 0, leaving: nil, progress: 0))
        #expect(DemoTimeline.pickFrame(at: 1.2).leaving == .keep)
        #expect(DemoTimeline.pickFrame(at: 2.8).leaving == .reject)
        #expect(DemoTimeline.pickFrame(at: 4.4).leaving == .favorite)
        #expect(DemoTimeline.pickFrame(at: 5.2).decided == 3)
    }

    /// Reduce Motion / VoiceOver: the same final frame whatever the time.
    @Test func stillFramesIgnoreTime() {
        for t in [0.0, 1.3, 4.2, 99.0] {
            #expect(DemoTimeline.setFrame(at: t, still: true) == .init(highlighted: .start, delaySeconds: 10, startPulse: 0))
            #expect(DemoTimeline.shootFrame(at: t, still: true) == .init(countdown: nil, captured: DemoTimeline.demoCapturedMax, flash: false))
            #expect(DemoTimeline.pickFrame(at: t, still: true).decided == DemoTimeline.pickSequence.count)
        }
    }
}

@MainActor
@Suite struct FirstShootTrackerTests {
    @Test func recordsTheFirstCompletedShootOnly() throws {
        let suite = "tracker-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let spy = SpyFeedback()
        let tracker = FirstShootTracker(wrapping: spy, settings: settings)
        tracker.shootStarted(target: 10)
        tracker.shootFinished(ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: .stoppedByUser))
        #expect(!settings.hasCompletedFirstShoot)   // a cancelled shoot doesn't count
        tracker.shootFinished(ShootSummary(sessionID: UUID(), captured: 3, failed: 0, elapsed: .zero, endReason: .countReached))
        #expect(settings.hasCompletedFirstShoot)
        #expect(spy.events.count == 3)             // everything is still forwarded
    }
}
