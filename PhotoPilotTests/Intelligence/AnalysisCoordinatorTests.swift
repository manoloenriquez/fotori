import Foundation
import Testing
@testable import PhotoPilot

@Suite struct AnalysisCoordinatorTests {
    let temp = TemporaryStore()

    private func session(_ count: Int, startingAt sequence: Int = 1) async throws -> Session {
        let session = try await temp.store.createSession(configuration: .default)
        return try await add(count, to: session, startingAt: sequence)
    }

    private func add(_ count: Int, to session: Session, startingAt sequence: Int = 1) async throws -> Session {
        var session = session
        for i in sequence..<(sequence + count) {
            let files = try await PhotoFileStore().save(FakeCapturer.photo(number: i), sequence: i, in: temp.store.directory(for: session.id))
            let photo = SessionPhoto(id: UUID(), sequence: i, capturedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(i)), fileName: files.fileName,
                                     thumbnailFileName: files.thumbnailFileName, pixelWidth: 96, pixelHeight: 72, cameraPosition: .back, lensLabel: "1×", lensDisplayFactor: 1)
            session = try await temp.store.append(photo, to: session.id)
        }
        return session
    }

    private func makeCoordinator(_ analyzer: FakeAnalyzer) -> (AnalysisCoordinator, AnalysisStore) {
        let analysisStore = AnalysisStore(sessionStore: temp.store)
        return (AnalysisCoordinator(analysisStore: analysisStore, sessionStore: temp.store, analyzer: analyzer), analysisStore)
    }

    /// Waits until the coordinator reports the phase for a session.
    private func waitFor(_ coordinator: AnalysisCoordinator, _ id: UUID, timeout: Duration = .seconds(10), _ predicate: (AnalysisProgress) -> Bool) async -> AnalysisProgress? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let progress = await coordinator.progress(for: id), predicate(progress) { return progress }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await coordinator.progress(for: id)
    }

    @Test func analysesEveryPhotoOnceAndBuildsMomentsAndPicks() async throws {
        let session = try await session(6)
        let analyzer = FakeAnalyzer()
        let (coordinator, store) = makeCoordinator(analyzer)
        await coordinator.enqueue(session.id)
        let progress = await waitFor(coordinator, session.id) { $0.phase == .ready }
        #expect(progress?.phase == .ready)
        #expect(progress?.analyzed == 6 && progress?.total == 6)
        #expect(analyzer.callCount == 6)
        #expect(analyzer.maxInFlight <= 2)
        let analysis = await store.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
        #expect(analysis.moments.count >= 1)
        #expect(analysis.picks?.pickPhotoIDs.isEmpty == false)
        #expect(analysis.momentsAreCurrent && analysis.picksAreCurrent)

        // Re-queueing does not re-analyse.
        await coordinator.enqueue(session.id)
        _ = await waitFor(coordinator, session.id) { $0.phase == .ready }
        #expect(analyzer.callCount == 6)
    }

    @Test func appendedPhotosOnlyAnalyseTheNewOnes() async throws {
        var session = try await session(3)
        let analyzer = FakeAnalyzer()
        let (coordinator, store) = makeCoordinator(analyzer)
        await coordinator.enqueue(session.id)
        _ = await waitFor(coordinator, session.id) { $0.phase == .ready }
        session = try await add(2, to: session, startingAt: 4)
        await coordinator.enqueue(session.id)
        let progress = await waitFor(coordinator, session.id) { $0.phase == .ready && $0.analyzed == 5 }
        #expect(progress?.analyzed == 5)
        #expect(analyzer.callCount == 5)
        let analysis = await store.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
        #expect(analysis.photos.count == 5)
    }

    @Test func pausesWhileShootingAndResumes() async throws {
        let session = try await session(4)
        let analyzer = FakeAnalyzer()
        analyzer.setDelay(milliseconds: 30)
        let (coordinator, _) = makeCoordinator(analyzer)
        await coordinator.updateConditions(AnalysisConditions(isShooting: true))
        await coordinator.enqueue(session.id)
        try await Task.sleep(for: .milliseconds(200))
        #expect(analyzer.callCount == 0)
        await coordinator.updateConditions(AnalysisConditions(isShooting: false))
        let progress = await waitFor(coordinator, session.id) { $0.phase == .ready }
        #expect(progress?.phase == .ready)
        #expect(analyzer.callCount == 4)
    }

    @Test func seriousThermalStateRunsOneAtATime() async throws {
        let session = try await session(6)
        let analyzer = FakeAnalyzer()
        analyzer.setDelay(milliseconds: 20)
        let (coordinator, _) = makeCoordinator(analyzer)
        await coordinator.updateConditions(AnalysisConditions(thermalState: .serious))
        await coordinator.enqueue(session.id)
        _ = await waitFor(coordinator, session.id) { $0.phase == .ready }
        #expect(analyzer.maxInFlight == 1)
    }

    /// Waits until the analyzer has been asked about `fileName` exactly `count` times, then for
    /// the pass to settle.
    private func waitForCalls(_ analyzer: FakeAnalyzer, fileName: String, count: Int, coordinator: AnalysisCoordinator, sessionID: UUID) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline, analyzer.calls.filter({ $0.lastPathComponent == fileName }).count < count {
            try? await Task.sleep(for: .milliseconds(20))
        }
        _ = await waitFor(coordinator, sessionID) { $0.phase != .analyzing }
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test func failuresRetryUpToThreeTimesThenStop() async throws {
        let session = try await session(2)
        let analyzer = FakeAnalyzer()
        analyzer.fail(fileNamed: session.photos[0].fileName)
        let (coordinator, store) = makeCoordinator(analyzer)
        for attempt in 1...3 {
            await coordinator.enqueue(session.id)
            await waitForCalls(analyzer, fileName: session.photos[0].fileName, count: attempt, coordinator: coordinator, sessionID: session.id)
        }
        await coordinator.enqueue(session.id)   // fourth pass: given up, no further call
        _ = await waitFor(coordinator, session.id) { $0.phase != .analyzing }
        try? await Task.sleep(for: .milliseconds(50))
        let analysis = await store.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
        #expect(analysis.photos[session.photos[0].id]?.visionFailures == 3)
        #expect(analysis.photos[session.photos[1].id]?.hasCurrentVision == true)
        #expect(analyzer.calls.filter { $0.lastPathComponent == session.photos[0].fileName }.count == 3)
        // The good photo still yields a moment and a pick.
        #expect(analysis.picks?.pickPhotoIDs == [session.photos[1].id])

        // A fully failed session reports failure.
        let broken = try await self.session(1)
        analyzer.fail(fileNamed: broken.photos[0].fileName)
        for attempt in 1...3 {
            await coordinator.enqueue(broken.id)
            await waitForCalls(analyzer, fileName: broken.photos[0].fileName, count: attempt, coordinator: coordinator, sessionID: broken.id)
        }
        if case .failed = await coordinator.progress(for: broken.id)!.phase {} else { Issue.record("expected failed phase") }
    }

    @Test func deletedPhotosDropOutOfMomentsAndPicks() async throws {
        let session = try await session(4)
        let analyzer = FakeAnalyzer()
        let (coordinator, store) = makeCoordinator(analyzer)
        await coordinator.enqueue(session.id)
        _ = await waitFor(coordinator, session.id) { $0.phase == .ready }
        let removed = session.photos[0].id
        try await temp.store.deletePhotos([removed], in: session.id)
        await coordinator.buildMomentsAndPicks(session.id)
        let analysis = await store.analysis(for: session.id, photoIDs: Set(session.photos.dropFirst().map(\.id)))
        #expect(analysis.photos[removed] == nil)
        #expect(!analysis.moments.contains { $0.photoIDs.contains(removed) })
        #expect(analysis.picks?.pickPhotoIDs.contains(removed) == false)
        #expect(await store.featurePrints(for: session.id)[removed] == nil)
    }

    @Test func flagChangesRebuildPicksWithoutReanalysing() async throws {
        let session = try await session(3)
        let analyzer = FakeAnalyzer()
        let (coordinator, store) = makeCoordinator(analyzer)
        await coordinator.enqueue(session.id)
        _ = await waitFor(coordinator, session.id) { $0.phase == .ready }
        let last = session.photos[2].id
        try await temp.store.setFavorite(true, photoIDs: [last], in: session.id)
        await coordinator.buildMomentsAndPicks(session.id)
        let analysis = await store.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
        #expect(analysis.picks?.pickPhotoIDs.contains(last) == true)
        #expect(analyzer.callCount == 3)
    }
}
