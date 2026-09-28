import Foundation

/// Main-actor cache of every session, fed by `SessionStore` events. Views read `sessions`;
/// mutations go through here to the store and come back as events, so there is one apply
/// path whether a change came from the review screen or the shoot engine.
@Observable
final class SessionLibrary {
    private(set) var sessions: [Session] = []
    private(set) var isLoaded = false
    private(set) var lastError: String?

    let store: SessionStore
    /// Second consumer of store events (the store itself has a single subscriber).
    @ObservationIgnored var onEvent: ((SessionStoreEvent) -> Void)?
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    init(store: SessionStore) {
        self.store = store
    }

    func load() async {
        if eventTask == nil {
            let stream = await store.events()
            eventTask = Task { [weak self] in
                for await event in stream {
                    guard let self else { return }
                    self.apply(event)
                }
            }
        }
        do {
            sessions = try await store.load()
            isLoaded = true
        } catch {
            lastError = error.localizedDescription
            Log.sessions.error("load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func session(_ id: UUID) -> Session? {
        sessions.first { $0.id == id }
    }

    // MARK: Paths

    nonisolated func photoURL(_ photo: SessionPhoto, in sessionID: UUID) -> URL { store.photoURL(photo, in: sessionID) }
    nonisolated func thumbnailURL(_ photo: SessionPhoto, in sessionID: UUID) -> URL { store.thumbnailURL(photo, in: sessionID) }

    // MARK: Mutations

    func rename(_ id: UUID, to title: String) async {
        await perform { try await store.rename(id, to: title) }
    }

    /// Deleting the session a shoot is writing into is refused; `isDeletable` tells the UI.
    var activeShootSessionID: (() -> UUID?)?

    func isDeletable(_ id: UUID) -> Bool {
        activeShootSessionID?() != id
    }

    func delete(_ id: UUID) async {
        guard isDeletable(id) else {
            lastError = "This session is still being shot. Stop the shoot first."
            return
        }
        await perform { try await store.deleteSession(id) }
    }

    func setFavorite(_ isFavorite: Bool, photoIDs: Set<UUID>, in id: UUID) async {
        await perform { try await store.setFavorite(isFavorite, photoIDs: photoIDs, in: id) }
    }

    func setReviewDecision(_ flags: ReviewFlags, photoID: UUID, in id: UUID) async {
        await perform { try await store.setReviewDecision(flags, photoID: photoID, in: id) }
    }

    func setMarkedForDeletion(_ isMarked: Bool, photoIDs: Set<UUID>, in id: UUID) async {
        await perform { try await store.setMarkedForDeletion(isMarked, photoIDs: photoIDs, in: id) }
    }

    @discardableResult
    func deleteMarkedPhotos(in id: UUID) async -> Int {
        var count = 0
        await perform { count = try await store.deleteMarkedPhotos(in: id) }
        return count
    }

    @discardableResult
    func deletePhotos(_ photoIDs: Set<UUID>, in id: UUID) async -> Int {
        var count = 0
        await perform { count = try await store.deletePhotos(photoIDs, in: id) }
        return count
    }

    func markExported(_ identifiers: [UUID: String], in id: UUID) async {
        await perform { try await store.markExported(identifiers, in: id) }
    }

    func storageUsed() async -> Int64 {
        await store.storageUsed()
    }

    func storageUsed(for id: UUID) async -> Int64 {
        await store.storageUsed(for: id)
    }

    private func perform(_ work: () async throws -> Void) async {
        do {
            try await work()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            Log.sessions.error("\(error.localizedDescription, privacy: .public)")
        }
    }

    private func apply(_ event: SessionStoreEvent) {
        defer { onEvent?(event) }
        switch event {
        case .updated(let session):
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index] = session
            } else {
                sessions.insert(session, at: sessions.firstIndex { $0.createdAt < session.createdAt } ?? sessions.endIndex)
            }
        case .deleted(let id):
            sessions.removeAll { $0.id == id }
        }
    }
}
