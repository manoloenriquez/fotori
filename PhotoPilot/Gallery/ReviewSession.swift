import Foundation

/// Pure decision state for the card review: which photo is up, what was decided, and an
/// undo stack. Persisting decisions is the view's job (`flags(for:)` says what each
/// decision means on disk).
///
/// Review visits **undecided** photos only. Decisions already on disk — favorite, reject,
/// or kept (`reviewedAt`) — are skipped wherever they sit, so reviewing again after
/// Continue Shoot starts on the first new frame and never shows a decided one.
nonisolated struct ReviewSession: Equatable, Sendable {
    enum Decision: Equatable, Sendable {
        case keep, delete, favorite
    }

    typealias Flags = ReviewFlags

    private struct HistoryEntry: Equatable {
        let photoID: UUID
        let previousDecision: Decision?
        let previousIndex: Int
    }

    let photoIDs: [UUID]
    private let originalFlags: [UUID: Flags]
    private(set) var decisions: [UUID: Decision]
    /// Index of the current (undecided) photo, or `photoIDs.count` when none remain.
    private(set) var index: Int
    private var history: [HistoryEntry] = []

    init(photos: [SessionPhoto]) {
        photoIDs = photos.map(\.id)
        originalFlags = Dictionary(uniqueKeysWithValues: photos.map {
            ($0.id, Flags(isFavorite: $0.isFavorite, isMarkedForDeletion: $0.isMarkedForDeletion, isReviewed: $0.reviewedAt != nil))
        })
        var seeded: [UUID: Decision] = [:]
        for photo in photos {
            if photo.isMarkedForDeletion { seeded[photo.id] = .delete }
            else if photo.isFavorite { seeded[photo.id] = .favorite }
            else if photo.reviewedAt != nil { seeded[photo.id] = .keep }
        }
        decisions = seeded
        index = 0
        index = nextUndecided(from: 0)
    }

    var total: Int { photoIDs.count }
    var isComplete: Bool { index >= photoIDs.count }
    var current: UUID? { isComplete ? nil : photoIDs[index] }
    /// The next two undecided photos after the current one (for the stack and prefetch).
    var upcoming: [UUID] {
        guard !isComplete else { return [] }
        return Array(photoIDs[(index + 1)...].lazy.filter { decisions[$0] == nil }.prefix(2))
    }
    /// 1-based position for "21 / 50": decided so far plus the one on screen.
    var position: Int { min(decidedCount + 1, max(total, 1)) }
    var decidedCount: Int { decisions.count }
    var undecidedCount: Int { total - decidedCount }
    var canUndo: Bool { !history.isEmpty }

    func decision(for id: UUID) -> Decision? { decisions[id] }

    var keepCount: Int { decisions.values.count { $0 == .keep } }
    var deleteCount: Int { decisions.values.count { $0 == .delete } }
    var favoriteCount: Int { decisions.values.count { $0 == .favorite } }
    var idsToDelete: [UUID] { photoIDs.filter { decisions[$0] == .delete } }

    /// Records the decision for the current photo and moves to the next undecided one.
    @discardableResult
    mutating func decide(_ decision: Decision) -> UUID? {
        guard let id = current else { return nil }
        history.append(HistoryEntry(photoID: id, previousDecision: decisions[id], previousIndex: index))
        decisions[id] = decision
        index = nextUndecided(from: index + 1)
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

    /// The flags a photo should carry given its decision. Any decision marks it reviewed;
    /// `keep` clears a reject but leaves an earlier favorite alone; no decision means the
    /// original flags (so undo restores exactly what was on disk).
    func flags(for id: UUID) -> Flags {
        let original = originalFlags[id] ?? Flags(isFavorite: false, isMarkedForDeletion: false, isReviewed: false)
        switch decisions[id] {
        case .favorite: return Flags(isFavorite: true, isMarkedForDeletion: false, isReviewed: true)
        case .delete: return Flags(isFavorite: false, isMarkedForDeletion: true, isReviewed: true)
        case .keep: return Flags(isFavorite: original.isFavorite, isMarkedForDeletion: false, isReviewed: true)
        case nil: return original
        }
    }

    /// First undecided index at or after `start`, wrapping to earlier gaps; `total` if none.
    private func nextUndecided(from start: Int) -> Int {
        if let forward = photoIDs.indices.dropFirst(start).first(where: { decisions[photoIDs[$0]] == nil }) { return forward }
        return photoIDs.indices.first(where: { decisions[photoIDs[$0]] == nil }) ?? photoIDs.count
    }
}
