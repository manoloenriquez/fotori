import Foundation

nonisolated enum ExportMode: Sendable, Equatable {
    case single(UUID)
    case selected(Set<UUID>)
    case favorites
    case all

    var title: String {
        switch self {
        case .single: "photo"
        case .selected(let ids): "\(ids.count) selected"
        case .favorites: "favorites"
        case .all: "all photos"
        }
    }
}

/// Pure export planning: which photos, in what batches, and how many were skipped because
/// they are already in Photos.
nonisolated enum ExportSelection {
    static let batchSize = 20

    struct Resolution: Equatable, Sendable {
        var toExport: [SessionPhoto]
        var skippedExported: Int
    }

    /// `.all` and `.favorites` leave out photos marked for deletion; explicit selections
    /// and single exports do exactly what was asked. Already-exported photos are skipped
    /// unless `includeExported`.
    static func resolve(photos: [SessionPhoto], mode: ExportMode, includeExported: Bool) -> Resolution {
        let candidates: [SessionPhoto] = switch mode {
        case .single(let id): photos.filter { $0.id == id }
        case .selected(let ids): photos.filter { ids.contains($0.id) }
        case .favorites: photos.filter { $0.isFavorite && !$0.isMarkedForDeletion }
        case .all: photos.filter { !$0.isMarkedForDeletion }
        }
        if includeExported { return Resolution(toExport: candidates, skippedExported: 0) }
        let fresh = candidates.filter { !$0.isExported }
        return Resolution(toExport: fresh, skippedExported: candidates.count - fresh.count)
    }

    static func batches(_ photos: [SessionPhoto], size: Int = batchSize) -> [[SessionPhoto]] {
        stride(from: 0, to: photos.count, by: size).map { Array(photos[$0..<min($0 + size, photos.count)]) }
    }
}
