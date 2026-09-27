import Foundation
import Testing
@testable import PhotoPilot

@Suite(.serialized)
struct ShootEngineTests {
    let clock = ManualClock()
    let feedback = SpyFeedback()
    let temp = TemporaryStore()
    let capturer: FakeCapturer
    let engine: ShootEngine

    init() {
        capturer = FakeCapturer(clock: clock)
        engine = ShootEngine(capturer: capturer, store: temp.store, clock: clock, feedback: feedback, availableStorage: { 10_000_000_000 })
    }

    private func config(delay: Int = 0, interval: Duration = .seconds(1), count: Int? = 3) -> ShootConfiguration {
        ShootConfiguration(startDelay: .seconds(delay), interval: interval, shotCount: count)
    }

    private var isFinished: Bool {
        if case .finished = engine.state { return true }
        return false
    }

    private func finishedSummary() async throws -> ShootSummary {
        await waitUntil { isFinished }
        guard case .finished(let summary) = engine.state else {
            throw TestFailure("engine did not finish; state=\(engine.state)")
        }
        return summary
    }

    struct TestFailure: Error { let message: String; init(_ message: String) { self.message = message } }

    // MARK: Countdown

    @Test func countdownTicksOncePerSecond() async throws {
        try engine.start(config(delay: 3))
        await clock.waitForSleepers()
        #expect(engine.state == .countdown(remaining: 3))
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers()
        #expect(engine.state == .countdown(remaining: 2))
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers()
        #expect(engine.state == .countdown(remaining: 1))
        #expect(capturer.captureCount == 0)
        clock.advance(by: .seconds(1))
        await waitUntil { capturer.captureCount >= 1 }
        #expect(feedback.ticks == [3, 2, 1])
        #expect(feedback.started == 1)
        engine.stop()
        _ = try await finishedSummary()
    }

    @Test func zeroDelaySkipsCountdown() async throws {
        try engine.start(config(delay: 0))
        await waitUntil { capturer.captureCount >= 1 }
        #expect(feedback.ticks.isEmpty)
        engine.stop()
        _ = try await finishedSummary()
    }

    @Test func stopDuringCountdownLeavesNoSession() async throws {
        try engine.start(config(delay: 5))
        await clock.waitForSleepers()
        engine.stop()
        let summary = try await finishedSummary()
        #expect(summary.sessionID == nil)
        #expect(summary.endReason == .stoppedByUser)
        #expect(capturer.captureCount == 0)
        #expect(await temp.store.allSessions().isEmpty)
    }

    // MARK: Shot count

    @Test func stopsWhenShotCountReached() async throws {
        try engine.start(config(count: 3))
        await clock.waitForSleepers()
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers()
        clock.advance(by: .seconds(1))
        let summary = try await finishedSummary()
        #expect(summary.captured == 3)
        #expect(summary.failed == 0)
        #expect(summary.endReason == .countReached)
        #expect(capturer.captureCount == 3)
        #expect(clock.pendingSleeps == 0)
        let sessionID = try #require(summary.sessionID)
        let session = try #require(await temp.store.session(sessionID))
        #expect(session.photos.map(\.sequence) == [1, 2, 3])
        #expect(session.endedAt != nil)
        #expect(feedback.shots == [1, 2, 3])
        #expect(feedback.finished == 1)
    }

    @Test func unlimitedContinuesUntilStop() async throws {
        try engine.start(config(count: nil))
        for _ in 0..<10 {
            await clock.waitForSleepers()
            clock.advance(by: .seconds(1))
        }
        await clock.waitForSleepers()
        #expect(capturer.captureCount == 11)
        engine.stop()
        let summary = try await finishedSummary()
        #expect(summary.captured == 11)
        #expect(summary.endReason == .stoppedByUser)
    }

    // MARK: Stop semantics

    @Test func stopDuringSleepFinishesWithoutAnotherCapture() async throws {
        try engine.start(config(count: 10))
        await clock.waitForSleepers()
        engine.stop()
        guard case .finishing = engine.state else {
            throw TestFailure("expected finishing, got \(engine.state)")
        }
        let summary = try await finishedSummary()
        #expect(capturer.captureCount == 1)
        #expect(summary.captured == 1)
        #expect(clock.pendingSleeps == 0)
    }

    @Test func stopDuringCaptureLetsCaptureFinishAndSave() async throws {
        capturer.setHold(true)
        try engine.start(config(count: 10))
        await waitUntil { capturer.heldCount == 1 }
        engine.stop()
        guard case .finishing(let progress) = engine.state else {
            throw TestFailure("expected finishing, got \(engine.state)")
        }
        #expect(progress.captured == 0)
        capturer.completeNext()
        let summary = try await finishedSummary()
        #expect(summary.captured == 1)
        let sessionID = try #require(summary.sessionID)
        let session = try #require(await temp.store.session(sessionID))
        #expect(session.photos.count == 1)
        let url = temp.store.photoURL(session.photos[0], in: session.id)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    @Test func backgroundingFinishesWithBackgroundedReason() async throws {
        try engine.start(config(count: 10))
        await clock.waitForSleepers()
        engine.stop(reason: .backgrounded)
        let summary = try await finishedSummary()
        #expect(summary.endReason == .backgrounded)
    }

    // MARK: Timing

    @Test func intervalSubtractsCaptureLatency() async throws {
        capturer.setLatency(.milliseconds(300))
        try engine.start(config(count: 5))
        await clock.waitForSleepers()
        #expect(clock.pendingDeadlines == [.milliseconds(700)])
        #expect(engine.state.progress?.limitedByDevice == false)
        engine.stop()
        _ = try await finishedSummary()
    }

    @Test func captureSlowerThanIntervalSkipsSleepAndFlagsLimited() async throws {
        capturer.setLatency(.milliseconds(800))
        capturer.setHoldAfter(1)
        try engine.start(config(interval: .milliseconds(500), count: 5))
        await waitUntil { capturer.heldCount == 1 }
        #expect(clock.pendingSleeps == 0)
        #expect(engine.state.progress?.limitedByDevice == true)
        engine.stop()
        capturer.completeNext()
        _ = try await finishedSummary()
    }

    @Test func fastestIntervalNeverFlagsLimited() async throws {
        capturer.setLatency(.milliseconds(100))
        capturer.setHoldAfter(1)
        try engine.start(config(interval: .zero, count: 5))
        await waitUntil { capturer.heldCount == 1 }
        #expect(clock.pendingSleeps == 0)
        #expect(engine.state.progress?.limitedByDevice == false)
        engine.stop()
        capturer.completeNext()
        _ = try await finishedSummary()
    }

    // MARK: Single task slot

    @Test func startWhileShootingThrowsBusy() async throws {
        capturer.setHold(true)
        try engine.start(config())
        await waitUntil { capturer.heldCount == 1 }
        #expect(throws: ShootStartError.busy) { try engine.start(config()) }
        engine.stop()
        #expect(throws: ShootStartError.busy) { try engine.start(config()) }   // .finishing
        capturer.completeNext()
        _ = try await finishedSummary()
        #expect(capturer.captureCount == 1)
    }

    @Test func startFromFinishedStartsNewShoot() async throws {
        try engine.start(config(count: 1))
        let first = try await finishedSummary()
        #expect(first.captured == 1)
        try engine.start(config(count: 1))
        #expect(!isFinished)
        let second = try await finishedSummary()
        #expect(second.sessionID != first.sessionID)
        #expect(await temp.store.allSessions().count == 2)
    }

    @Test func insufficientStorageRefusesToStart() {
        let poor = ShootEngine(capturer: capturer, store: temp.store, clock: clock, feedback: feedback, availableStorage: { 50_000_000 })
        #expect(throws: ShootStartError.self) { try poor.start(config(count: 100)) }
        #expect(poor.state == .idle)
    }

    // MARK: Failures

    @Test func abortsAfterThreeConsecutiveFailures() async throws {
        capturer.failNext([CameraError.captureFailed("a"), CameraError.captureFailed("b"), CameraError.captureFailed("c")])
        try engine.start(config(interval: .zero, count: 10))
        let summary = try await finishedSummary()
        #expect(summary.endReason == .tooManyFailures)
        #expect(summary.failed == 3)
        #expect(summary.captured == 0)
        #expect(summary.sessionID == nil)
        #expect(await temp.store.allSessions().isEmpty)
    }

    @Test func failureCounterResetsOnSuccess() async throws {
        capturer.failNext([CameraError.captureFailed("a"), CameraError.captureFailed("b")])
        try engine.start(config(count: nil))
        await clock.waitForSleepers(); clock.advance(by: .seconds(1))   // fail 1 → sleep
        await clock.waitForSleepers(); clock.advance(by: .seconds(1))   // fail 2 → sleep
        await clock.waitForSleepers()                                     // success 3 → sleep
        capturer.failNext([CameraError.captureFailed("c"), CameraError.captureFailed("d")])
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers(); clock.advance(by: .seconds(1))   // fail 4
        await clock.waitForSleepers()                                     // fail 5 → still shooting
        #expect(!isFinished)
        #expect(engine.state.progress?.failed == 4)
        #expect(engine.state.progress?.captured == 1)
        engine.stop()
        _ = try await finishedSummary()
    }

    @Test func diskFullSaveStopsShootWithStorageFull() async throws {
        let failing = ShootEngine(capturer: capturer, store: temp.store, fileStore: FailingFileStore(), clock: clock, feedback: feedback, availableStorage: { nil })
        try failing.start(config(interval: .zero, count: 10))
        await waitUntil { if case .finished = failing.state { true } else { false } }
        guard case .finished(let summary) = failing.state else { throw TestFailure("not finished") }
        #expect(summary.endReason == .storageFull)
        #expect(summary.captured == 0)
        #expect(summary.failed >= 1)
        #expect(await temp.store.allSessions().isEmpty)
    }

    @Test func failedSaveOnLastShotTakesReplacement() async throws {
        let gate = GatedFileStore()
        let gated = ShootEngine(capturer: capturer, store: temp.store, fileStore: gate, clock: clock, feedback: feedback, availableStorage: { nil })
        try gated.start(config(interval: .zero, count: 2))
        await waitUntil { gate.waitingSequences.count == 2 }
        gate.release(sequence: 1)
        // Sabotage the second file before its save runs, so the save fails.
        let sessionID = try #require(gated.state.progress?.sessionID)
        let dir = temp.store.directory(for: sessionID)
        try FileManager.default.createDirectory(at: PhotoFileStore.photosDirectory(in: dir).appending(path: "000002.jpg"), withIntermediateDirectories: true)
        gate.release(sequence: 2)
        await waitUntil { gate.waitingSequences.count == 1 }   // replacement shot queued
        try FileManager.default.removeItem(at: PhotoFileStore.photosDirectory(in: dir).appending(path: "000002.jpg"))
        gate.releaseAll()
        await waitUntil { if case .finished = gated.state { true } else { false } }
        guard case .finished(let summary) = gated.state else { throw TestFailure("not finished") }
        #expect(summary.captured == 2)
        #expect(summary.failed == 1)
        #expect(capturer.captureCount == 3)
        let session = try #require(await temp.store.session(sessionID))
        #expect(session.photos.map(\.sequence) == [1, 3])
    }

    @Test func deletingSessionDuringSaveDoesNotResurrectIt() async throws {
        let gate = GatedFileStore()
        let gated = ShootEngine(capturer: capturer, store: temp.store, fileStore: gate, clock: clock, feedback: feedback, availableStorage: { nil })
        try gated.start(config(interval: .zero, count: 2))
        await waitUntil { gate.waitingSequences.count == 2 }
        let sessionID = try #require(gated.state.progress?.sessionID)
        try await temp.store.deleteSession(sessionID)
        gate.releaseAll()
        await waitUntil { if case .finished = gated.state { true } else { false } }
        guard case .finished(let summary) = gated.state else { throw TestFailure("not finished") }
        #expect(summary.captured == 0)
        #expect(summary.endReason == .sessionDeleted)
        #expect(!FileManager.default.fileExists(atPath: temp.store.directory(for: sessionID).path(percentEncoded: false)))
        let reopened = SessionStore(rootURL: temp.url)
        #expect(try await reopened.load().isEmpty)
    }

    // MARK: Interruptions

    @Test func interruptionPausesBeforeNextCaptureAndResumes() async throws {
        try engine.start(config(count: nil))
        await clock.waitForSleepers()
        engine.cameraInterrupted("phone call")
        clock.advance(by: .seconds(1))
        await waitUntil { if case .paused = engine.state { true } else { false } }
        #expect(capturer.captureCount == 1)
        guard case .paused(let progress, let reason) = engine.state else { throw TestFailure("not paused") }
        #expect(progress.captured == 1)
        #expect(reason == .cameraInterrupted("phone call"))
        engine.cameraInterruptionEnded()
        await clock.waitForSleepers()
        #expect(capturer.captureCount == 2)
        engine.stop()
        _ = try await finishedSummary()
    }

    @Test func stopWhilePausedFinishes() async throws {
        try engine.start(config(count: nil))
        await clock.waitForSleepers()
        engine.cameraInterrupted("call")
        clock.advance(by: .seconds(1))
        await waitUntil { if case .paused = engine.state { true } else { false } }
        engine.stop()
        let summary = try await finishedSummary()
        #expect(summary.captured == 1)
        #expect(capturer.captureCount == 1)
    }

    @Test func failuresDuringInterruptionDoNotCountTowardAbort() async throws {
        capturer.setHold(true)
        try engine.start(config(interval: .zero, count: nil))
        for _ in 0..<3 {
            await waitUntil { capturer.heldCount == 1 }
            engine.cameraInterrupted("call")
            capturer.completeNext(success: false)
            await waitUntil { if case .paused = engine.state { true } else { false } }
            engine.cameraInterruptionEnded()
        }
        await waitUntil { capturer.heldCount == 1 }
        #expect(!isFinished)
        #expect(engine.state.progress?.failed == 3)
        engine.stop()
        capturer.completeNext()
        _ = try await finishedSummary()
    }

    // MARK: Save pipeline

    @Test func savePipelineNeverExceedsThreeInFlight() async throws {
        let gate = GatedFileStore()
        let gated = ShootEngine(capturer: capturer, store: temp.store, fileStore: gate, clock: clock, feedback: feedback, availableStorage: { nil })
        try gated.start(config(interval: .zero, count: nil))
        await waitUntil { gate.startedCount == 3 }
        await settle()
        #expect(capturer.captureCount == 3)
        #expect(gated.state.progress?.limitedByDevice == false)   // fastest mode never flags
        gate.release()
        await waitUntil { capturer.captureCount == 4 }
        await settle()
        #expect(capturer.captureCount == 4)
        gated.stop()
        gate.releaseAll()
        await waitUntil { if case .finished = gated.state { true } else { false } }
        guard case .finished(let summary) = gated.state else { throw TestFailure("not finished") }
        #expect(summary.captured == 4)
    }

    @Test func manifestOrderMatchesCaptureOrderWhenSavesCompleteOutOfOrder() async throws {
        let gate = GatedFileStore()
        let gated = ShootEngine(capturer: capturer, store: temp.store, fileStore: gate, clock: clock, feedback: feedback, availableStorage: { nil })
        try gated.start(config(interval: .zero, count: 3))
        await waitUntil { gate.waitingSequences.count == 3 }
        gate.release(sequence: 3)
        gate.release(sequence: 2)
        gate.release(sequence: 1)
        await waitUntil { if case .finished = gated.state { true } else { false } }
        guard case .finished(let summary) = gated.state else { throw TestFailure("not finished") }
        let sessionID = try #require(summary.sessionID)
        let session = try #require(await temp.store.session(sessionID))
        #expect(session.photos.map(\.sequence) == [1, 2, 3])
    }

    @Test func slowSavesFlagLimitedByDevice() async throws {
        let gate = GatedFileStore()
        let gated = ShootEngine(capturer: capturer, store: temp.store, fileStore: gate, clock: clock, feedback: feedback, availableStorage: { nil })
        try gated.start(config(interval: .milliseconds(500), count: nil))
        // Three captures, three sleeps; saves never complete.
        for _ in 0..<3 {
            await clock.waitForSleepers()
            clock.advance(by: .milliseconds(500))
        }
        await waitUntil { gate.startedCount == 3 }
        await settle()
        #expect(clock.pendingSleeps == 0)               // waiting on a save slot, not sleeping
        gate.release()
        await clock.waitForSleepers()
        #expect(gated.state.progress?.limitedByDevice == true)
        gated.stop()
        gate.releaseAll()
        await waitUntil { if case .finished = gated.state { true } else { false } }
    }
}
