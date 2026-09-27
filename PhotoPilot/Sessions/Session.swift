import Foundation

/// One photoshoot. Value type persisted as `manifest.json`; photo bytes live beside it.
nonisolated struct Session: Codable, Identifiable, Sendable, Hashable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = Session.currentSchemaVersion
    let id: UUID
    var title: String
    let createdAt: Date
    var endedAt: Date?
    /// Configuration of the most recent run (the only run for pre-v0.2 sessions).
    var configuration: ShootConfiguration
    /// Kept sorted by `sequence`.
    var photos: [SessionPhoto] = []
    // v0.2, all optional so older manifests decode unchanged.
    /// Time spent shooting, summed across runs. `nil` for single-run pre-v0.2 sessions.
    var shootingSeconds: Double?
    /// Number of runs that added photos. `nil` means one run (pre-v0.2).
    var runCount: Int?
    /// Set while a run is in progress; a crash leaves it behind and `reconcile` folds it in.
    var activeRunStartedAt: Date?

    var photoCount: Int { photos.count }
    var favoriteCount: Int { photos.count { $0.isFavorite } }
    var markedForDeletionCount: Int { photos.count { $0.isMarkedForDeletion } }
    var exportedCount: Int { photos.count { $0.exportedAssetIdentifier != nil } }
    var reviewedCount: Int { photos.count(where: \.isDecided) }
    var undecidedCount: Int { photoCount - reviewedCount }
    var effectiveRunCount: Int { runCount ?? (photos.isEmpty ? 0 : 1) }

    /// Shooting time. Multi-run sessions sum their runs rather than spanning the gaps.
    var duration: Duration? {
        if let shootingSeconds { return .seconds(shootingSeconds) }
        guard let endedAt else { return nil }
        return .seconds(endedAt.timeIntervalSince(createdAt))
    }

    /// The most recent photo, used to restore camera side and zoom for Continue Shoot.
    var lastPhoto: SessionPhoto? { photos.max { $0.sequence < $1.sequence } }

    /// The cover: first favorite, else the first photo.
    var coverPhoto: SessionPhoto? {
        photos.first { $0.isFavorite && !$0.isMarkedForDeletion } ?? photos.first { !$0.isMarkedForDeletion } ?? photos.first
    }

    func photo(id: UUID) -> SessionPhoto? { photos.first { $0.id == id } }

    /// "Photoshoot — 9:42 PM". The library already groups by day, so the time is what
    /// tells two shoots on the same day apart. Continuing a shoot never renames it.
    static func defaultTitle(for date: Date) -> String {
        "Photoshoot — " + date.formatted(date: .omitted, time: .shortened)
    }
}

nonisolated struct SessionPhoto: Codable, Identifiable, Sendable, Hashable {
    let id: UUID
    let sequence: Int
    let capturedAt: Date
    /// Relative to the session's `photos/` directory, e.g. `000042.heic`.
    let fileName: String
    /// Relative to the session's `thumbs/` directory, always JPEG.
    let thumbnailFileName: String
    let pixelWidth: Int
    let pixelHeight: Int
    let cameraPosition: CameraPosition
    let lensLabel: String?
    /// Numeric display zoom (0.5, 1, 2.4…) for restoring framing. `nil` before v0.2.
    var lensDisplayFactor: Double? = nil
    var isFavorite = false
    var isMarkedForDeletion = false
    /// `PHAsset.localIdentifier` once exported; drives export de-duplication.
    var exportedAssetIdentifier: String?
    /// Set when a review decision is made (keep, favorite or reject). `nil` = undecided.
    var reviewedAt: Date? = nil

    var isExported: Bool { exportedAssetIdentifier != nil }
    /// Decided in review. Pre-v0.2 photos only persisted favorite / reject.
    var isDecided: Bool { reviewedAt != nil || isFavorite || isMarkedForDeletion }
    var pixelSize: PixelSize { PixelSize(width: pixelWidth, height: pixelHeight) }

    static func fileName(sequence: Int, codec: PhotoCodec) -> String {
        String(format: "%06d.", sequence) + codec.fileExtension
    }

    static func thumbnailFileName(sequence: Int) -> String {
        String(format: "%06d.jpg", sequence)
    }

    /// Sequence encoded in a file name, for reconciling orphaned files.
    static func sequence(fromFileName name: String) -> Int? {
        Int(name.split(separator: ".").first ?? "")
    }
}
