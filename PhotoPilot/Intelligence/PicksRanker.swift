import Foundation

/// What ranking needs per photo; assembled from `SessionPhoto` + `VisionStage`.
nonisolated struct RankInput: Sendable, Equatable, Identifiable {
    let photoID: UUID
    let capturedAt: Date
    let isFavorite: Bool
    let isRejected: Bool
    let vision: VisionStage?

    var id: UUID { photoID }
}

nonisolated struct RankedPhoto: Sendable, Equatable {
    let photoID: UUID
    /// 0…1 relative to the Moment's siblings.
    let score: Double
    let reasons: [PickReason]
    let excluded: Bool
}

/// Deterministic ranking inside one Moment. Every signal is normalised against the siblings
/// (0 = worst in the Moment, 1 = best), then weighted. The weights and hard rules are the
/// documented policy in `docs/PHOTO_INTELLIGENCE.md` §E.
nonisolated enum PicksRanker {
    struct Weights: Sendable {
        var sharpness = 0.35
        var faceQuality = 0.25
        var exposure = 0.15
        var completeness = 0.15
        var aesthetics = 0.10
        static let `default` = Weights()
    }

    /// Ranks the Moment's photos best-first. Rejected photos are excluded outright; blurred
    /// photos and trusted closed eyes are excluded when at least one sibling is clean.
    static func rank(_ inputs: [RankInput], weights: Weights = .default) -> [RankedPhoto] {
        let analysed = inputs.filter { $0.vision != nil }
        let anySharp = analysed.contains { !$0.vision!.likelyBlurred }
        let anyEyesOpen = analysed.contains { !$0.vision!.eyesClosedTrusted }

        func normalised(_ values: [Double?]) -> [Double?] {
            let present = values.compactMap { $0 }
            guard let min = present.min(), let max = present.max() else { return values }
            if max - min < 1e-6 { return values.map { $0 == nil ? nil : 1 } }
            return values.map { $0.map { ($0 - min) / (max - min) } }
        }

        let sharp = normalised(inputs.map { $0.vision?.sharpness })
        let face = normalised(inputs.map { $0.vision?.faceCaptureQuality })
        let exposure = normalised(inputs.map { $0.vision.map { 1 - $0.exposurePenalty } })
        let completeness = normalised(inputs.map { $0.vision.map(completenessScore) })
        let aesthetics = normalised(inputs.map { $0.vision?.aestheticsScore })

        var ranked: [RankedPhoto] = []
        for (index, input) in inputs.enumerated() {
            guard let vision = input.vision else {
                ranked.append(RankedPhoto(photoID: input.photoID, score: 0, reasons: [], excluded: true))
                continue
            }
            var excluded = input.isRejected
            if vision.likelyBlurred && anySharp { excluded = true }
            if vision.eyesClosedTrusted && anyEyesOpen { excluded = true }

            var score = 0.0, weightSum = 0.0
            func add(_ value: Double?, _ weight: Double) {
                guard let value else { return }
                score += value * weight
                weightSum += weight
            }
            add(sharp[index], weights.sharpness)
            add(face[index], weights.faceQuality)
            add(exposure[index], weights.exposure)
            add(completeness[index], weights.completeness)
            add(aesthetics[index], weights.aesthetics)
            let final = weightSum > 0 ? score / weightSum : 0
            ranked.append(RankedPhoto(photoID: input.photoID, score: final, reasons: [], excluded: excluded))
        }

        // Best first; ties broken by capture order so results are stable.
        let order = Dictionary(uniqueKeysWithValues: inputs.enumerated().map { ($1.photoID, $0) })
        ranked.sort { a, b in
            if a.excluded != b.excluded { return !a.excluded }
            if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
            return order[a.photoID, default: 0] < order[b.photoID, default: 0]
        }

        // Reasons for the winner: the signals where it beats the runner-up meaningfully.
        guard let winner = ranked.first, !winner.excluded else { return ranked }
        let winnerIndex = order[winner.photoID]!
        var reasons: [PickReason] = []
        if let runnerUp = ranked.dropFirst().first(where: { !$0.excluded }), let runnerIndex = order[runnerUp.photoID] {
            let w = inputs[winnerIndex].vision!, r = inputs[runnerIndex].vision!
            if w.sharpness - r.sharpness > 0.08 { reasons.append(r.likelyBlurred ? .lessMotionBlur : .sharper) }
            if let wq = w.faceCaptureQuality, let rq = r.faceCaptureQuality, wq - rq > 0.08 { reasons.append(r.eyesClosedTrusted ? .eyesOpen : .subjectUnobstructed) }
            if w.exposurePenalty < r.exposurePenalty { reasons.append(.betterExposure) }
            if completenessScore(w) - completenessScore(r) > 0.15 { reasons.append(w.fullBodyLikelyVisible == true && r.fullBodyLikelyVisible != true ? .fullPoseVisible : .cleanerFraming) }
        } else if ranked.count > 1 {
            // Everyone else is excluded.
            let others = ranked.dropFirst()
            if others.contains(where: { inputs[order[$0.photoID]!].vision?.likelyBlurred == true }) { reasons.append(.sharper) }
            if others.contains(where: { inputs[order[$0.photoID]!].vision?.eyesClosedTrusted == true }) { reasons.append(.eyesOpen) }
        }
        if reasons.isEmpty { reasons = [.onlyCandidate] }
        ranked[0] = RankedPhoto(photoID: winner.photoID, score: winner.score, reasons: reasons, excluded: false)
        return ranked
    }

    /// 1 = subject fully inside the frame; each clipped edge and a missing full body cost.
    static func completenessScore(_ vision: VisionStage) -> Double {
        guard vision.primarySubject != nil else { return 0.5 }
        var score = 1.0
        score -= Double(vision.edgeClipping.count) * 0.25
        if vision.framing == .fullBody || vision.framing == .wide, vision.fullBodyLikelyVisible == false { score -= 0.25 }
        return max(0, score)
    }

    /// Shortlist size for the model: 3, or 4 for large Moments.
    static func shortlistSize(momentCount: Int) -> Int { momentCount >= 8 ? 4 : 3 }

    /// Applies ranking to every Moment and builds the session's picks. Favorites are always
    /// picks; a Moment contributes its top non-excluded photo, or the user's chosen one.
    static func buildPicks(moments: [Moment], inputs: [UUID: RankInput], userChosen: Set<UUID>) -> (moments: [Moment], picks: SessionPicks) {
        var updated: [Moment] = []
        var pickIDs: [UUID] = []
        for var moment in moments {
            let members = moment.photoIDs.compactMap { inputs[$0] }
            let ranked = rank(members)
            let shortlist = ranked.filter { !$0.excluded }.prefix(shortlistSize(momentCount: moment.count))
            moment.recommendedPhotoIDs = shortlist.map(\.photoID)
            moment.reasonsByPhotoID = [:]
            for entry in shortlist where !entry.reasons.isEmpty { moment.reasonsByPhotoID[entry.photoID] = entry.reasons }
            if let chosen = moment.photoIDs.first(where: { userChosen.contains($0) }), inputs[chosen]?.isRejected != true {
                pickIDs.append(chosen)
            } else if let best = moment.recommendedPhotoIDs.first {
                pickIDs.append(best)
            }
            updated.append(moment)
        }
        let favorites = inputs.values.filter { $0.isFavorite && !$0.isRejected }.map(\.photoID)
        let all = Set(pickIDs).union(favorites)
        let ordered = inputs.values.filter { all.contains($0.photoID) }.sorted { $0.capturedAt < $1.capturedAt }.map(\.photoID)
        return (updated, SessionPicks(pickPhotoIDs: ordered, builtAt: .now))
    }
}
