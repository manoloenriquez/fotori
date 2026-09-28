import Foundation
import CoreGraphics

/// The optional Foundation Models pass over a session: a comparative verdict per Moment on
/// its deterministic shortlist, and a description + tags for each Moment representative.
/// Bounded by construction (≤ 4 images per verdict, one call per Moment), advisory only:
/// every output is validated against the closed set of candidates and vocabulary, and the
/// deterministic result stands whenever validation fails.
nonisolated struct ModelEnhancer: Sendable {
    static let attachmentPixelSize = 768
    static let maxMomentsPerPass = 40

    let client: any LanguageModelClient
    let decode: @Sendable (URL) -> CGImage? = { VisionPhotoAnalyzer.decode(url: $0, maxPixelSize: ModelEnhancer.attachmentPixelSize) }

    struct Outcome: Sendable {
        var assessments: [UUID: MomentAssessmentRecord] = [:]   // by moment id
        var semantics: [UUID: SemanticStage] = [:]              // by photo id
        var calls = 0
        var failures = 0
    }

    /// Runs the missing model stages. `photoURL` resolves a photo id to its file. Decoding and
    /// the model calls happen off the coordinator's actor.
    @concurrent
    func enhance(_ analysis: SessionAnalysis, photoURL: @Sendable (UUID) -> URL?, shouldContinue: @Sendable () -> Bool) async -> Outcome {
        var outcome = Outcome()
        guard await client.supportsImages else { return outcome }
        let profile = await client.profile
        var processed = 0
        for moment in analysis.moments where processed < Self.maxMomentsPerPass {
            guard shouldContinue() else { break }
            let needsVerdict = moment.assessment?.version != AnalysisPipeline.assessmentVersion && moment.recommendedPhotoIDs.count >= 2
            let representative = analysis.photos[moment.representativePhotoID]
            let needsSemantic = representative?.hasCurrentSemantic != true
            guard needsVerdict || needsSemantic else { continue }
            processed += 1

            if needsVerdict {
                let ids = Array(moment.recommendedPhotoIDs.prefix(FoundationPrompts.candidateLabels.count))
                let labels = Array(FoundationPrompts.candidateLabels.prefix(ids.count))
                var candidates: [LabeledImage] = []
                for (label, id) in zip(labels, ids) {
                    guard let url = photoURL(id), let image = decode(url) else { break }
                    candidates.append(LabeledImage(label: label, image: image))
                }
                if candidates.count == ids.count {
                    outcome.calls += 1
                    do {
                        let raw = try await client.assessPicks(candidates)
                        if let record = PickAssessmentValidator.validate(raw, labels: labels, photoIDs: ids, deterministic: moment.recommendedPhotoIDs, profile: profile) {
                            outcome.assessments[moment.id] = record
                        } else {
                            outcome.failures += 1
                            Log.intelligence.notice("assessment rejected for moment \(moment.id.uuidString, privacy: .public): \(String(describing: raw), privacy: .public)")
                        }
                    } catch {
                        outcome.failures += 1
                        Log.intelligence.error("assessment failed: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }

            if needsSemantic, let url = photoURL(moment.representativePhotoID), let image = decode(url) {
                outcome.calls += 1
                do {
                    let raw = try await client.describePhoto(image)
                    let clean = PickAssessmentValidator.validate(raw)
                    let stage = SemanticStage(modelProfile: profile, analyzedAt: .now, tags: clean.tags, description: clean.description, inherited: false)
                    outcome.semantics[moment.representativePhotoID] = stage
                    for member in moment.photoIDs where member != moment.representativePhotoID {
                        var inherited = stage
                        inherited.inherited = true
                        outcome.semantics[member] = inherited
                    }
                } catch {
                    outcome.failures += 1
                    Log.intelligence.error("description failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return outcome
    }
}
