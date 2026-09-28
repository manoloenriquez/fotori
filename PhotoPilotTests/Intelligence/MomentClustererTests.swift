import Foundation
import Testing
@testable import PhotoPilot

@Suite struct MomentClustererTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func input(_ i: Int, seconds: Double, print: [Float]?, lens: Double? = 1, position: CameraPosition = .back, blurred: Bool = false) -> ClusterInput {
        ClusterInput(photoID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!, capturedAt: t0.addingTimeInterval(seconds),
                     cameraPosition: position, lensFactor: lens, likelyBlurred: blurred, featurePrint: print)
    }

    @Test func obviousClusterStaysTogether() {
        let inputs = (0..<5).map { input($0, seconds: Double($0), print: [Float($0) * 0.05, 0]) }
        let moments = MomentClusterer.cluster(inputs)
        #expect(moments.count == 1)
        #expect(moments[0].photoIDs.count == 5)
        #expect(moments[0].representativePhotoID == inputs[0].photoID)
        #expect(moments[0].startedAt == t0 && moments[0].endedAt == t0.addingTimeInterval(4))
    }

    @Test func largeVisualJumpStartsNewMoment() {
        let inputs = [input(0, seconds: 0, print: [0, 0]), input(1, seconds: 1, print: [0.1, 0]), input(2, seconds: 2, print: [1.5, 0]), input(3, seconds: 3, print: [1.55, 0])]
        let moments = MomentClusterer.cluster(inputs)
        #expect(moments.map(\.count) == [2, 2])
    }

    /// Slow drift: each step is close to the previous one but the run drifts away from the
    /// representative — the representative bound splits it (false merge prevention).
    @Test func driftAwayFromRepresentativeSplits() {
        let inputs = (0..<8).map { input($0, seconds: Double($0), print: [Float($0) * 0.2, 0]) }
        let moments = MomentClusterer.cluster(inputs)
        #expect(moments.count >= 2)
        for moment in moments { #expect(moment.count <= 3) }
    }

    @Test func timeGapSplitsEvenWhenIdentical() {
        let inputs = [input(0, seconds: 0, print: [0, 0]), input(1, seconds: 1, print: [0, 0]), input(2, seconds: 60, print: [0, 0])]
        #expect(MomentClusterer.cluster(inputs).map(\.count) == [2, 1])
    }

    @Test func lensOrCameraChangeSplits() {
        let inputs = [input(0, seconds: 0, print: [0, 0]), input(1, seconds: 1, print: [0, 0], lens: 2), input(2, seconds: 2, print: [0, 0], lens: 2, position: .front)]
        #expect(MomentClusterer.cluster(inputs).count == 3)
    }

    @Test func blurredFrameJoinsOnTimeAlone() {
        let inputs = [input(0, seconds: 0, print: [0, 0]), input(1, seconds: 1, print: [2, 2], blurred: true), input(2, seconds: 2, print: [0.05, 0])]
        let moments = MomentClusterer.cluster(inputs)
        #expect(moments.count == 1)
    }

    @Test func missingPrintJoinsOnTimeAndLens() {
        let inputs = [input(0, seconds: 0, print: [0, 0]), input(1, seconds: 1, print: nil), input(2, seconds: 30, print: nil)]
        #expect(MomentClusterer.cluster(inputs).map(\.count) == [2, 1])
    }

    @Test func momentIDsAreStableAcrossReclustering() {
        let inputs = (0..<6).map { input($0, seconds: Double($0) * (($0 == 3) ? 30 : 1), print: [0, 0]) }
        let first = MomentClusterer.cluster(inputs).map(\.id)
        let second = MomentClusterer.cluster(inputs).map(\.id)
        #expect(first == second)
        #expect(first.first == inputs[0].photoID)
    }

    @Test func emptyAndSingle() {
        #expect(MomentClusterer.cluster([]).isEmpty)
        #expect(MomentClusterer.cluster([input(0, seconds: 0, print: [0, 0])]).count == 1)
    }

    @Test func inputOrderDoesNotMatter() {
        let inputs = (0..<4).map { input($0, seconds: Double($0), print: [0, 0]) }
        #expect(MomentClusterer.cluster(inputs.reversed())[0].photoIDs == inputs.map(\.photoID))
    }

    @Test func euclideanDistanceMatchesDefinition() {
        #expect(MomentClusterer.euclideanDistance([0, 0], [3, 4]) == 5)
        #expect(MomentClusterer.euclideanDistance([1], [1, 2]) == .infinity)
    }
}
