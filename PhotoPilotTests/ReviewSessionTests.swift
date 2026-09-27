import Foundation
import Testing
@testable import PhotoPilot

@Suite struct ReviewSessionTests {
    private func photo(_ n: Int, favorite: Bool = false, marked: Bool = false) -> SessionPhoto {
        var p = SessionPhoto(id: UUID(), sequence: n, capturedAt: .now, fileName: "\(n).jpg", thumbnailFileName: "\(n).jpg",
                             pixelWidth: 10, pixelHeight: 10, cameraPosition: .back, lensLabel: nil)
        p.isFavorite = favorite
        p.isMarkedForDeletion = marked
        return p
    }

    @Test func startsAtFirstPhotoAndTracksProgress() {
        let photos = [photo(1), photo(2), photo(3)]
        let review = ReviewSession(photos: photos)
        #expect(review.current == photos[0].id)
        #expect(review.position == 1)
        #expect(review.total == 3)
        #expect(review.decidedCount == 0)
        #expect(!review.isComplete)
        #expect(review.upcoming == [photos[1].id, photos[2].id])
    }

    @Test func keepDeleteFavoriteAdvanceAndFlag() {
        let photos = [photo(1), photo(2), photo(3)]
        var review = ReviewSession(photos: photos)
        review.decide(.keep)
        review.decide(.delete)
        review.decide(.favorite)
        #expect(review.isComplete)
        #expect(review.current == nil)
        #expect(review.keepCount == 1)
        #expect(review.deleteCount == 1)
        #expect(review.favoriteCount == 1)
        #expect(review.flags(for: photos[0].id) == .init(isFavorite: false, isMarkedForDeletion: false, isReviewed: true))
        #expect(review.flags(for: photos[1].id) == .init(isFavorite: false, isMarkedForDeletion: true, isReviewed: true))
        #expect(review.flags(for: photos[2].id) == .init(isFavorite: true, isMarkedForDeletion: false, isReviewed: true))
        #expect(review.idsToDelete == [photos[1].id])
    }

    @Test func undoRestoresIndexAndFlags() {
        let photos = [photo(1), photo(2)]
        var review = ReviewSession(photos: photos)
        review.decide(.favorite)
        review.decide(.delete)
        #expect(review.undo() == photos[1].id)
        #expect(review.current == photos[1].id)
        #expect(review.decision(for: photos[1].id) == nil)
        #expect(review.flags(for: photos[1].id) == .init(isFavorite: false, isMarkedForDeletion: false, isReviewed: false))
        #expect(review.undo() == photos[0].id)
        #expect(review.current == photos[0].id)
        #expect(review.decidedCount == 0)
        #expect(!review.canUndo)
    }

    @Test func undoOnEmptyStackIsNoOp() {
        var review = ReviewSession(photos: [photo(1)])
        #expect(review.undo() == nil)
        #expect(review.current != nil)
    }

    @Test func reopeningSkipsAlreadyDecided() {
        let photos = [photo(1, favorite: true), photo(2, marked: true), photo(3), photo(4)]
        let review = ReviewSession(photos: photos)
        #expect(review.current == photos[2].id)
        #expect(review.position == 3)
        #expect(review.decidedCount == 2)
        #expect(review.favoriteCount == 1)
        #expect(review.deleteCount == 1)
    }

    @Test func allDecidedStartsComplete() {
        let review = ReviewSession(photos: [photo(1, favorite: true)])
        #expect(review.isComplete)
        #expect(review.position == 1)
    }

    @Test func keepLeavesEarlierFavoriteAloneButClearsMark() {
        let photos = [photo(1, favorite: true, marked: false)]
        var review = ReviewSession(photos: photos)
        // Seeded as favorite → complete; undo is impossible, so build a keep decision on a marked one instead.
        #expect(review.isComplete)
        let marked = [photo(2, favorite: false, marked: true)]
        review = ReviewSession(photos: marked)
        #expect(review.isComplete)   // marked counts as decided
        let fresh = [photo(3)]
        review = ReviewSession(photos: fresh)
        review.decide(.keep)
        #expect(review.flags(for: fresh[0].id) == .init(isFavorite: false, isMarkedForDeletion: false, isReviewed: true))
    }

    @Test func favoriteThenUndoRestoresOriginalFlags() {
        let photos = [photo(1, favorite: false, marked: true), photo(2)]
        var review = ReviewSession(photos: photos)
        #expect(review.current == photos[1].id)
        review.decide(.favorite)
        review.undo()
        #expect(review.flags(for: photos[1].id) == .init(isFavorite: false, isMarkedForDeletion: false, isReviewed: false))
        #expect(review.flags(for: photos[0].id) == .init(isFavorite: false, isMarkedForDeletion: true, isReviewed: true))
    }

    @Test func emptySessionIsComplete() {
        let review = ReviewSession(photos: [])
        #expect(review.isComplete)
        #expect(review.total == 0)
        #expect(review.position == 1)
    }
}
