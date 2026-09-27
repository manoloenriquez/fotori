import Foundation
import Testing
@testable import PhotoPilot

@Suite struct ExportSelectionTests {
    private func photo(_ n: Int, favorite: Bool = false, marked: Bool = false, exported: Bool = false) -> SessionPhoto {
        var p = SessionPhoto(id: UUID(), sequence: n, capturedAt: .now, fileName: "\(n).jpg", thumbnailFileName: "\(n).jpg",
                             pixelWidth: 10, pixelHeight: 10, cameraPosition: .back, lensLabel: nil)
        p.isFavorite = favorite
        p.isMarkedForDeletion = marked
        p.exportedAssetIdentifier = exported ? "asset-\(n)" : nil
        return p
    }

    private var photos: [SessionPhoto] {
        [photo(1, favorite: true), photo(2, marked: true), photo(3, exported: true), photo(4, favorite: true, exported: true), photo(5)]
    }

    @Test func singleSelectsExactlyOne() {
        let all = photos
        let result = ExportSelection.resolve(photos: all, mode: .single(all[1].id), includeExported: false)
        #expect(result.toExport.map(\.id) == [all[1].id])   // even a marked photo, when asked explicitly
        #expect(result.skippedExported == 0)
    }

    @Test func selectedHonorsSelectionAndSkipsExported() {
        let all = photos
        let result = ExportSelection.resolve(photos: all, mode: .selected([all[2].id, all[4].id]), includeExported: false)
        #expect(result.toExport.map(\.sequence) == [5])
        #expect(result.skippedExported == 1)
    }

    @Test func favoritesExcludeMarkedAndExported() {
        let result = ExportSelection.resolve(photos: photos, mode: .favorites, includeExported: false)
        #expect(result.toExport.map(\.sequence) == [1])
        #expect(result.skippedExported == 1)
    }

    @Test func allExcludesMarkedForDeletion() {
        let result = ExportSelection.resolve(photos: photos, mode: .all, includeExported: false)
        #expect(result.toExport.map(\.sequence) == [1, 5])
        #expect(result.skippedExported == 2)
    }

    @Test func includeExportedOverridesDedup() {
        let result = ExportSelection.resolve(photos: photos, mode: .all, includeExported: true)
        #expect(result.toExport.map(\.sequence) == [1, 3, 4, 5])
        #expect(result.skippedExported == 0)
    }

    @Test func emptySelectionExportsNothing() {
        let result = ExportSelection.resolve(photos: photos, mode: .selected([]), includeExported: false)
        #expect(result.toExport.isEmpty)
    }

    @Test func batchesOfTwentyPreserveOrder() {
        let many = (1...45).map { photo($0) }
        let batches = ExportSelection.batches(many)
        #expect(batches.map(\.count) == [20, 20, 5])
        #expect(batches.flatMap { $0 }.map(\.sequence) == Array(1...45))
        #expect(ExportSelection.batches([]).isEmpty)
    }
}
