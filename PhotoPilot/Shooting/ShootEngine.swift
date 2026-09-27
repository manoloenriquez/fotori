import Foundation

/// Outcome of one background save (file write + thumbnail + manifest append).
nonisolated enum SaveOutcome: Sendable {
    case saved(SessionPhoto)
    case failed(sequence: Int, error: any Error)
}

/// The single owner of shoot state. One task slot: `start` fails unless idle/finished.
///
/// The run task is never cancelled. `stop()` sets a flag, cancels only the current sleep
/// and opens the pause gate, so an in-flight capture and every pending save complete under
/// a non-cancelled task. Capture-then-sleep: each cycle awaits the capture, then sleeps
/// only the remainder of the interval. Saves run in a task group with at most
/// `maxSavesInFlight` outstanding; the loop waits for a slot before the next capture.
@Observable
final class ShootEngine {
    private(set) var state: ShootState = .idle
    private(set) var lastError: String?
    /// The session this shoot writes into, known from `start()` for a continued shoot and
    /// from session creation for a new one. The UI refuses to delete it while set.
    private(set) var targetSessionID: UUID?

    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, any Error>?
    @ObservationIgnored private var pauseGate: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var stopReason: ShootSummary.EndReason = .stoppedByUser
    @ObservationIgnored private var pendingPause: PauseReason?
    @ObservationIgnored private var progress: ShotProgress?
    @ObservationIgnored private var consecutiveSaveFailures = 0

    private let capturer: any PhotoCapturing
    private let store: SessionStore
    private let fileStore: any PhotoFileSaving
    private let clock: any Clock<Duration>
    private let feedback: any ShootFeedback
    private let availableStorage: () -> Int64?

    static let maxSavesInFlight = 3
    static let maxConsecutiveFailures = 3
    /// Headroom kept free beyond the shoot's own estimate.
    static let storageHeadroom: Int64 = 200_000_000

    init(
        capturer: any PhotoCapturing,
        store: SessionStore,
        fileStore: any PhotoFileSaving = PhotoFileStore(),
        clock: any Clock<Duration> = ContinuousClock(),
        feedback: any ShootFeedback,
        availableStorage: @escaping () -> Int64? = ShootEngine.systemAvailableStorage
    ) {
        self.capturer = capturer
        self.store = store
        self.fileStore = fileStore
        self.clock = clock
        self.feedback = feedback
        self.availableStorage = availableStorage
    }

    nonisolated static func systemAvailableStorage() -> Int64? {
        try? URL.applicationSupportDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    // MARK: Commands

    /// Starts a shoot. `continuing` appends to that existing session instead of creating
    /// one; the session is never created, renamed or deleted by a continued run.
    func start(
        _ configuration: ShootConfiguration,
        continuing sessionID: UUID? = nil,
        mirrorFrontPhotos: Bool = true,
        suppressShutterSound: Bool = false
    ) throws(ShootStartError) {
        guard runTask == nil, state.canStart else { throw .busy }
        if let available = availableStorage() {
            let required = configuration.estimatedBytes + Self.storageHeadroom
            if available < required {
                throw .insufficientStorage(requiredBytes: required, availableBytes: available)
            }
        }
        stopRequested = false
        pendingPause = nil
        stopReason = .stoppedByUser
        lastError = nil
        consecutiveSaveFailures = 0
        let request = CaptureRequest(prioritizeSpeed: configuration.prioritizesSpeed, mirrorFrontPhotos: mirrorFrontPhotos,
                                     suppressShutterSound: suppressShutterSound)
        state = .idle
        targetSessionID = sessionID
        runTask = Task { [self] in
            await run(configuration, continuing: sessionID, request: request)
        }
    }

    /// Ends the shoot after the in-flight capture and pending saves finish.
    func stop(reason: ShootSummary.EndReason = .stoppedByUser) {
        guard runTask != nil, !stopRequested else { return }
        stopRequested = true
        stopReason = reason
        if let progress = state.progress { state = .finishing(progress) }
        sleepTask?.cancel()
        pauseGate?.resume()
        pauseGate = nil
    }

    /// The camera reported an interruption; the loop pauses before its next capture.
    func cameraInterrupted(_ reason: String) {
        guard runTask != nil else { return }
        pendingPause = .cameraInterrupted(reason)
        // Don't sit out a long interval looking "shooting": reach the pause gate now.
        if case .shooting = state { sleepTask?.cancel() }
    }

    func cameraInterruptionEnded() {
        pendingPause = nil
        pauseGate?.resume()
        pauseGate = nil
    }

    func resume() {
        cameraInterruptionEnded()
    }

    func dismissSummary() {
        if case .finished = state { state = .idle }
    }

    /// For the app's background-task bracket: resolves when the run task exits.
    func waitUntilFinished() async {
        await runTask?.value
    }

    // MARK: Loop

    private func run(_ configuration: ShootConfiguration, continuing: UUID?, request: CaptureRequest) async {
        var summary = ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: .stoppedByUser)
        let elapsed = await clock.measure {
            summary = await runBody(configuration, continuing: continuing, request: request)
        }
        summary = ShootSummary(sessionID: summary.sessionID, captured: summary.captured, failed: summary.failed,
                               elapsed: elapsed, endReason: summary.endReason,
                               continued: summary.continued, sessionPhotoCount: summary.sessionPhotoCount)
        runTask = nil
        targetSessionID = nil
        state = .finished(summary)
        feedback.shootFinished(summary)
        Log.shoot.info("finished: captured=\(summary.captured) failed=\(summary.failed) reason=\(String(describing: summary.endReason), privacy: .public)")
    }

    private func runBody(_ configuration: ShootConfiguration, continuing: UUID?, request: CaptureRequest) async -> ShootSummary {
        // Countdown. Nothing is written until it ends, so a cancelled countdown leaves no trace.
        var remaining = Int(configuration.startDelay.totalSeconds.rounded())
        if remaining > 0 { feedback.countdownStarted(seconds: remaining) }
        while remaining > 0, !stopRequested {
            state = .countdown(remaining: remaining)
            feedback.countdownTick(remaining)
            await interruptibleSleep(.seconds(1))
            remaining -= 1
        }
        let isContinuing = continuing != nil
        if stopRequested {
            return ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: stopReason, continued: isContinuing)
        }

        // Resolve the target session and open a run on it.
        let sessionID: UUID
        let run: RunToken
        var nextSequence: Int
        let startedAt = Date.now
        var createdSessionID: UUID?
        do {
            if let continuing {
                guard await store.session(continuing) != nil else {
                    return ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: .sessionDeleted, continued: true)
                }
                sessionID = continuing
                nextSequence = try await store.nextSequence(for: continuing)
            } else {
                sessionID = try await store.createSession(configuration: configuration).id
                createdSessionID = sessionID
                targetSessionID = sessionID
                nextSequence = 1
            }
            run = try await store.beginRun(sessionID, configuration: configuration, startedAt: startedAt)
        } catch {
            lastError = error.localizedDescription
            Log.shoot.error("open run failed: \(error.localizedDescription, privacy: .public)")
            // Never leave an empty phantom shoot behind.
            if let createdSessionID { try? await store.deleteSession(createdSessionID) }
            let reason: ShootSummary.EndReason = if PhotoFileStore.isDiskFull(error) { .storageFull }
                else if case SessionStoreError.sessionNotFound = error { .sessionDeleted }
                else { .tooManyFailures }
            return ShootSummary(sessionID: nil, captured: 0, failed: 0, elapsed: .zero, endReason: reason, continued: isContinuing)
        }
        feedback.shootStarted(target: configuration.shotCount)

        var progress = ShotProgress(sessionID: sessionID, startedAt: startedAt, target: configuration.shotCount)
        self.progress = progress
        var endReason: ShootSummary.EndReason = .countReached
        var consecutiveFailures = 0
        let directory = store.directory(for: sessionID)
        let store = store
        let fileStore = fileStore

        await withTaskGroup(of: Void.self) { group in
            var savesInFlight = 0
            state = .shooting(progress)

            loop: while true {
                progress = self.progress ?? progress
                if stopRequested { endReason = stopReason; break }
                if let reason = pendingPause {
                    state = .paused(progress, reason: reason)
                    feedback.shootPaused()
                    await withCheckedContinuation { pauseGate = $0 }
                    pauseGate = nil
                    progress = self.progress ?? progress
                    if stopRequested { endReason = stopReason; break }
                    feedback.shootResumed()
                    state = .shooting(progress)
                }
                if progress.isComplete { break }

                // Back-pressure: never more than `maxSavesInFlight` saves outstanding.
                var waitedForSave = false
                while savesInFlight >= Self.maxSavesInFlight, await group.next() != nil {
                    savesInFlight -= 1
                    waitedForSave = true
                }
                progress = self.progress ?? progress
                if stopRequested { endReason = stopReason; break }

                var result: Result<CapturedPhoto, any Error> = .failure(CameraError.notConfigured)
                let latency = await clock.measure {
                    result = await capturer.capture(request)
                }
                progress = self.progress ?? progress

                switch result {
                case .success(let photo):
                    consecutiveFailures = 0
                    let sequence = nextSequence
                    nextSequence += 1
                    progress.captured += 1
                    savesInFlight += 1
                    feedback.photoCaptured(count: progress.captured, target: progress.target,
                                           shutterSoundSuppressed: photo.shutterSoundSuppressed)
                    group.addTask { [self] in
                        let outcome = await Self.save(photo, sequence: sequence, sessionID: sessionID, directory: directory,
                                                      fileStore: fileStore, store: store)
                        await self.account(outcome)
                    }
                case .failure(let error):
                    progress.failed += 1
                    consecutiveFailures += 1
                    lastError = error.localizedDescription
                    Log.shoot.error("capture failed: \(error.localizedDescription, privacy: .public)")
                    if consecutiveFailures >= Self.maxConsecutiveFailures, pendingPause == nil {
                        endReason = .tooManyFailures
                        self.progress = progress
                        publish(progress)
                        break loop
                    }
                }

                if progress.isComplete {
                    // Drain before declaring completion: a failed save decrements `captured`,
                    // and the loop then takes a replacement shot instead of finishing short.
                    self.progress = progress
                    publish(progress)
                    while savesInFlight > 0, await group.next() != nil { savesInFlight -= 1 }
                    progress = self.progress ?? progress
                    if progress.isComplete || stopRequested { break }
                }
                let sleepFor = configuration.interval - latency
                progress.limitedByDevice = configuration.interval > .zero && (sleepFor <= .zero || waitedForSave)
                self.progress = progress
                publish(progress)
                // A stop requested during the capture must not wait out the interval.
                if sleepFor > .zero, !stopRequested { await interruptibleSleep(sleepFor) }
            }

            self.progress = progress
            state = .finishing(progress)
            for await _ in group {}
        }

        progress = self.progress ?? progress
        self.progress = nil
        let runEndedAt = Date.now
        if progress.captured == 0 {
            // Nothing saved: a new session disappears; a continued one is left exactly as it was.
            if isContinuing {
                try? await store.abandonRun(run)
            } else {
                try? await store.deleteSession(sessionID)
            }
        } else {
            do {
                try await store.finishRun(run, endedAt: runEndedAt)
            } catch {
                // The photos are safe; only run bookkeeping failed. `reconcile` closes the
                // run on next launch from `activeRunStartedAt`.
                lastError = error.localizedDescription
                Log.shoot.error("finish run failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        let sessionPhotoCount = progress.captured == 0 ? nil : await store.session(sessionID)?.photoCount
        if stopRequested {
            switch stopReason {
            case .storageFull, .sessionDeleted, .tooManyFailures: endReason = stopReason
            default: break
            }
        }
        return ShootSummary(
            sessionID: progress.captured == 0 ? nil : sessionID,
            captured: progress.captured,
            failed: progress.failed,
            elapsed: .zero,
            endReason: endReason,
            continued: isContinuing,
            sessionPhotoCount: sessionPhotoCount
        )
    }

    /// Progress update that respects a pending stop (`.finishing` never regresses to `.shooting`).
    private func publish(_ progress: ShotProgress) {
        state = stopRequested ? .finishing(progress) : .shooting(progress)
    }

    /// Called on the main actor as each save completes, so a failed save is reflected in
    /// the counter (and a full disk stops the shoot) without waiting for the group to drain.
    private func account(_ outcome: SaveOutcome) {
        guard var progress else { return }
        switch outcome {
        case .saved:
            consecutiveSaveFailures = 0
            return
        case .failed(let sequence, let error):
            consecutiveSaveFailures += 1
            progress.captured -= 1
            progress.failed += 1
            self.progress = progress
            lastError = error.localizedDescription
            Log.shoot.error("save \(sequence) failed: \(error.localizedDescription, privacy: .public)")
            switch state {
            case .shooting: state = .shooting(progress)
            case .paused(_, let reason): state = .paused(progress, reason: reason)
            case .finishing: state = .finishing(progress)
            default: break
            }
            // Saves failing while captures succeed would otherwise retry forever.
            let reason: ShootSummary.EndReason?
            if PhotoFileStore.isDiskFull(error) {
                reason = .storageFull
            } else if case SessionStoreError.sessionNotFound = error {
                reason = .sessionDeleted
            } else if consecutiveSaveFailures >= Self.maxConsecutiveFailures {
                reason = .tooManyFailures
            } else {
                reason = nil
            }
            if let reason, !stopRequested {
                stopRequested = true
                stopReason = reason
                sleepTask?.cancel()
                pauseGate?.resume()
                pauseGate = nil
            }
        }
    }

    /// Suspends for `duration` unless `stop()` cancels the sleep first. Never throws into the loop.
    private func interruptibleSleep(_ duration: Duration) async {
        guard duration > .zero else { return }
        let clock = clock
        let task = Task { try await clock.sleep(for: duration) }
        sleepTask = task
        _ = try? await task.value
        sleepTask = nil   // only one sleep exists at a time
    }

    /// Runs on the concurrent pool: 5 MB write + thumbnail, then a tiny manifest append.
    @concurrent
    nonisolated private static func save(
        _ photo: CapturedPhoto, sequence: Int, sessionID: UUID, directory: URL,
        fileStore: any PhotoFileSaving, store: SessionStore
    ) async -> SaveOutcome {
        do {
            let files = try await fileStore.save(photo, sequence: sequence, in: directory)
            let record = SessionPhoto(
                id: UUID(), sequence: sequence, capturedAt: photo.capturedAt,
                fileName: files.fileName, thumbnailFileName: files.thumbnailFileName,
                pixelWidth: photo.pixelSize.width, pixelHeight: photo.pixelSize.height,
                cameraPosition: photo.cameraPosition, lensLabel: photo.lensLabel,
                lensDisplayFactor: photo.lensDisplayFactor
            )
            do {
                try await store.append(record, to: sessionID)
            } catch {
                // The manifest doesn't know this photo: remove the files, or the next launch's
                // reconcile would adopt a photo the run reported as failed.
                let photosDir = PhotoFileStore.photosDirectory(in: directory)
                let thumbsDir = PhotoFileStore.thumbnailsDirectory(in: directory)
                try? FileManager.default.removeItem(at: photosDir.appending(path: files.fileName))
                try? FileManager.default.removeItem(at: thumbsDir.appending(path: files.thumbnailFileName))
                // Deleted mid-run: don't let an empty folder resurrect the session.
                if case SessionStoreError.sessionNotFound = error,
                   (try? FileManager.default.contentsOfDirectory(atPath: photosDir.path(percentEncoded: false)))?.isEmpty ?? true {
                    try? FileManager.default.removeItem(at: directory)
                }
                throw error
            }
            return .saved(record)
        } catch {
            return .failed(sequence: sequence, error: error)
        }
    }
}
