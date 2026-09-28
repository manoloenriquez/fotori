import Foundation
import Testing
@testable import PhotoPilot

@Suite struct PicksRankerTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func input(_ i: Int, _ stage: VisionStage?, favorite: Bool = false, rejected: Bool = false) -> RankInput {
        RankInput(photoID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!, capturedAt: t0.addingTimeInterval(Double(i)),
                  isFavorite: favorite, isRejected: rejected, vision: stage)
    }

    @Test func sharpAndExposedBeatsBlurredAndOverexposed() {
        let good = input(1, FakeAnalyzer.stage(sharpness: 0.8, exposure: .good))
        let bad = input(2, FakeAnalyzer.stage(sharpness: 0.3, blurred: true, exposure: .overexposed))
        let ranked = PicksRanker.rank([bad, good])
        #expect(ranked[0].photoID == good.photoID)
        #expect(ranked[1].excluded)
        #expect(ranked[0].reasons.contains(.lessMotionBlur) || ranked[0].reasons.contains(.sharper))
    }

    @Test func blurredIsExcludedOnlyWhenASiblingIsSharp() {
        let a = input(1, FakeAnalyzer.stage(sharpness: 0.2, blurred: true))
        let b = input(2, FakeAnalyzer.stage(sharpness: 0.25, blurred: true))
        let ranked = PicksRanker.rank([a, b])
        #expect(!ranked[0].excluded && !ranked[1].excluded)
        #expect(ranked[0].photoID == b.photoID)   // sharper of the two
    }

    @Test func closedEyesExcludedOnlyWhenTrusted() {
        let open = input(1, FakeAnalyzer.stage(faceQuality: 0.5, eyesOpen: true))
        let closed = input(2, FakeAnalyzer.stage(sharpness: 0.9, faceQuality: 0.9, eyesOpen: false))
        let unknown = input(3, FakeAnalyzer.stage(sharpness: 0.9, faceQuality: 0.9, eyesOpen: nil))
        let ranked = PicksRanker.rank([open, closed, unknown])
        #expect(ranked.first { $0.photoID == closed.photoID }!.excluded)
        #expect(ranked[0].photoID == unknown.photoID)
    }

    @Test func rejectedNeverWinsAndFavoritesAlwaysPicked() {
        let rejected = input(1, FakeAnalyzer.stage(sharpness: 1), rejected: true)
        let plain = input(2, FakeAnalyzer.stage(sharpness: 0.5))
        let favorite = input(3, FakeAnalyzer.stage(sharpness: 0.2), favorite: true)
        let moment = Moment(id: UUID(), photoIDs: [rejected.photoID, plain.photoID, favorite.photoID], startedAt: t0, endedAt: t0,
                            representativePhotoID: rejected.photoID, recommendedPhotoIDs: [], reasonsByPhotoID: [:], assessment: nil)
        let inputs = Dictionary(uniqueKeysWithValues: [rejected, plain, favorite].map { ($0.photoID, $0) })
        let built = PicksRanker.buildPicks(moments: [moment], inputs: inputs, userChosen: [])
        #expect(built.moments[0].recommendedPhotoIDs.first == plain.photoID)
        #expect(!built.moments[0].recommendedPhotoIDs.contains(rejected.photoID))
        #expect(Set(built.picks.pickPhotoIDs) == [plain.photoID, favorite.photoID])
        #expect(built.picks.pickPhotoIDs == [plain.photoID, favorite.photoID])   // capture order
    }

    @Test func userChoiceOverridesRecommendation() {
        let a = input(1, FakeAnalyzer.stage(sharpness: 0.9))
        let b = input(2, FakeAnalyzer.stage(sharpness: 0.4))
        let moment = Moment(id: UUID(), photoIDs: [a.photoID, b.photoID], startedAt: t0, endedAt: t0, representativePhotoID: a.photoID,
                            recommendedPhotoIDs: [], reasonsByPhotoID: [:], assessment: nil)
        let built = PicksRanker.buildPicks(moments: [moment], inputs: [a.photoID: a, b.photoID: b], userChosen: [b.photoID])
        #expect(built.picks.pickPhotoIDs == [b.photoID])
        #expect(built.moments[0].recommendedPhotoIDs.first == a.photoID)   // the recommendation itself is unchanged
    }

    @Test func normalisationIsPerMomentAndTiesFallBackToCaptureOrder() {
        let a = input(1, FakeAnalyzer.stage(sharpness: 0.5))
        let b = input(2, FakeAnalyzer.stage(sharpness: 0.5))
        let ranked = PicksRanker.rank([b, a])
        #expect(ranked.map(\.photoID) == [b.photoID, a.photoID])   // input order preserved on ties
        #expect(ranked[0].reasons == [.onlyCandidate])
    }

    @Test func framingReasons() {
        let full = input(1, FakeAnalyzer.stage(framing: .fullBody, fullBody: true))
        let clipped = input(2, FakeAnalyzer.stage(framing: .fullBody, fullBody: false, clipping: [.bottom]))
        let ranked = PicksRanker.rank([clipped, full])
        #expect(ranked[0].photoID == full.photoID)
        #expect(ranked[0].reasons.contains(.fullPoseVisible))
    }

    @Test func unanalysedPhotosAreExcluded() {
        let ranked = PicksRanker.rank([input(1, nil), input(2, FakeAnalyzer.stage())])
        #expect(ranked[0].photoID.uuidString.hasSuffix("2"))
        #expect(ranked[1].excluded)
    }

    @Test func shortlistSize() {
        #expect(PicksRanker.shortlistSize(momentCount: 3) == 3)
        #expect(PicksRanker.shortlistSize(momentCount: 8) == 4)
    }

    @Test func assessmentPolicyOnlyAppliesWithinTopTwo() {
        let ids = (1...4).map { _ in UUID() }
        let record = MomentAssessmentRecord(modelProfile: "t", assessedAt: .now, rankedPhotoIDs: [ids[1], ids[0]], reasonsByPhotoID: [:], applied: true)
        #expect(PicksAssessmentPolicy.apply(record, to: ids) == [ids[1], ids[0], ids[2], ids[3]])
        let outside = MomentAssessmentRecord(modelProfile: "t", assessedAt: .now, rankedPhotoIDs: [ids[3]], reasonsByPhotoID: [:], applied: true)
        #expect(PicksAssessmentPolicy.apply(outside, to: ids) == ids)
        #expect(!PicksAssessmentPolicy.shouldApply([ids[2]], deterministic: ids))
        #expect(PicksAssessmentPolicy.shouldApply([ids[1]], deterministic: ids))
    }
}
