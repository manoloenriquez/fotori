import Foundation

/// What the clusterer needs to know about one photo. Pure input so tests never need Vision.
nonisolated struct ClusterInput: Sendable, Equatable {
    let photoID: UUID
    let capturedAt: Date
    let cameraPosition: CameraPosition
    /// Display zoom rounded to a preset, or nil when unknown.
    let lensFactor: Double?
    let likelyBlurred: Bool
    /// `nil` when the Vision stage failed for this photo.
    let featurePrint: [Float]?
}

nonisolated struct ClusteringParameters: Sendable, Equatable {
    /// Distance to the Moment's representative (its first photo).
    var maxDistanceToRepresentative = 0.55
    /// Distance to the previous photo in capture order.
    var maxDistanceToPrevious = 0.45
    /// Capture gap above which a new Moment always starts.
    var maxGap: TimeInterval = 20
    static let `default` = ClusteringParameters()
}

/// Sequential, single-pass clustering in capture order. Conservative by construction: a photo
/// only ever joins the Moment that is currently open, so two visits to the same spot stay
/// separate ("false split acceptable, false merge bad"). A blurred frame joins the open Moment
/// on time and lens alone, because blur pushes feature prints apart more than a change of pose
/// does (measured: σ 8 blur ≈ 0.61 vs a 120 px subject shift ≈ 0.18).
nonisolated enum MomentClusterer {
    static func cluster(_ inputs: [ClusterInput], parameters: ClusteringParameters = .default,
                        distance: ([Float], [Float]) -> Double = MomentClusterer.euclideanDistance) -> [Moment] {
        let ordered = inputs.sorted { $0.capturedAt < $1.capturedAt }
        var moments: [Moment] = []
        var open: (moment: Moment, representative: ClusterInput, previous: ClusterInput)?

        for input in ordered {
            if let current = open, joins(input, representative: current.representative, previous: current.previous, parameters: parameters, distance: distance) {
                var moment = current.moment
                moment.photoIDs.append(input.photoID)
                moment.endedAt = input.capturedAt
                open = (moment, current.representative, input)
            } else {
                if let current = open { moments.append(current.moment) }
                // A Moment is named after its first photo, so rebuilding Picks after a favorite or
                // reject keeps the same id and an open Moment screen doesn't lose its Moment.
                let moment = Moment(id: input.photoID, photoIDs: [input.photoID], startedAt: input.capturedAt, endedAt: input.capturedAt,
                                    representativePhotoID: input.photoID, recommendedPhotoIDs: [], reasonsByPhotoID: [:], assessment: nil)
                open = (moment, input, input)
            }
        }
        if let current = open { moments.append(current.moment) }
        return moments
    }

    private static func joins(_ input: ClusterInput, representative: ClusterInput, previous: ClusterInput,
                              parameters: ClusteringParameters, distance: ([Float], [Float]) -> Double) -> Bool {
        guard input.capturedAt.timeIntervalSince(previous.capturedAt) <= parameters.maxGap else { return false }
        guard input.cameraPosition == representative.cameraPosition, input.lensFactor == representative.lensFactor else { return false }
        if input.likelyBlurred || previous.likelyBlurred { return true }
        guard let print = input.featurePrint else { return true }   // no print: time + lens decide
        if let previousPrint = previous.featurePrint, distance(print, previousPrint) > parameters.maxDistanceToPrevious { return false }
        if let representativePrint = representative.featurePrint, distance(print, representativePrint) > parameters.maxDistanceToRepresentative { return false }
        return true
    }

    /// Same metric Vision uses for revision-2 prints (`FeaturePrintObservation.distance(to:)`).
    static func euclideanDistance(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum: Float = 0
        for i in a.indices { let d = a[i] - b[i]; sum += d * d }
        return Double(sum.squareRoot())
    }
}
