import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum PhotoFileError: Error, Sendable {
    case thumbnailFailed
    case unreadableImage
}

/// The one seam the shoot engine needs for saving; lets tests gate or fail saves.
protocol PhotoFileSaving: Sendable {
    func save(_ photo: CapturedPhoto, sequence: Int, in sessionDirectory: URL) async throws -> PhotoFileStore.SavedFiles
}

/// Byte-level I/O for one session directory. Deliberately not an actor: 5 MB writes and
/// thumbnail decoding run on the concurrent pool via `@concurrent`, never inside
/// `SessionStore`, so manifest updates stay fast.
nonisolated struct PhotoFileStore: PhotoFileSaving, Sendable {
    static let photosDirectoryName = "photos"
    static let thumbnailsDirectoryName = "thumbs"
    static let thumbnailMaxPixelSize = 400
    static let thumbnailQuality = 0.8

    struct SavedFiles: Sendable, Equatable {
        let fileName: String
        let thumbnailFileName: String
    }

    static func photosDirectory(in sessionDirectory: URL) -> URL {
        sessionDirectory.appending(path: photosDirectoryName, directoryHint: .isDirectory)
    }

    static func thumbnailsDirectory(in sessionDirectory: URL) -> URL {
        sessionDirectory.appending(path: thumbnailsDirectoryName, directoryHint: .isDirectory)
    }

    /// Photo first, thumbnail second, so a crash between the two leaves a photo the
    /// store can reconcile (regenerating the thumbnail) rather than a thumbnail with no photo.
    @concurrent
    func save(_ photo: CapturedPhoto, sequence: Int, in sessionDirectory: URL) async throws -> SavedFiles {
        let photosDir = Self.photosDirectory(in: sessionDirectory)
        let thumbsDir = Self.thumbnailsDirectory(in: sessionDirectory)
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbsDir, withIntermediateDirectories: true)

        let fileName = SessionPhoto.fileName(sequence: sequence, codec: photo.codec)
        try photo.data.write(to: photosDir.appending(path: fileName), options: .atomic)

        let thumbnailFileName = SessionPhoto.thumbnailFileName(sequence: sequence)
        let thumbnail = try Self.makeThumbnail(from: photo.data, maxPixelSize: Self.thumbnailMaxPixelSize)
        try thumbnail.write(to: thumbsDir.appending(path: thumbnailFileName), options: .atomic)
        return SavedFiles(fileName: fileName, thumbnailFileName: thumbnailFileName)
    }

    @concurrent
    func regenerateThumbnail(forPhotoAt photoURL: URL, to thumbnailURL: URL) async throws {
        let data = try Data(contentsOf: photoURL, options: .mappedIfSafe)
        let thumbnail = try Self.makeThumbnail(from: data, maxPixelSize: Self.thumbnailMaxPixelSize)
        try FileManager.default.createDirectory(at: thumbnailURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try thumbnail.write(to: thumbnailURL, options: .atomic)
    }

    /// EXIF-rotated JPEG thumbnail via ImageIO; never decodes the full image into memory.
    static func makeThumbnail(from data: Data, maxPixelSize: Int) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw PhotoFileError.unreadableImage
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PhotoFileError.thumbnailFailed
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PhotoFileError.thumbnailFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: thumbnailQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PhotoFileError.thumbnailFailed }
        return output as Data
    }

    /// Orientation-aware pixel size read from the file header only.
    static func imageSize(at url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let rotated = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        return rotated ? PixelSize(width: height, height: width) : PixelSize(width: width, height: height)
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    static func isDiskFull(_ error: any Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError
            || nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC)
    }
}
