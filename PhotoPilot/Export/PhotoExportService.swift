import Foundation
import Photos
import Synchronization

/// Adds photos to the user's library with add-only access, 20 per change block, and records
/// each created asset's identifier after its batch succeeds so a second tap never
/// duplicates. Stops at the first failed batch and reports what was done.
@Observable
final class PhotoExportService {
    struct Result: Equatable {
        var exported: Int
        var skippedExported: Int
        var requested: Int
        var failureMessage: String?

        var isPartial: Bool { failureMessage != nil }
    }

    enum Phase: Equatable {
        case idle
        case requestingAccess
        case exporting(done: Int, total: Int)
        case finished(Result)
        case denied
        case nothingToExport(skippedExported: Int)
    }

    private(set) var phase: Phase = .idle
    private let library: SessionLibrary
    @ObservationIgnored private var isRunning = false

    init(library: SessionLibrary) {
        self.library = library
    }

    static var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .addOnly)
    }

    func reset() {
        guard !isRunning else { return }
        phase = .idle
    }

    func export(session: Session, mode: ExportMode, includeExported: Bool = false) async {
        guard !isRunning else { return }   // a second tap while running is ignored
        isRunning = true
        defer { isRunning = false }

        let plan = ExportSelection.resolve(photos: session.photos, mode: mode, includeExported: includeExported)
        guard !plan.toExport.isEmpty else {
            phase = .nothingToExport(skippedExported: plan.skippedExported)
            return
        }

        phase = .requestingAccess
        var status = Self.authorizationStatus
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }
        guard status == .authorized else {
            phase = .denied
            Log.export.notice("photo library add access not granted: \(String(describing: status), privacy: .public)")
            return
        }

        let total = plan.toExport.count
        var exported = 0
        phase = .exporting(done: 0, total: total)
        var failure: String?

        for batch in ExportSelection.batches(plan.toExport) {
            let urls = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, library.photoURL($0, in: session.id)) })
            let dates = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0.capturedAt) })
            let identifiers = Mutex<[UUID: String]>([:])
            do {
                // PhotoKit runs the change block on its own queue; `@Sendable` keeps it
                // nonisolated (the app module is main-actor by default, which would trap).
                try await PHPhotoLibrary.shared().performChanges { @Sendable in
                    for (id, url) in urls {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.shouldMoveFile = false
                        request.addResource(with: .photo, fileURL: url, options: options)
                        request.creationDate = dates[id]
                        if let placeholder = request.placeholderForCreatedAsset {
                            let identifier = placeholder.localIdentifier
                            identifiers.withLock { $0[id] = identifier }
                        }
                    }
                }
            } catch {
                failure = error.localizedDescription
                Log.export.error("batch failed after \(exported) exported: \(error.localizedDescription, privacy: .public)")
                break
            }
            let created = identifiers.withLock { $0 }
            await library.markExported(created, in: session.id)   // persisted per batch, not at the end
            exported += batch.count
            phase = .exporting(done: exported, total: total)
        }

        phase = .finished(Result(exported: exported, skippedExported: plan.skippedExported, requested: total, failureMessage: failure))
        Log.export.info("exported \(exported)/\(total), skipped \(plan.skippedExported)")
    }
}
