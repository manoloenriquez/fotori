import Foundation

/// One photoshoot. Value type persisted as `manifest.json`; photo bytes live beside it.
nonisolated struct Session: Codable, Identifiable, Sendable, Hashable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = Session.currentSchemaVersion
    let id: UUID
    var title: String
    let createdAt: Date
    var endedAt: Date?
    var configuration: ShootConfiguration
    /// Kept sorted by `sequence`.
    var photos: [SessionPhoto] = []

    var photoCount: Int { photos.count }
    var favoriteCount: Int { photos.count { $0.isFavorite } }
    var markedForDeletionCount: Int { photos.count { $0.isMarkedForDeletion } }
    var exportedCount: Int { photos.count { $0.exportedAssetIdentifier != nil } }

    var duration: Duration? {
        guard let endedAt else { return nil }
        return .seconds(endedAt.timeIntervalSince(createdAt))
    }

    /// The cover: first favorite, else the first photo.
    var coverPhoto: SessionPhoto? {
        photos.first { $0.isFavorite && !$0.isMarkedForDeletion } ?? photos.first { !$0.isMarkedForDeletion } ?? photos.first
    }

    func photo(id: UUID) -> SessionPhoto? { photos.first { $0.id == id } }

    static func defaultTitle(for date: Date) -> String {
        "Photoshoot — " + date.formatted(.dateTime.month(.abbreviated).day())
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
    var isFavorite = false
    var isMarkedForDeletion = false
    /// `PHAsset.localIdentifier` once exported; drives export de-duplication.
    var exportedAssetIdentifier: String?

    var isExported: Bool { exportedAssetIdentifier != nil }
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
