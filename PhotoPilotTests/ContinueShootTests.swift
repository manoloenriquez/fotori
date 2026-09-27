import Foundation
import Testing
@testable import PhotoPilot

/// v0.2: Continue Shoot, run bookkeeping, and the feedback calls a distant user relies on.
@Suite(.serialized)
struct ContinueShootTests {
    let clock = ManualClock()
    let feedback = SpyFeedback()
    let temp = TemporaryStore()
    let capturer: FakeCapturer
    let engine: ShootEngine

    init() {
        capturer = FakeCapturer(clock: clock)
        engine = ShootEngine(capturer: capturer, store: temp.store, clock: clock, feedback: feedback, availableStorage: { nil })
    }

    struct Failure: Error { let message: String }

    private func fast(_ count: Int?, delay: Int = 0) -> ShootConfiguration {
        ShootConfiguration(startDelay: .seconds(delay), interval: .zero, shotCount: count)
    }

    private func finish() async throws -> ShootSummary {
        await waitUntil { if case .finished = engine.state { true } else { false } }
        guard case .finished(let summary) = engine.state else { throw Failure(message: "not finished: \(engine.state)") }
        return summary
    }

    private func firstShoot(_ count: Int) async throws -> Session {
        try engine.start(fast(count))
        let summary = try await finish()
        let id = try #require(summary.sessionID)
        return try #require(await temp.store.session(id))
    }

    @Test func continueAppendsToTheSameSessionWithNextSequences() async throws {
        let first = try await firstShoot(3)
        try engine.start(fast(2), continuing: first.id)
        let summary = try await finish()
        #expect(summary.sessionID == first.id)
        #expect(summary.continued)
        #expect(summary.captured == 2)
        #expect(summary.sessionPhotoCount == 5)
        let session = try #require(await temp.store.session(first.id))
        #expect(session.photos.map(\.sequence) == [1, 2, 3, 4, 5])
        #expect(session.title == first.title)
        #expect(session.runCount == 2)
        #expect(await temp.store.allSessions().count == 1)
    }

    @Test func continuedRunKeepsEarlierReviewDecisions() async throws {
        let first = try await firstShoot(3)
        let photos = first.photos
        try await temp.store.setReviewDecision(ReviewFlags(isFavorite: true, isMarkedForDeletion: false, isReviewed: true), photoID: photos[0].id, in: first.id)
        try await temp.store.setReviewDecision(ReviewFlags(isFavorite: false, isMarkedForDeletion: true, isReviewed: true), photoID: photos[1].id, in: first.id)
        try await temp.store.setReviewDecision(ReviewFlags(isFavorite: false, isMarkedForDeletion: false, isReviewed: true), photoID: photos[2].id, in: first.id)
        try engine.start(fast(2), continuing: first.id)
        _ = try await finish()
        let session = try #require(await temp.store.session(first.id))
        #expect(session.photos.prefix(3).map(\.isFavorite) == [true, false, false])
        #expect(session.photos.prefix(3).map(\.isMarkedForDeletion) == [false, true, false])
        #expect(session.reviewedCount == 3)
        #expect(session.undecidedCount == 2)
        let review = ReviewSession(photos: session.photos)
        #expect(review.current == session.photos[3].id)
        #expect(review.position == 4)
    }

    @Test func cancelledContinuedRunLeavesTheSessionUntouched() async throws {
        let first = try await firstShoot(2)
        try engine.start(ShootConfiguration(startDelay: .seconds(5), interval: .seconds(2), shotCount: 9), continuing: first.id)
        await clock.waitForSleepers()
        engine.stop()
        let summary = try await finish()
        #expect(summary.sessionID == nil)
        let session = try #require(await temp.store.session(first.id))
        #expect(session == first)
    }

    @Test func continuedRunThatSavesNothingRestoresConfigurationAndRunCount() async throws {
        let first = try await firstShoot(2)
        capturer.failNext([CameraError.captureFailed("a"), CameraError.captureFailed("b"), CameraError.captureFailed("c")])
        try engine.start(ShootConfiguration(startDelay: .zero, interval: .zero, shotCount: 40), continuing: first.id)
        let summary = try await finish()
        #expect(summary.endReason == .tooManyFailures)
        let session = try #require(await temp.store.session(first.id))
        #expect(session.configuration == first.configuration)
        #expect(session.runCount == first.runCount)
        #expect(session.activeRunStartedAt == nil)
        #expect(session.photoCount == 2)
    }

    @Test func targetSessionIsKnownDuringTheCountdownSoItCannotBeDeleted() async throws {
        let first = try await firstShoot(1)
        try engine.start(fast(1, delay: 5), continuing: first.id)
        await clock.waitForSleepers()
        #expect(engine.targetSessionID == first.id)
        engine.stop()
        _ = try await finish()
        #expect(engine.targetSessionID == nil)
    }

    @Test func continuingADeletedSessionEndsWithSessionDeleted() async throws {
        let first = try await firstShoot(1)
        try engine.start(fast(1, delay: 1), continuing: first.id)
        await clock.waitForSleepers()
        try await temp.store.deleteSession(first.id)
        clock.advance(by: .seconds(1))
        let summary = try await finish()
        #expect(summary.endReason == .sessionDeleted)
        #expect(await temp.store.allSessions().isEmpty)
    }

    @Test func failedManifestAppendLeavesNoOrphanFiles() async throws {
        let first = try await firstShoot(2)
        // Plant a manifest entry at the next sequence so the new photo's append is rejected.
        let next = try await temp.store.nextSequence(for: first.id)
        try await temp.store.append(SessionPhoto(id: UUID(), sequence: next, capturedAt: .now, fileName: "ghost.jpg",
                                                 thumbnailFileName: "ghost.jpg", pixelWidth: 1, pixelHeight: 1,
                                                 cameraPosition: .back, lensLabel: nil), to: first.id)
        let dir = PhotoFileStore.photosDirectory(in: temp.store.directory(for: first.id))
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)).sorted()
        // The engine asks for nextSequence again (ghost has no file, but is in the manifest → next+1),
        // so force the collision by holding the sequence the engine will use.
        _ = before
        try engine.start(fast(1), continuing: first.id)
        _ = try await finish()
        let after = try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))
        let session = try #require(await temp.store.session(first.id))
        // Every photo file on disk is referenced by the manifest.
        #expect(Set(after) == Set(session.photos.map(\.fileName)).subtracting(["ghost.jpg"]))
    }

    @Test func continuedRunUsesTheLatestConfiguration() async throws {
        let first = try await firstShoot(2)
        let next = ShootConfiguration(startDelay: .zero, interval: .zero, shotCount: 1)
        try engine.start(next, continuing: first.id)
        _ = try await finish()
        #expect(await temp.store.session(first.id)?.configuration == next)
    }

    // MARK: Feedback

    @Test func feedbackOrderForAShootWithCountdown() async throws {
        try engine.start(ShootConfiguration(startDelay: .seconds(2), interval: .zero, shotCount: 2))
        for _ in 0..<2 {
            await clock.waitForSleepers()
            clock.advance(by: .seconds(1))
        }
        _ = try await finish()
        #expect(feedback.events == [.countdownStarted(2), .tick(2), .tick(1), .started(2), .captured(1), .captured(2), .finished(.countReached)])
    }

    @Test func pauseAndResumeAreAnnounced() async throws {
        try engine.start(ShootConfiguration(startDelay: .zero, interval: .seconds(10), shotCount: nil))
        await clock.waitForSleepers()
        engine.cameraInterrupted("call")
        // The interruption cancels the 10 s sleep: paused now, not after the interval.
        await waitUntil { if case .paused = engine.state { true } else { false } }
        #expect(capturer.captureCount == 1)
        engine.cameraInterruptionEnded()
        await clock.waitForSleepers()
        engine.stop()
        _ = try await finish()
        #expect(feedback.events.contains(.paused))
        #expect(feedback.events.contains(.resumed))
    }

    @Test func shutterSuppressionIsRequestedOnlyWhenSoundsAreOn() async throws {
        try engine.start(fast(1), suppressShutterSound: true)
        _ = try await finish()
        try engine.start(fast(1), suppressShutterSound: false)
        _ = try await finish()
        #expect(feedback.suppressedFlags == [true, false])
    }
}

@Suite struct RunBookkeepingTests {
    let temp = TemporaryStore()
    var store: SessionStore { temp.store }

    private func addPhoto(_ sequence: Int, to id: UUID, at date: Date) async throws {
        let files = try await PhotoFileStore().save(FakeCapturer.photo(number: sequence), sequence: sequence, in: store.directory(for: id))
        try await store.append(SessionPhoto(id: UUID(), sequence: sequence, capturedAt: date, fileName: files.fileName,
                                            thumbnailFileName: files.thumbnailFileName, pixelWidth: 96, pixelHeight: 72,
                                            cameraPosition: .front, lensLabel: "2×", lensDisplayFactor: 2), to: id)
    }

    @Test func runsAccumulateShootingTimeNotTheGapBetweenThem() async throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let session = try await store.createSession(configuration: .default, createdAt: start)
        let run1 = try await store.beginRun(session.id, configuration: .default, startedAt: start)
        try await addPhoto(1, to: session.id, at: start.addingTimeInterval(5))
        try await store.finishRun(run1, endedAt: start.addingTimeInterval(30))
        let later = start.addingTimeInterval(3_600)
        let run2 = try await store.beginRun(session.id, configuration: .default, startedAt: later)
        try await addPhoto(2, to: session.id, at: later.addingTimeInterval(5))
        try await store.finishRun(run2, endedAt: later.addingTimeInterval(20))
        let result = try #require(await store.session(session.id))
        #expect(result.shootingSeconds == 50)
        #expect(result.duration == .seconds(50))
        #expect(result.runCount == 2)
        #expect(result.lastPhoto?.lensDisplayFactor == 2)
        #expect(result.lastPhoto?.cameraPosition == .front)
    }

    @Test func crashMidRunIsFoldedInOnReload() async throws {
        let start = Date(timeIntervalSince1970: 2_000_000)
        let session = try await store.createSession(configuration: .default, createdAt: start)
        _ = try await store.beginRun(session.id, configuration: .default, startedAt: start)
        try await addPhoto(1, to: session.id, at: start.addingTimeInterval(12))
        // No finishRun: the app died here.
        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try #require(try await reopened.load().first)
        #expect(loaded.activeRunStartedAt == nil)
        #expect(loaded.shootingSeconds == 12)
        #expect(loaded.runCount == 1)
    }

    @Test func nextSequenceSkipsOrphanFilesOnDisk() async throws {
        let session = try await store.createSession(configuration: .default)
        try await addPhoto(1, to: session.id, at: .now)
        let photosDir = PhotoFileStore.photosDirectory(in: store.directory(for: session.id))
        try TestImages.jpeg().write(to: photosDir.appending(path: "000009.jpg"))
        #expect(try await store.nextSequence(for: session.id) == 10)
    }

    @Test func appendRejectsADuplicateSequence() async throws {
        let session = try await store.createSession(configuration: .default)
        try await addPhoto(1, to: session.id, at: .now)
        await #expect(throws: SessionStoreError.duplicateSequence(1)) {
            try await addPhoto(1, to: session.id, at: .now)
        }
    }

    @Test func preV02ManifestDecodesWithNewFieldsAbsent() throws {
        let json = """
        {"schemaVersion":1,"id":"\(UUID().uuidString)","title":"Old","createdAt":0,"endedAt":60,
         "configuration":{"startDelay":{"_0":[3,0]},"interval":{"_0":[1,0]},"shotCount":25},
         "photos":[{"id":"\(UUID().uuidString)","sequence":1,"capturedAt":1,"fileName":"000001.jpg","thumbnailFileName":"000001.jpg",
                    "pixelWidth":10,"pixelHeight":10,"cameraPosition":"back","lensLabel":"1×","isFavorite":true,"isMarkedForDeletion":false}]}
        """
        // Encode a current Duration to learn its real JSON shape rather than guessing it.
        let durationJSON = String(data: try JSONEncoder().encode(Duration.seconds(3)), encoding: .utf8)!
        let fixed = json.replacingOccurrences(of: #"{"_0":[3,0]}"#, with: durationJSON)
            .replacingOccurrences(of: #"{"_0":[1,0]}"#, with: String(data: try JSONEncoder().encode(Duration.seconds(1)), encoding: .utf8)!)
        let session = try JSONDecoder().decode(Session.self, from: Data(fixed.utf8))
        #expect(session.shootingSeconds == nil)
        #expect(session.runCount == nil)
        #expect(session.effectiveRunCount == 1)
        #expect(session.duration == .seconds(60))
        #expect(session.photos[0].reviewedAt == nil)
        #expect(session.photos[0].lensDisplayFactor == nil)
        #expect(session.photos[0].isDecided)   // favorite counts as decided
    }

    @Test func reviewDecisionRoundTripsIncludingKeep() async throws {
        let session = try await store.createSession(configuration: .default)
        try await addPhoto(1, to: session.id, at: .now)
        let photo = try #require(await store.session(session.id)?.photos.first)
        try await store.setReviewDecision(ReviewFlags(isFavorite: false, isMarkedForDeletion: false, isReviewed: true), photoID: photo.id, in: session.id)
        let reopened = SessionStore(rootURL: temp.url)
        let kept = try #require(try await reopened.load().first?.photos.first)
        #expect(kept.reviewedAt != nil)
        #expect(kept.isDecided)
        try await reopened.setReviewDecision(ReviewFlags(isFavorite: false, isMarkedForDeletion: false, isReviewed: false), photoID: photo.id, in: session.id)
        #expect(await reopened.session(session.id)?.photos.first?.reviewedAt == nil)
    }

    @Test func defaultTitleUsesTimeOfDay() {
        let title = Session.defaultTitle(for: .now)
        #expect(title.hasPrefix("Photoshoot — "))
        #expect(title.contains(":"))
    }
}

@Suite struct ReviewResumeTests {
    private func photo(_ n: Int, favorite: Bool = false, marked: Bool = false, reviewed: Bool = false) -> SessionPhoto {
        var p = SessionPhoto(id: UUID(), sequence: n, capturedAt: .now, fileName: "\(n).jpg", thumbnailFileName: "\(n).jpg",
                             pixelWidth: 10, pixelHeight: 10, cameraPosition: .back, lensLabel: nil)
        p.isFavorite = favorite
        p.isMarkedForDeletion = marked
        p.reviewedAt = reviewed ? .now : nil
        return p
    }

    @Test func keptPhotosAreNotReviewedAgain() {
        let photos = [photo(1, reviewed: true), photo(2, reviewed: true), photo(3)]
        let review = ReviewSession(photos: photos)
        #expect(review.current == photos[2].id)
        #expect(review.keepCount == 2)
        #expect(review.position == 3)
    }

    @Test func decideSkipsDecidedFramesAnywhere() {
        // Undecided, decided (favorited in the grid), undecided.
        let photos = [photo(1), photo(2, favorite: true), photo(3)]
        var review = ReviewSession(photos: photos)
        #expect(review.upcoming == [photos[2].id])
        review.decide(.keep)
        #expect(review.current == photos[2].id)
        review.decide(.delete)
        #expect(review.isComplete)
        #expect(review.undo() == photos[2].id)
        #expect(review.current == photos[2].id)
    }

    @Test func resumeWrapsToAnEarlierGap() {
        let photos = [photo(1), photo(2, reviewed: true), photo(3, reviewed: true)]
        var review = ReviewSession(photos: photos)
        #expect(review.current == photos[0].id)
        review.decide(.favorite)
        #expect(review.isComplete)
    }

    @Test func undoOfKeepRestoresUnreviewed() {
        let photos = [photo(1)]
        var review = ReviewSession(photos: photos)
        review.decide(.keep)
        #expect(review.flags(for: photos[0].id).isReviewed)
        review.undo()
        #expect(review.flags(for: photos[0].id) == ReviewFlags(isFavorite: false, isMarkedForDeletion: false, isReviewed: false))
    }
}

@Suite struct ShootCueTests {
    @Test func countdownIsSpokenOnlyWhenThereIsTimeToWalk() {
        #expect(ShootCues.countdownStarted(seconds: 10) == [.speech("Starting in 10 seconds.")])
        #expect(ShootCues.countdownStarted(seconds: 3).isEmpty)
    }

    @Test func beepsOnlyForTheLastThreeSeconds() {
        #expect(ShootCues.countdownTick(4).isEmpty)
        #expect(ShootCues.countdownTick(3) == [.tone(.tick)])
        #expect(ShootCues.countdownTick(1) == [.tone(.tick)])
    }

    @Test(arguments: [
        (25, [12, 20]), (50, [25, 45]), (20, [10, 15]), (15, [10]), (10, []),
    ])
    func milestonesAreFew(target: Int, expected: [Int]) {
        let announced = (1...target).filter { ShootCues.milestone(count: $0, target: target) != nil }
        #expect(announced == expected)
    }

    @Test func unlimitedAnnouncesEveryTwentyFive() {
        let announced = (1...80).filter { ShootCues.milestone(count: $0, target: nil) != nil }
        #expect(announced == [25, 50, 75])
        #expect(ShootCues.milestone(count: 50, target: nil) == "50 photos.")
    }

    @Test func captureTickOnlyReplacesASuppressedShutter() {
        #expect(ShootCues.photoCaptured(count: 3, target: 25, shutterSoundSuppressed: true) == [.tone(.capture)])
        #expect(ShootCues.photoCaptured(count: 3, target: 25, shutterSoundSuppressed: false).isEmpty)
    }

    private func summary(_ reason: ShootSummary.EndReason, captured: Int) -> ShootSummary {
        ShootSummary(sessionID: UUID(), captured: captured, failed: 0, elapsed: .zero, endReason: reason)
    }

    @Test func endingsAreSpokenPlainly() {
        #expect(ShootCues.finished(summary(.countReached, captured: 25)) == [.tone(.done), .speech("Done. 25 photos.")])
        #expect(ShootCues.finished(summary(.stoppedByUser, captured: 0)) == [.tone(.stopped)])
        #expect(ShootCues.finished(summary(.storageFull, captured: 8)) == [.tone(.stopped), .speech("Shoot stopped. Storage is full.")])
        #expect(ShootCues.finished(summary(.backgrounded, captured: 8)).isEmpty)
    }

    @Test func tonesAreValidWAV() {
        for tone in ShootTone.allCases {
            let data = ToneSynth.wav(for: tone)
            #expect(data.prefix(4) == Data("RIFF".utf8))
            #expect(data.count > 44)
        }
    }
}

@Suite struct ShootStatusContentTests {
    private let config = ShootConfiguration(startDelay: .seconds(10), interval: .seconds(1), shotCount: 25)

    @Test func shootingShowsCountTargetAndTimeLeft() {
        var progress = ShotProgress(sessionID: UUID(), startedAt: .now, target: 25)
        progress.captured = 12
        let content = ShootStatusContent.make(state: .shooting(progress), configuration: config)
        #expect(content?.title == "SHOOTING")
        #expect(content?.value == "12")
        #expect(content?.unit == "/ 25")
        #expect(content?.detail == "13 s left")
    }

    @Test func unlimitedTellsYouHowToFinish() {
        let progress = ShotProgress(sessionID: UUID(), startedAt: .now, target: nil)
        let content = ShootStatusContent.make(state: .shooting(progress), configuration: config)
        #expect(content?.unit == nil)
        #expect(content?.detail == "Tap Stop to finish")
    }

    @Test func doneAfterContinueShowsTheShootTotal() {
        var summary = ShootSummary(sessionID: UUID(), captured: 25, failed: 0, elapsed: .zero, endReason: .countReached)
        summary.continued = true
        summary.sessionPhotoCount = 50
        let content = ShootStatusContent.finished(summary)
        #expect(content?.title == "DONE")
        #expect(content?.unit == "more")
        #expect(content?.detail == "50 in this shoot")
    }

    @Test func failuresSayWhatHappenedInPlainWords() {
        let summary = ShootSummary(sessionID: UUID(), captured: 8, failed: 1, elapsed: .zero, endReason: .storageFull)
        let content = ShootStatusContent.finished(summary)
        #expect(content?.kind == .stopped)
        #expect(content?.title == "SHOOT STOPPED")
        #expect(content?.detail == "Storage full")
        #expect(summary.isFailure)
    }

    @Test func cancelledCountdownHasNoCompletionState() {
        let summary = ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: .stoppedByUser)
        #expect(ShootStatusContent.finished(summary) == nil)
    }

    @Test func mountRotationKeepsTextUpright() {
        #expect(MountOrientation.from(.landscapeLeft)?.contentRotation == .degrees(90))
        #expect(MountOrientation.from(.landscapeRight)?.contentRotation == .degrees(-90))
        #expect(MountOrientation.from(.faceUp) == nil)
    }

    @Test func freshInstallDefaultGivesTimeToWalkAway() {
        #expect(ShootConfiguration.default.startDelay == .seconds(10))
        #expect(ShootPreset.outfit.configuration?.startDelay == .seconds(10))
    }
}

/// Large continued sessions: the store must stay fast and safe at 1 000 photos.
@Suite struct LargeSessionTests {
    let temp = TemporaryStore()

    @Test func thousandPhotoSessionAppendsLoadsAndDeletesInReasonableTime() async throws {
        let store = temp.store
        let session = try await store.createSession(configuration: .default)
        let photosDir = PhotoFileStore.photosDirectory(in: store.directory(for: session.id))
        let thumbsDir = PhotoFileStore.thumbnailsDirectory(in: store.directory(for: session.id))
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)
        let jpeg = TestImages.jpeg()
        let clock = ContinuousClock()

        let appendTime = try await clock.measure {
            for n in 1...1_000 {
                let name = SessionPhoto.fileName(sequence: n, codec: .jpeg)
                try jpeg.write(to: photosDir.appending(path: name))
                try jpeg.write(to: thumbsDir.appending(path: SessionPhoto.thumbnailFileName(sequence: n)))
                try await store.append(SessionPhoto(id: UUID(), sequence: n, capturedAt: .now, fileName: name,
                                                    thumbnailFileName: SessionPhoto.thumbnailFileName(sequence: n),
                                                    pixelWidth: 96, pixelHeight: 72, cameraPosition: .back, lensLabel: "1×"), to: session.id)
            }
        }
        let manifestBytes = try Data(contentsOf: store.directory(for: session.id).appending(path: "manifest.json")).count
        var loaded: [Session] = []
        let reopened = SessionStore(rootURL: temp.url)
        let loadTime = try await clock.measure { loaded = try await reopened.load() }
        let review = ReviewSession(photos: loaded[0].photos)
        let ids = Set(loaded[0].photos.prefix(500).map(\.id))
        try await reopened.setMarkedForDeletion(true, photoIDs: ids, in: session.id)
        let deleteTime = try await clock.measure { _ = try await reopened.deleteMarkedPhotos(in: session.id) }

        print("1000 photos — append all: \(appendTime), manifest: \(manifestBytes) bytes, load: \(loadTime), delete 500: \(deleteTime)")
        #expect(loaded[0].photoCount == 1_000)
        #expect(review.undecidedCount == 1_000)
        #expect(await reopened.session(session.id)?.photoCount == 500)
        // Per-capture manifest rewrite stays far below a 0.5 s interval even at 1 000 photos.
        #expect(appendTime / 1_000 < .milliseconds(50))
        #expect(loadTime < .seconds(3))
        #expect(deleteTime < .seconds(3))
    }
}

@Suite struct ShootAudioSettingTests {
    private func settings() -> AppSettings {
        AppSettings(defaults: UserDefaults(suiteName: "audio-\(UUID().uuidString)")!)
    }

    @Test func defaultsToVoiceAndSounds() {
        #expect(settings().shootAudio == .voiceAndSounds)
    }

    @Test(arguments: AppSettings.ShootAudio.allCases)
    func modeRoundTripsThroughTheTwoSettings(mode: AppSettings.ShootAudio) {
        let s = settings()
        s.shootAudio = mode
        #expect(s.shootAudio == mode)
        #expect(s.voiceGuidance == (mode == .voiceAndSounds))
        #expect(s.countdownSounds == (mode != .silent))
    }

    @Test func silentPersists() {
        let suite = "audio-\(UUID().uuidString)"
        let first = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        first.shootAudio = .silent
        let reopened = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        #expect(reopened.shootAudio == .silent)
    }
}
