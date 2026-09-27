import Foundation

nonisolated enum SessionStoreEvent: Sendable {
    case updated(Session)
    case deleted(UUID)
}

nonisolated enum SessionStoreError: Error, Sendable, Equatable {
    case sessionNotFound(UUID)
    case notLoaded
}

/// Owns every `manifest.json` under the sessions root. Photo bytes never pass through
/// here: the shoot engine writes files via `PhotoFileStore`, then appends the record.
///
/// Layout: `<root>/<session-uuid>/{manifest.json, photos/000001.heic, thumbs/000001.jpg}`.
/// Write order photo → thumb → manifest and delete order files → manifest, together with
/// `reconcile` on load, mean a crash at any point leaves a state the next launch repairs.
actor SessionStore {
    static let manifestFileName = "manifest.json"

    nonisolated let rootURL: URL
    private let fileStore = PhotoFileStore()
    private var sessions: [UUID: Session] = [:]
    private var continuation: AsyncStream<SessionStoreEvent>.Continuation?
    private(set) var isLoaded = false

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    nonisolated static func defaultRootURL() -> URL {
        URL.applicationSupportDirectory.appending(path: "Sessions", directoryHint: .isDirectory)
    }

    // MARK: Paths (pure, usable from any isolation)

    nonisolated func directory(for sessionID: UUID) -> URL {
        rootURL.appending(path: sessionID.uuidString, directoryHint: .isDirectory)
    }

    nonisolated func photoURL(_ photo: SessionPhoto, in sessionID: UUID) -> URL {
        PhotoFileStore.photosDirectory(in: directory(for: sessionID)).appending(path: photo.fileName)
    }

    nonisolated func thumbnailURL(_ photo: SessionPhoto, in sessionID: UUID) -> URL {
        PhotoFileStore.thumbnailsDirectory(in: directory(for: sessionID)).appending(path: photo.thumbnailFileName)
    }

    private nonisolated func manifestURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appending(path: Self.manifestFileName)
    }

    // MARK: Events

    /// Single subscriber.
    func events() -> AsyncStream<SessionStoreEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: SessionStoreEvent.self)
        self.continuation = continuation
        return stream
    }

    // MARK: Loading

    /// Reads every manifest, repairs each against the files on disk, and returns sessions
    /// newest first. Safe to call more than once.
    func load() async throws -> [Session] {
        let fm = FileManager.default
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let entries = try fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey])
        var loaded: [UUID: Session] = [:]
        for entry in entries {
            guard let id = UUID(uuidString: entry.lastPathComponent),
                  (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            var session = readManifest(for: id) ?? rebuiltSession(id: id, directory: entry)
            let changed = await reconcile(&session)
            if changed {
                try? write(session)
            }
            loaded[id] = session
        }
        // A shoot may have started while manifests were being read: in-memory state wins.
        sessions = loaded.merging(sessions) { _, live in live }
        isLoaded = true
        Log.sessions.info("loaded \(loaded.count) sessions")
        return allSessions()
    }

    private func readManifest(for id: UUID) -> Session? {
        let url = manifestURL(for: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            var session = try JSONDecoder().decode(Session.self, from: data)
            session.photos.sort { $0.sequence < $1.sequence }
            return session
        } catch {
            Log.sessions.error("manifest \(id.uuidString, privacy: .public) corrupt: \(error.localizedDescription, privacy: .public)")
            let quarantine = url.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: quarantine)
            try? FileManager.default.moveItem(at: url, to: quarantine)
            return nil
        }
    }

    private func rebuiltSession(id: UUID, directory: URL) -> Session {
        let created = (try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
        return Session(id: id, title: Session.defaultTitle(for: created), createdAt: created, configuration: .default)
    }

    /// Drops entries whose photo file is gone and adopts photo files the manifest does not
    /// know about (regenerating thumbnails as needed). Returns whether anything changed.
    private func reconcile(_ session: inout Session) async -> Bool {
        let fm = FileManager.default
        let dir = directory(for: session.id)
        let photosDir = PhotoFileStore.photosDirectory(in: dir)
        let onDisk = Set((try? fm.contentsOfDirectory(atPath: photosDir.path(percentEncoded: false))) ?? [])
        var changed = false

        let before = session.photos.count
        session.photos.removeAll { !onDisk.contains($0.fileName) }
        if session.photos.count != before { changed = true }

        // Thumbnails are derived: regenerate any that went missing for known photos.
        for photo in session.photos {
            let thumbURL = thumbnailURL(photo, in: session.id)
            guard !fm.fileExists(atPath: thumbURL.path(percentEncoded: false)) else { continue }
            try? await fileStore.regenerateThumbnail(forPhotoAt: photoURL(photo, in: session.id), to: thumbURL)
        }

        let known = Set(session.photos.map(\.fileName))
        for name in onDisk.subtracting(known).sorted() {
            guard let sequence = SessionPhoto.sequence(fromFileName: name) else { continue }
            let photoURL = photosDir.appending(path: name)
            guard let size = PhotoFileStore.imageSize(at: photoURL) else { continue }
            let thumbName = SessionPhoto.thumbnailFileName(sequence: sequence)
            let thumbURL = PhotoFileStore.thumbnailsDirectory(in: dir).appending(path: thumbName)
            if !fm.fileExists(atPath: thumbURL.path(percentEncoded: false)) {
                do { try await fileStore.regenerateThumbnail(forPhotoAt: photoURL, to: thumbURL) } catch { continue }
            }
            let capturedAt = (try? photoURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? session.createdAt
            session.photos.append(SessionPhoto(
                id: UUID(), sequence: sequence, capturedAt: capturedAt, fileName: name, thumbnailFileName: thumbName,
                pixelWidth: size.width, pixelHeight: size.height, cameraPosition: .back, lensLabel: nil
            ))
            changed = true
            let sessionID = session.id.uuidString
            Log.sessions.notice("adopted orphan photo \(name, privacy: .public) into \(sessionID, privacy: .public)")
        }
        if changed { session.photos.sort { $0.sequence < $1.sequence } }

        // Thumbnails are derived data: drop any that no longer belong to a photo.
        let thumbsDir = PhotoFileStore.thumbnailsDirectory(in: dir)
        let referencedThumbs = Set(session.photos.map(\.thumbnailFileName))
        for name in (try? fm.contentsOfDirectory(atPath: thumbsDir.path(percentEncoded: false))) ?? [] where !referencedThumbs.contains(name) {
            try? fm.removeItem(at: thumbsDir.appending(path: name))
        }
        return changed
    }

    // MARK: Reads

    func allSessions() -> [Session] {
        sessions.values.sorted { $0.createdAt > $1.createdAt }
    }

    func session(_ id: UUID) -> Session? {
        sessions[id]
    }

    // MARK: Writes

    func createSession(configuration: ShootConfiguration, createdAt: Date = .now) throws -> Session {
        let session = Session(id: UUID(), title: Session.defaultTitle(for: createdAt), createdAt: createdAt, configuration: configuration)
        try FileManager.default.createDirectory(at: directory(for: session.id), withIntermediateDirectories: true)
        try write(session)
        return session
    }

    @discardableResult
    func append(_ photo: SessionPhoto, to id: UUID) throws -> Session {
        try mutate(id) { session in
            let index = session.photos.firstIndex { $0.sequence > photo.sequence } ?? session.photos.endIndex
            session.photos.insert(photo, at: index)
        }
    }

    func endSession(_ id: UUID, at date: Date = .now) throws {
        try mutate(id) { $0.endedAt = date }
    }

    func rename(_ id: UUID, to title: String) throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try mutate(id) { $0.title = trimmed.isEmpty ? Session.defaultTitle(for: $0.createdAt) : trimmed }
    }

    func setFavorite(_ isFavorite: Bool, photoIDs: Set<UUID>, in id: UUID) throws {
        try mutate(id) { session in
            for index in session.photos.indices where photoIDs.contains(session.photos[index].id) {
                session.photos[index].isFavorite = isFavorite
            }
        }
    }

    func setMarkedForDeletion(_ isMarked: Bool, photoIDs: Set<UUID>, in id: UUID) throws {
        try mutate(id) { session in
            for index in session.photos.indices where photoIDs.contains(session.photos[index].id) {
                session.photos[index].isMarkedForDeletion = isMarked
            }
        }
    }

    func markExported(_ identifiers: [UUID: String], in id: UUID) throws {
        try mutate(id) { session in
            for index in session.photos.indices {
                if let identifier = identifiers[session.photos[index].id] {
                    session.photos[index].exportedAssetIdentifier = identifier
                }
            }
        }
    }

    /// Deletes the photos currently marked. Returns how many were removed.
    @discardableResult
    func deleteMarkedPhotos(in id: UUID) throws -> Int {
        guard let session = sessions[id] else { throw SessionStoreError.sessionNotFound(id) }
        return try deletePhotos(Set(session.photos.filter(\.isMarkedForDeletion).map(\.id)), in: id)
    }

    /// Files first, then the manifest. If a file removal fails midway, the manifest is
    /// still rewritten for the ones that were removed, then the error is rethrown.
    @discardableResult
    func deletePhotos(_ photoIDs: Set<UUID>, in id: UUID) throws -> Int {
        guard let session = sessions[id] else { throw SessionStoreError.sessionNotFound(id) }
        let fm = FileManager.default
        var removed: Set<UUID> = []
        var failure: (any Error)?
        for photo in session.photos where photoIDs.contains(photo.id) {
            do {
                try removeIfPresent(photoURL(photo, in: id), fm)
            } catch {
                failure = error
                break
            }
            // The photo is gone, so the entry must go regardless of the derived thumbnail.
            removed.insert(photo.id)
            do {
                try removeIfPresent(thumbnailURL(photo, in: id), fm)
            } catch {
                Log.sessions.error("thumbnail removal failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if !removed.isEmpty {
            try mutate(id) { $0.photos.removeAll { removed.contains($0.id) } }
        }
        if let failure { throw failure }
        return removed.count
    }

    private func removeIfPresent(_ url: URL, _ fm: FileManager) throws {
        do {
            try fm.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
        }
    }

    func deleteSession(_ id: UUID) throws {
        guard sessions[id] != nil else { throw SessionStoreError.sessionNotFound(id) }
        let dir = directory(for: id)
        if FileManager.default.fileExists(atPath: dir.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: dir)
        }
        sessions[id] = nil
        continuation?.yield(.deleted(id))
        Log.sessions.info("deleted session \(id.uuidString, privacy: .public)")
    }

    // MARK: Storage

    func storageUsed() -> Int64 {
        PhotoFileStore.directorySize(rootURL)
    }

    func storageUsed(for id: UUID) -> Int64 {
        PhotoFileStore.directorySize(directory(for: id))
    }

    // MARK: Internals

    @discardableResult
    private func mutate(_ id: UUID, _ change: (inout Session) throws -> Void) throws -> Session {
        guard var session = sessions[id] else { throw SessionStoreError.sessionNotFound(id) }
        try change(&session)
        try write(session)
        return session
    }

    private func write(_ session: Session) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(session)
        try data.write(to: manifestURL(for: session.id), options: .atomic)
        sessions[session.id] = session
        continuation?.yield(.updated(session))
    }
}
