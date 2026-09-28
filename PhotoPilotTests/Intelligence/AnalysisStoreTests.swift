import Foundation
import Testing
@testable import PhotoPilot

@Suite struct AnalysisStoreTests {
    let temp = TemporaryStore()

    private func session(_ count: Int) async throws -> (Session, [SessionPhoto]) {
        var session = try await temp.store.createSession(configuration: .default)
        var photos: [SessionPhoto] = []
        for i in 1...count {
            let files = try await PhotoFileStore().save(FakeCapturer.photo(number: i), sequence: i, in: temp.store.directory(for: session.id))
            let photo = SessionPhoto(id: UUID(), sequence: i, capturedAt: .now, fileName: files.fileName, thumbnailFileName: files.thumbnailFileName,
                                     pixelWidth: 96, pixelHeight: 72, cameraPosition: .back, lensLabel: "1×", lensDisplayFactor: 1)
            session = try await temp.store.append(photo, to: session.id)
            photos.append(photo)
        }
        return (session, photos)
    }

    @Test func roundTripAndReconcile() async throws {
        let (session, photos) = try await session(3)
        let store = AnalysisStore(sessionStore: temp.store)
        let ids = Set(photos.map(\.id))
        try await store.update(session.id, photoIDs: ids) { analysis in
            for photo in photos {
                var entry = PhotoAnalysis(photoID: photo.id)
                entry.vision = FakeAnalyzer.stage()
                analysis.photos[photo.id] = entry
            }
            analysis.moments = [Moment(id: UUID(), photoIDs: photos.map(\.id), startedAt: .now, endedAt: .now, representativePhotoID: photos[0].id,
                                       recommendedPhotoIDs: [photos[0].id], reasonsByPhotoID: [photos[0].id: [.sharper]], assessment: nil)]
            analysis.momentsVersion = AnalysisPipeline.momentsVersion
            analysis.userChosenPhotoIDs = [photos[1].id]
        }
        #expect(FileManager.default.fileExists(atPath: store.analysisURL(for: session.id).path(percentEncoded: false)))

        let reopened = AnalysisStore(sessionStore: temp.store)
        let loaded = await reopened.analysis(for: session.id, photoIDs: ids)
        #expect(loaded.photos.count == 3)
        #expect(loaded.moments.count == 1)
        #expect(loaded.userChosenPhotoIDs == [photos[1].id])
        #expect(loaded.visionCompleteCount == 3)

        // A deleted photo drops its entry, invalidates the moments, forgets the choice.
        let fewer = await reopened.analysis(for: session.id, photoIDs: Set(photos.dropLast(2).map(\.id)))
        #expect(fewer.photos.count == 1)
        #expect(fewer.moments.isEmpty && fewer.momentsVersion == nil && fewer.picks == nil)
        #expect(fewer.userChosenPhotoIDs.isEmpty)
    }

    @Test func staleStageVersionCountsAsMissing() async throws {
        let (session, photos) = try await session(1)
        let store = AnalysisStore(sessionStore: temp.store)
        try await store.update(session.id, photoIDs: [photos[0].id]) { analysis in
            var entry = PhotoAnalysis(photoID: photos[0].id)
            var stage = FakeAnalyzer.stage()
            stage.version = AnalysisPipeline.visionVersion - 1
            entry.vision = stage
            analysis.photos[photos[0].id] = entry
        }
        let loaded = await store.analysis(for: session.id, photoIDs: [photos[0].id])
        #expect(loaded.photos[photos[0].id]?.hasCurrentVision == false)
        #expect(loaded.visionCompleteCount == 0)
    }

    @Test func corruptOrForeignSidecarIsDropped() async throws {
        let (session, photos) = try await session(1)
        let store = AnalysisStore(sessionStore: temp.store)
        try Data("not json".utf8).write(to: store.analysisURL(for: session.id))
        let loaded = await store.analysis(for: session.id, photoIDs: [photos[0].id])
        #expect(loaded.photos.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.analysisURL(for: session.id).path(percentEncoded: false)))

        var foreign = SessionAnalysis(sessionID: UUID())
        foreign.schemaVersion = 99
        try JSONEncoder().encode(foreign).write(to: store.analysisURL(for: session.id))
        await store.forget(session.id)
        #expect(await store.analysis(for: session.id, photoIDs: [photos[0].id]).photos.isEmpty)
    }

    @Test func sessionWithoutSidecarDecodesUnchanged() async throws {
        let (session, _) = try await session(2)
        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        #expect(loaded.first?.photos.count == 2)
        #expect(loaded.first?.id == session.id)
    }

    @Test func featurePrintsRoundTripAndPrune() async throws {
        let (session, photos) = try await session(2)
        let store = AnalysisStore(sessionStore: temp.store)
        try await store.setFeaturePrint([0.25, -1, 3.5], for: photos[0].id, in: session.id)
        try await store.setFeaturePrint(Array(repeating: 0.5, count: 768), for: photos[1].id, in: session.id)
        let reopened = AnalysisStore(sessionStore: temp.store)
        let prints = await reopened.featurePrints(for: session.id)
        #expect(prints[photos[0].id] == [0.25, -1, 3.5])
        #expect(prints[photos[1].id]?.count == 768)
        let pruned = try await reopened.pruneFeaturePrints(in: session.id, keeping: [photos[1].id])
        #expect(pruned.count == 1)
        #expect(AnalysisStore.readFeaturePrints(at: store.featurePrintsURL(for: session.id)).count == 1)
        #expect(AnalysisStore.readFeaturePrints(at: URL(filePath: "/nonexistent")).isEmpty)
    }

    @Test func resetRemovesDerivedFiles() async throws {
        let (session, photos) = try await session(1)
        let store = AnalysisStore(sessionStore: temp.store)
        try await store.update(session.id, photoIDs: [photos[0].id]) { $0.photos[photos[0].id] = PhotoAnalysis(photoID: photos[0].id) }
        try await store.setFeaturePrint([1], for: photos[0].id, in: session.id)
        await store.reset(session.id)
        #expect(!FileManager.default.fileExists(atPath: store.analysisURL(for: session.id).path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: store.featurePrintsURL(for: session.id).path(percentEncoded: false)))
        // The session's manifest and photos are untouched.
        #expect(await temp.store.session(session.id)?.photos.count == 1)
    }

    @Test func writeAfterSessionDeletionFailsWithoutRecreatingTheDirectory() async throws {
        let (session, photos) = try await session(1)
        let store = AnalysisStore(sessionStore: temp.store)
        try await temp.store.deleteSession(session.id)
        await #expect(throws: (any Error).self) {
            try await store.update(session.id, photoIDs: [photos[0].id]) { $0.photos[photos[0].id] = PhotoAnalysis(photoID: photos[0].id) }
        }
        #expect(!FileManager.default.fileExists(atPath: temp.store.directory(for: session.id).path(percentEncoded: false)))
    }
}
