import Foundation
import Testing
@testable import PhotoPilot

@Suite struct SessionStoreTests {
    let temp = TemporaryStore()
    var store: SessionStore { temp.store }

    private func record(_ sequence: Int) -> SessionPhoto {
        SessionPhoto(id: UUID(), sequence: sequence, capturedAt: .now, fileName: SessionPhoto.fileName(sequence: sequence, codec: .jpeg),
                     thumbnailFileName: SessionPhoto.thumbnailFileName(sequence: sequence), pixelWidth: 96, pixelHeight: 72,
                     cameraPosition: .back, lensLabel: "1×")
    }

    /// Writes real files through the file store and appends the record.
    private func addRealPhoto(_ sequence: Int, to session: Session) async throws -> SessionPhoto {
        let files = try await PhotoFileStore().save(FakeCapturer.photo(number: sequence), sequence: sequence, in: store.directory(for: session.id))
        let photo = SessionPhoto(id: UUID(), sequence: sequence, capturedAt: .now, fileName: files.fileName, thumbnailFileName: files.thumbnailFileName,
                                 pixelWidth: 96, pixelHeight: 72, cameraPosition: .back, lensLabel: nil)
        try await store.append(photo, to: session.id)
        return photo
    }

    @Test func createSessionWritesManifestAndDirectory() async throws {
        let session = try await store.createSession(configuration: .default)
        let dir = store.directory(for: session.id)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "manifest.json").path(percentEncoded: false)))
        #expect(session.title.hasPrefix("Photoshoot — "))
        #expect(session.schemaVersion == Session.currentSchemaVersion)
        #expect(await store.allSessions() == [session])
    }

    @Test func appendKeepsSequenceOrder() async throws {
        let session = try await store.createSession(configuration: .default)
        try await store.append(record(3), to: session.id)
        try await store.append(record(1), to: session.id)
        try await store.append(record(2), to: session.id)
        #expect(await store.session(session.id)?.photos.map(\.sequence) == [1, 2, 3])
    }

    @Test func persistsAcrossReload() async throws {
        let session = try await store.createSession(configuration: ShootConfiguration(startDelay: .seconds(5), interval: .milliseconds(500), shotCount: nil))
        _ = try await addRealPhoto(1, to: session)
        try await store.rename(session.id, to: "Bali Beach")
        try await store.endSession(session.id)
        let expected = try #require(await store.session(session.id))

        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        #expect(loaded == [expected])
        #expect(loaded[0].configuration.interval == .milliseconds(500))
        #expect(loaded[0].configuration.shotCount == nil)
    }

    @Test func renameBlankFallsBackToDefaultTitle() async throws {
        let session = try await store.createSession(configuration: .default)
        try await store.rename(session.id, to: "   ")
        #expect(await store.session(session.id)?.title == Session.defaultTitle(for: session.createdAt))
    }

    @Test func favoriteAndMarkPersistAcrossReload() async throws {
        let session = try await store.createSession(configuration: .default)
        let a = try await addRealPhoto(1, to: session)
        let b = try await addRealPhoto(2, to: session)
        try await store.setFavorite(true, photoIDs: [a.id], in: session.id)
        try await store.setMarkedForDeletion(true, photoIDs: [b.id], in: session.id)
        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        let photos = try #require(loaded.first?.photos)
        #expect(photos.map(\.isFavorite) == [true, false])
        #expect(photos.map(\.isMarkedForDeletion) == [false, true])
        #expect(loaded.first?.favoriteCount == 1)
        #expect(loaded.first?.markedForDeletionCount == 1)
    }

    @Test func deleteMarkedPhotosRemovesFilesAndEntries() async throws {
        let session = try await store.createSession(configuration: .default)
        let keep = try await addRealPhoto(1, to: session)
        let gone = try await addRealPhoto(2, to: session)
        try await store.setMarkedForDeletion(true, photoIDs: [gone.id], in: session.id)
        let removed = try await store.deleteMarkedPhotos(in: session.id)
        #expect(removed == 1)
        let after = try #require(await store.session(session.id))
        #expect(after.photos.map(\.id) == [keep.id])
        #expect(!FileManager.default.fileExists(atPath: store.photoURL(gone, in: session.id).path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: store.thumbnailURL(gone, in: session.id).path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: store.photoURL(keep, in: session.id).path(percentEncoded: false)))
    }

    @Test func deletePhotosToleratesAlreadyMissingFiles() async throws {
        let session = try await store.createSession(configuration: .default)
        let photo = record(1)
        try await store.append(photo, to: session.id)
        let removed = try await store.deletePhotos([photo.id], in: session.id)
        #expect(removed == 1)
        #expect(await store.session(session.id)?.photos.isEmpty == true)
    }

    @Test func deleteSessionRemovesDirectory() async throws {
        let session = try await store.createSession(configuration: .default)
        _ = try await addRealPhoto(1, to: session)
        try await store.deleteSession(session.id)
        #expect(!FileManager.default.fileExists(atPath: store.directory(for: session.id).path(percentEncoded: false)))
        #expect(await store.allSessions().isEmpty)
        await #expect(throws: SessionStoreError.sessionNotFound(session.id)) { try await store.deleteSession(session.id) }
    }

    @Test func reloadAdoptsOrphanPhotoFilesAndRegeneratesThumbnails() async throws {
        let session = try await store.createSession(configuration: .default)
        let photosDir = PhotoFileStore.photosDirectory(in: store.directory(for: session.id))
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try TestImages.jpeg(width: 120, height: 80).write(to: photosDir.appending(path: "000007.jpg"))

        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        let adopted = try #require(loaded.first?.photos.first)
        #expect(adopted.sequence == 7)
        #expect(adopted.pixelWidth == 120)
        #expect(FileManager.default.fileExists(atPath: reopened.thumbnailURL(adopted, in: session.id).path(percentEncoded: false)))
    }

    @Test func reloadRemovesOrphanThumbnails() async throws {
        let session = try await store.createSession(configuration: .default)
        _ = try await addRealPhoto(1, to: session)
        let thumbsDir = PhotoFileStore.thumbnailsDirectory(in: store.directory(for: session.id))
        let orphan = thumbsDir.appending(path: "000099.jpg")
        try TestImages.jpeg().write(to: orphan)
        let reopened = SessionStore(rootURL: temp.url)
        _ = try await reopened.load()
        #expect(!FileManager.default.fileExists(atPath: orphan.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: thumbsDir.appending(path: "000001.jpg").path(percentEncoded: false)))
    }

    @Test func reloadRegeneratesMissingThumbnailForKnownPhoto() async throws {
        let session = try await store.createSession(configuration: .default)
        let photo = try await addRealPhoto(1, to: session)
        let thumb = store.thumbnailURL(photo, in: session.id)
        try FileManager.default.removeItem(at: thumb)
        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        #expect(loaded.first?.photos.count == 1)
        #expect(FileManager.default.fileExists(atPath: thumb.path(percentEncoded: false)))
    }

    @Test func reloadDropsEntriesWhoseFileIsMissing() async throws {
        let session = try await store.createSession(configuration: .default)
        try await store.append(record(1), to: session.id)
        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        #expect(loaded.first?.photos.isEmpty == true)
    }

    @Test func corruptManifestIsQuarantinedAndRebuilt() async throws {
        let session = try await store.createSession(configuration: .default)
        _ = try await addRealPhoto(1, to: session)
        let manifest = store.directory(for: session.id).appending(path: "manifest.json")
        try Data("not json".utf8).write(to: manifest)

        let reopened = SessionStore(rootURL: temp.url)
        let loaded = try await reopened.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == session.id)
        #expect(loaded[0].photos.count == 1)
        #expect(FileManager.default.fileExists(atPath: manifest.appendingPathExtension("corrupt").path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: manifest.path(percentEncoded: false)))
    }

    @Test func markExportedPersists() async throws {
        let session = try await store.createSession(configuration: .default)
        let photo = record(1)
        try await store.append(photo, to: session.id)
        try await store.markExported([photo.id: "asset-123"], in: session.id)
        #expect(await store.session(session.id)?.photos[0].exportedAssetIdentifier == "asset-123")
        #expect(await store.session(session.id)?.exportedCount == 1)
    }

    @Test func storageUsedSumsBytes() async throws {
        let session = try await store.createSession(configuration: .default)
        let before = await store.storageUsed(for: session.id)
        let photo = try await addRealPhoto(1, to: session)
        let after = await store.storageUsed(for: session.id)
        let photoSize = try #require(try store.photoURL(photo, in: session.id).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(after - before >= Int64(photoSize))
        #expect(await store.storageUsed() == after)
    }

    @Test func eventsEmitOnEveryMutation() async throws {
        let stream = await store.events()
        var iterator = stream.makeAsyncIterator()
        let session = try await store.createSession(configuration: .default)
        guard case .updated(let created) = await iterator.next() else { throw ShootEngineTests.TestFailure("no update") }
        #expect(created.id == session.id)
        try await store.rename(session.id, to: "Dinner Outfit")
        guard case .updated(let renamed) = await iterator.next() else { throw ShootEngineTests.TestFailure("no update") }
        #expect(renamed.title == "Dinner Outfit")
        try await store.deleteSession(session.id)
        guard case .deleted(let id) = await iterator.next() else { throw ShootEngineTests.TestFailure("no delete") }
        #expect(id == session.id)
    }

    @Test func coverPhotoPrefersFavorite() {
        var session = Session(id: UUID(), title: "t", createdAt: .now, configuration: .default)
        var a = record(1), b = record(2)
        b.isFavorite = true
        a.isMarkedForDeletion = false
        session.photos = [a, b]
        #expect(session.coverPhoto?.id == b.id)
    }
}
