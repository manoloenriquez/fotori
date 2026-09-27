import Foundation

/// Pure decision state for the card review: which photo is up, what was decided, and an
/// undo stack. Persisting decisions as favorite / marked-for-deletion flags is the view
/// model's job (`ReviewSession.flags(for:)` says what each decision means).
nonisolated struct ReviewSession: Equatable, Sendable {
    enum Decision: Equatable, Sendable {
        case keep, delete, favorite
    }

    struct Flags: Equatable, Sendable {
        var isFavorite: Bool
        var isMarkedForDeletion: Bool
    }

    private struct HistoryEntry: Equatable {
        let photoID: UUID
        let previousDecision: Decision?
        let previousIndex: Int
    }

    let photoIDs: [UUID]
    private let originalFlags: [UUID: Flags]
    private(set) var decisions: [UUID: Decision]
    private(set) var index: Int
    private var history: [HistoryEntry] = []

    /// Existing favorite / marked flags count as decisions, so reopening a review resumes
    /// at the first photo nobody has decided on yet.
    init(photos: [SessionPhoto]) {
        photoIDs = photos.map(\.id)
        originalFlags = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, Flags(isFavorite: $0.isFavorite, isMarkedForDeletion: $0.isMarkedForDeletion)) })
        var seeded: [UUID: Decision] = [:]
        for photo in photos {
            if photo.isMarkedForDeletion { seeded[photo.id] = .delete }
            else if photo.isFavorite { seeded[photo.id] = .favorite }
        }
        decisions = seeded
        index = photos.firstIndex { seeded[$0.id] == nil } ?? photos.count
    }

    var total: Int { photoIDs.count }
    var isComplete: Bool { index >= photoIDs.count }
    var current: UUID? { isComplete ? nil : photoIDs[index] }
    var upcoming: [UUID] { isComplete ? [] : Array(photoIDs[(index + 1)...].prefix(2)) }
    /// 1-based position for "47 / 163".
    var position: Int { min(index + 1, max(total, 1)) }
    var decidedCount: Int { decisions.count }
    var canUndo: Bool { !history.isEmpty }

    func decision(for id: UUID) -> Decision? { decisions[id] }

    var keepCount: Int { decisions.values.count { $0 == .keep } }
    var deleteCount: Int { decisions.values.count { $0 == .delete } }
    var favoriteCount: Int { decisions.values.count { $0 == .favorite } }
    var idsToDelete: [UUID] { photoIDs.filter { decisions[$0] == .delete } }

    /// Records the decision for the current photo and advances. Returns the photo decided on.
    @discardableResult
    mutating func decide(_ decision: Decision) -> UUID? {
        guard let id = current else { return nil }
        history.append(HistoryEntry(photoID: id, previousDecision: decisions[id], previousIndex: index))
        decisions[id] = decision
        index += 1
        return id
    }

    /// Reverts the last decision and moves back to that photo. Returns the photo restored.
    @discardableResult
    mutating func undo() -> UUID? {
        guard let entry = history.popLast() else { return nil }
        decisions[entry.photoID] = entry.previousDecision
        index = entry.previousIndex
        return entry.photoID
    }

    /// The favorite / marked flags a photo should carry given its decision. `keep` clears
    /// the deletion mark but leaves an earlier favorite alone; no decision means the
    /// original flags.
    func flags(for id: UUID) -> Flags {
        let original = originalFlags[id] ?? Flags(isFavorite: false, isMarkedForDeletion: false)
        switch decisions[id] {
        case .favorite: return Flags(isFavorite: true, isMarkedForDeletion: false)
        case .delete: return Flags(isFavorite: false, isMarkedForDeletion: true)
        case .keep: return Flags(isFavorite: original.isFavorite, isMarkedForDeletion: false)
        case nil: return original
        }
    }
}
