import Foundation

/// A snapshot of one session's progress for the UI.
nonisolated struct AnalysisProgress: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        case notAnalyzed
        case analyzing
        case paused(AnalysisPauseReason)
        case ready
        case failed(String)
    }
    var phase: Phase
    var analyzed: Int
    var total: Int
    var momentCount: Int
    var pickCount: Int
    /// Photos given up on after repeated failures; Picks are built without them.
    var failed: Int = 0
}

nonisolated enum AnalysisPauseReason: Sendable, Equatable {
    case shooting, lowPowerMode, thermal, memoryPressure

    var title: String {
        switch self {
        case .shooting: "Paused while shooting"
        case .lowPowerMode: "Paused in Low Power Mode"
        case .thermal: "Paused until the phone cools down"
        case .memoryPressure: "Paused"
        }
    }
}

/// Everything the coordinator reads about the outside world, so tests can drive it.
nonisolated struct AnalysisConditions: Sendable, Equatable {
    var isShooting = false
    var isLowPowerMode = false
    var thermalState: ProcessInfo.ThermalState = .nominal
    var memoryPressure = false

    var pauseReason: AnalysisPauseReason? {
        if isShooting { return .shooting }
        if isLowPowerMode { return .lowPowerMode }
        if thermalState == .critical { return .thermal }
        if memoryPressure { return .memoryPressure }
        return nil
    }

    var concurrency: Int {
        if pauseReason != nil { return 0 }
        return thermalState == .serious ? 1 : 2
    }
}

/// Runs the deterministic pipeline per session: Vision per photo (bounded), then Moments and
/// Picks for the session. Work is queued per session; a session is re-queued whenever its
/// photos or flags change. Nothing here is on the capture path and every result is a
/// checkpoint on disk, so being killed mid-way just means resuming next launch.
actor AnalysisCoordinator {
    private let analysisStore: AnalysisStore
    private let sessionStore: SessionStore
    private let analyzer: any PhotoAnalyzing
    private let clustering: ClusteringParameters
    /// Optional Foundation Models pass; nil on devices without it or when disabled.
    private var enhancer: ModelEnhancer?
    private let maxFailures = 3

    private var conditions = AnalysisConditions()
    private var queue: [UUID] = []
    private var running = false
    private var currentSession: UUID?
    private var pendingRerun: Set<UUID> = []
    private var progress: [UUID: AnalysisProgress] = [:]
    /// Session the user is looking at: processed first.
    private var prioritySession: UUID?
    /// Bumped by `invalidate`; work started under an older generation discards its results.
    private var generation: [UUID: Int] = [:]
    private var onProgress: (@Sendable (UUID, AnalysisProgress) -> Void)?
    private var onSessionFinished: (@Sendable (UUID) -> Void)?
    private var wakeup: CheckedContinuation<Void, Never>?

    init(analysisStore: AnalysisStore, sessionStore: SessionStore, analyzer: any PhotoAnalyzing,
         clustering: ClusteringParameters = .default) {
        self.analysisStore = analysisStore
        self.sessionStore = sessionStore
        self.analyzer = analyzer
        self.clustering = clustering
    }

    func setModelClient(_ client: (any LanguageModelClient)?) {
        enhancer = client.map { ModelEnhancer(client: $0) }
    }

    func setHandlers(progress: @escaping @Sendable (UUID, AnalysisProgress) -> Void,
                     finished: @escaping @Sendable (UUID) -> Void) {
        onProgress = progress
        onSessionFinished = finished
    }

    // MARK: Inputs

    func updateConditions(_ new: AnalysisConditions) {
        let wasPaused = conditions.pauseReason != nil
        conditions = new
        if wasPaused, new.pauseReason == nil { wake() }
        if new.pauseReason != nil, let current = currentSession {
            publish(current, phase: .paused(new.pauseReason!))
        }
    }

    func setPrioritySession(_ id: UUID?) {
        prioritySession = id
        if let id, let index = queue.firstIndex(of: id), index > 0 {
            queue.remove(at: index)
            queue.insert(id, at: 0)
        }
    }

    /// Queue (or re-queue) a session. Cheap; duplicates collapse.
    func enqueue(_ sessionID: UUID, front: Bool = false) {
        if currentSession == sessionID {
            pendingRerun.insert(sessionID)
            return
        }
        if let index = queue.firstIndex(of: sessionID) {
            if front { queue.remove(at: index); queue.insert(sessionID, at: 0) }
        } else if front || prioritySession == sessionID {
            queue.insert(sessionID, at: 0)
        } else {
            queue.append(sessionID)
        }
        run()
    }

    func enqueueAll(_ sessionIDs: [UUID]) {
        for id in sessionIDs where !queue.contains(id) && currentSession != id { queue.append(id) }
        run()
    }

    /// Discards whatever is in flight for this session (used before a reset).
    func invalidate(_ sessionID: UUID) {
        generation[sessionID, default: 0] += 1
    }

    func forget(_ sessionID: UUID) async {
        queue.removeAll { $0 == sessionID }
        pendingRerun.remove(sessionID)
        progress[sessionID] = nil
        await analysisStore.forget(sessionID)
    }

    func progress(for sessionID: UUID) -> AnalysisProgress? { progress[sessionID] }

    // MARK: Loop

    private func run() {
        guard !running else { return }
        running = true
        Task { await loop() }
    }

    private func loop() async {
        while true {
            while conditions.pauseReason != nil { await waitForWake() }
            guard !queue.isEmpty else { break }
            let sessionID = queue.removeFirst()
            currentSession = sessionID
            await process(sessionID)
            currentSession = nil
            if pendingRerun.remove(sessionID) != nil { queue.insert(sessionID, at: 0) }
        }
        running = false
    }

    private func waitForWake() async {
        await withCheckedContinuation { continuation in
            wakeup = continuation
        }
    }

    private func wake() {
        wakeup?.resume()
        wakeup = nil
    }

    // MARK: One session

    private func process(_ sessionID: UUID) async {
        let startGeneration = generation[sessionID, default: 0]
        guard let session = await sessionStore.session(sessionID) else { return }
        let photoIDs = Set(session.photos.map(\.id))
        var analysis = await analysisStore.analysis(for: sessionID, photoIDs: photoIDs)
        let pending = session.photos.filter { photo in
            let entry = analysis.photos[photo.id]
            return entry?.hasCurrentVision != true && (entry?.visionFailures ?? 0) < maxFailures
        }
        var analyzed = analysis.visionCompleteCount
        publish(sessionID, AnalysisProgress(phase: pending.isEmpty && analysis.picksAreCurrent ? .ready : .analyzing,
                                            analyzed: analyzed, total: session.photos.count,
                                            momentCount: analysis.moments.count, pickCount: analysis.picks?.pickPhotoIDs.count ?? 0))

        // Vision per photo, bounded by the current concurrency; the bound is re-read between
        // batches so thermal changes take effect quickly.
        var index = 0
        while index < pending.count {
            while conditions.pauseReason != nil {
                publish(sessionID, phase: .paused(conditions.pauseReason!))
                await waitForWake()
            }
            let width = max(1, conditions.concurrency)
            let batch = Array(pending[index..<min(pending.count, index + width)])
            index += batch.count
            let results = await withTaskGroup(of: (UUID, Result<VisionAnalysisResult, any Error>).self, returning: [(UUID, Result<VisionAnalysisResult, any Error>)].self) { group in
                for photo in batch {
                    let url = sessionStore.photoURL(photo, in: sessionID)
                    let analyzer = self.analyzer
                    group.addTask {
                        do { return (photo.id, .success(try await analyzer.analyze(photoAt: url))) }
                        catch { return (photo.id, .failure(error)) }
                    }
                }
                var out: [(UUID, Result<VisionAnalysisResult, any Error>)] = []
                for await result in group { out.append(result) }
                return out
            }
            // A reset happened while these ran: drop the results, the rerun starts clean.
            guard generation[sessionID, default: 0] == startGeneration else { return }
            // The session may have lost photos meanwhile; the store reconciles on write.
            guard let live = await sessionStore.session(sessionID) else { return }
            let liveIDs = Set(live.photos.map(\.id))
            // Feature prints first, so the stage never claims a print that isn't on disk.
            var printsWritten: Set<UUID> = []
            for (photoID, result) in results where liveIDs.contains(photoID) {
                if case .success(let output) = result, let print = output.featurePrint,
                   (try? await analysisStore.setFeaturePrint(print, for: photoID, in: sessionID)) != nil {
                    printsWritten.insert(photoID)
                }
            }
            let writtenPrints = printsWritten
            do {
                analysis = try await analysisStore.update(sessionID, photoIDs: liveIDs) { analysis in
                    for (photoID, result) in results where liveIDs.contains(photoID) {
                        var entry = analysis.photos[photoID] ?? PhotoAnalysis(photoID: photoID)
                        switch result {
                        case .success(let output):
                            var stage = output.stage
                            stage.hasFeaturePrint = writtenPrints.contains(photoID)
                            entry.vision = stage
                            entry.visionFailures = 0
                            entry.lastFailureReason = nil
                        case .failure(let error):
                            entry.visionFailures += 1
                            entry.lastFailureReason = error.localizedDescription
                        }
                        analysis.photos[photoID] = entry
                    }
                    analysis.momentsVersion = nil   // membership changed
                }
            } catch {
                Log.intelligence.error("analysis write failed for \(sessionID.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                publish(sessionID, phase: .failed("Couldn't save the analysis."))
                return
            }
            analyzed = analysis.visionCompleteCount
            publish(sessionID, AnalysisProgress(phase: .analyzing, analyzed: analyzed, total: live.photos.count,
                                                momentCount: analysis.moments.count, pickCount: analysis.picks?.pickPhotoIDs.count ?? 0))
        }

        guard generation[sessionID, default: 0] == startGeneration else { return }
        await buildMomentsAndPicks(sessionID)
        await enhanceWithModel(sessionID, generation: startGeneration)
    }

    /// Model verdicts and descriptions, after the deterministic result is already on disk and
    /// published. Runs at most once per session pass and never blocks anything else.
    private func enhanceWithModel(_ sessionID: UUID, generation startGeneration: Int) async {
        guard let enhancer, let session = await sessionStore.session(sessionID) else { return }
        let photoIDs = Set(session.photos.map(\.id))
        let analysis = await analysisStore.analysis(for: sessionID, photoIDs: photoIDs)
        let photosByID = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, $0) })
        let store = sessionStore
        let outcome = await enhancer.enhance(analysis, photoURL: { id in photosByID[id].map { store.photoURL($0, in: sessionID) } }, shouldContinue: { true })
        guard outcome.calls > 0, generation[sessionID, default: 0] == startGeneration else { return }
        do {
            let updated = try await analysisStore.update(sessionID, photoIDs: photoIDs) { analysis in
                for (photoID, stage) in outcome.semantics where analysis.photos[photoID] != nil {
                    analysis.photos[photoID]?.semantic = stage
                }
                for index in analysis.moments.indices {
                    guard let record = outcome.assessments[analysis.moments[index].id] else { continue }
                    analysis.moments[index].assessment = record
                    if record.applied {
                        analysis.moments[index].recommendedPhotoIDs = PicksAssessmentPolicy.apply(record, to: analysis.moments[index].recommendedPhotoIDs)
                        analysis.moments[index].reasonsByPhotoID.merge(record.reasonsByPhotoID) { _, model in model }
                    }
                }
            }
            if !outcome.assessments.isEmpty {
                await buildMomentsAndPicks(sessionID)
            } else {
                publish(sessionID, AnalysisProgress(phase: .ready, analyzed: updated.visionCompleteCount, total: session.photos.count,
                                                    momentCount: updated.moments.count, pickCount: updated.picks?.pickPhotoIDs.count ?? 0,
                                                    failed: progress[sessionID]?.failed ?? 0))
                onSessionFinished?(sessionID)
            }
            Log.intelligence.info("model pass for \(sessionID.uuidString, privacy: .public): \(outcome.calls) calls, \(outcome.failures) failures")
        } catch {
            Log.intelligence.error("model pass write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Clustering + ranking are cheap and pure: always rebuilt for the whole session from the
    /// cached stages, so appended photos, deletions and flag changes all take the same path.
    func buildMomentsAndPicks(_ sessionID: UUID) async {
        guard let session = await sessionStore.session(sessionID) else { return }
        let photoIDs = Set(session.photos.map(\.id))
        let prints = (try? await analysisStore.pruneFeaturePrints(in: sessionID, keeping: photoIDs)) ?? [:]
        do {
            let analysis = try await analysisStore.update(sessionID, photoIDs: photoIDs) { analysis in
                let analysedPhotos = session.photos.filter { analysis.photos[$0.id]?.hasCurrentVision == true }
                let inputs = analysedPhotos.map { photo in
                    ClusterInput(photoID: photo.id, capturedAt: photo.capturedAt, cameraPosition: photo.cameraPosition,
                                 lensFactor: photo.lensDisplayFactor.map { ($0 * 10).rounded() / 10 },
                                 likelyBlurred: analysis.photos[photo.id]?.vision?.likelyBlurred ?? false,
                                 featurePrint: prints[photo.id])
                }
                let previousAssessments = Dictionary(uniqueKeysWithValues: analysis.moments.compactMap { m in m.assessment.map { (Set(m.photoIDs), $0) } })
                var moments = MomentClusterer.cluster(inputs, parameters: clustering)
                // Keep a model verdict when the Moment's membership did not change.
                for index in moments.indices {
                    if let kept = previousAssessments[Set(moments[index].photoIDs)] { moments[index].assessment = kept }
                }
                let rankInputs = Dictionary(uniqueKeysWithValues: analysedPhotos.map { photo in
                    (photo.id, RankInput(photoID: photo.id, capturedAt: photo.capturedAt, isFavorite: photo.isFavorite,
                                         isRejected: photo.isMarkedForDeletion, vision: analysis.photos[photo.id]?.vision))
                })
                let built = PicksRanker.buildPicks(moments: moments, inputs: rankInputs, userChosen: analysis.userChosenPhotoIDs)
                analysis.moments = built.moments.map { moment in
                    var moment = moment
                    if let assessment = moment.assessment, assessment.applied {
                        moment.recommendedPhotoIDs = PicksAssessmentPolicy.apply(assessment, to: moment.recommendedPhotoIDs)
                        moment.reasonsByPhotoID.merge(assessment.reasonsByPhotoID) { _, model in model }
                    }
                    return moment
                }
                analysis.momentsVersion = AnalysisPipeline.momentsVersion
                analysis.picks = built.picks
                if !analysis.moments.isEmpty {
                    // Re-derive picks from the (possibly model-adjusted) moments.
                    let momentPicks = analysis.moments.compactMap { moment -> UUID? in
                        moment.photoIDs.first { analysis.userChosenPhotoIDs.contains($0) && rankInputs[$0]?.isRejected != true } ?? moment.recommended
                    }
                    let favorites = rankInputs.values.filter { $0.isFavorite && !$0.isRejected }.map(\.photoID)
                    let all = Set(momentPicks).union(favorites)
                    analysis.picks = SessionPicks(pickPhotoIDs: session.photos.filter { all.contains($0.id) }.map(\.id), builtAt: .now)
                }
            }
            let failed = analysis.photos.values.filter { $0.visionFailures >= maxFailures }.count
            // Some failures still leave useful Picks: stay ready and report the count. Only a
            // shoot where nothing could be analysed is a failure.
            let phase: AnalysisProgress.Phase = failed == session.photos.count && !session.photos.isEmpty
                ? .failed("Couldn't analyze these photos.") : .ready
            publish(sessionID, AnalysisProgress(phase: phase, analyzed: analysis.visionCompleteCount, total: session.photos.count,
                                                momentCount: analysis.moments.count, pickCount: analysis.picks?.pickPhotoIDs.count ?? 0,
                                                failed: failed))
            onSessionFinished?(sessionID)
        } catch {
            Log.intelligence.error("moments/picks failed for \(sessionID.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            publish(sessionID, phase: .failed("Couldn't build Picks."))
        }
    }

    // MARK: Progress

    private func publish(_ sessionID: UUID, _ value: AnalysisProgress) {
        progress[sessionID] = value
        onProgress?(sessionID, value)
    }

    private func publish(_ sessionID: UUID, phase: AnalysisProgress.Phase) {
        var value = progress[sessionID] ?? AnalysisProgress(phase: phase, analyzed: 0, total: 0, momentCount: 0, pickCount: 0)
        value.phase = phase
        publish(sessionID, value)
    }
}

/// How a validated model verdict changes the deterministic order (policy from §E).
nonisolated enum PicksAssessmentPolicy {
    /// The model's best moves to the front only if it was already in the deterministic top 2.
    static func apply(_ assessment: MomentAssessmentRecord, to deterministic: [UUID]) -> [UUID] {
        guard let best = assessment.rankedPhotoIDs.first, deterministic.prefix(2).contains(best) else { return deterministic }
        return [best] + deterministic.filter { $0 != best }
    }

    static func shouldApply(_ rankedPhotoIDs: [UUID], deterministic: [UUID]) -> Bool {
        guard let best = rankedPhotoIDs.first else { return false }
        return deterministic.prefix(2).contains(best)
    }
}
