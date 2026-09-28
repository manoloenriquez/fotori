import Foundation
import CoreGraphics

/// One labelled image sent to the model.
nonisolated struct LabeledImage: @unchecked Sendable {
    let label: String
    let image: CGImage
}

/// The model's raw verdict before validation. Strings, because the model may say anything.
nonisolated struct RawPickAssessment: Sendable, Equatable {
    var best: String
    var ranking: [String]
    var reasons: [(label: String, reason: String)]

    static func == (lhs: RawPickAssessment, rhs: RawPickAssessment) -> Bool {
        lhs.best == rhs.best && lhs.ranking == rhs.ranking && lhs.reasons.map { "\($0.label):\($0.reason)" } == rhs.reasons.map { "\($0.label):\($0.reason)" }
    }
}

nonisolated struct RawSemanticDescription: Sendable, Equatable {
    var tags: [String]
    var description: String
}

nonisolated enum LanguageModelClientError: Error, Sendable {
    case unavailable
    case imagesUnsupported
    case generationFailed(String)
}

/// The seam to Foundation Models. Everything above this protocol is deterministic and tested;
/// the system implementation lives in `SystemLanguageModelClient`.
protocol LanguageModelClient: Sendable {
    var supportsImages: Bool { get async }
    var profile: String { get async }
    func assessPicks(_ candidates: [LabeledImage]) async throws -> RawPickAssessment
    func describePhoto(_ image: CGImage) async throws -> RawSemanticDescription
    func interpretSearch(_ query: String, today: Date) async throws -> SearchIntent
}

/// Turns a raw verdict into a record, or nil when anything in it is not about the candidates
/// we sent. Deterministic ranking stands whenever this returns nil.
nonisolated enum PickAssessmentValidator {
    static func validate(_ raw: RawPickAssessment, labels: [String], photoIDs: [UUID], deterministic: [UUID],
                         profile: String, now: Date = .now) -> MomentAssessmentRecord? {
        guard labels.count == photoIDs.count, !labels.isEmpty else { return nil }
        let normalize: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).uppercased() }
        let byLabel = Dictionary(uniqueKeysWithValues: zip(labels, photoIDs))
        guard let bestID = byLabel[normalize(raw.best)] else { return nil }
        let ranking = raw.ranking.map(normalize)
        guard Set(ranking) == Set(labels), ranking.count == labels.count, ranking.first == normalize(raw.best) else { return nil }
        var reasons: [UUID: [PickReason]] = [:]
        for entry in raw.reasons {
            guard let id = byLabel[normalize(entry.label)] else { return nil }
            guard let reason = PickReason(rawValue: entry.reason.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            reasons[id, default: []].append(reason)
        }
        let rankedIDs = ranking.compactMap { byLabel[$0] }
        return MomentAssessmentRecord(
            modelProfile: profile, assessedAt: now, rankedPhotoIDs: rankedIDs, reasonsByPhotoID: reasons,
            applied: PicksAssessmentPolicy.shouldApply([bestID], deterministic: deterministic)
        )
    }

    /// Keeps only vocabulary tags and a trimmed, bounded description.
    static func validate(_ raw: RawSemanticDescription) -> (tags: [String], description: String) {
        let allowed = Set(SemanticTag.allCases.map(\.rawValue))
        var seen: Set<String> = []
        let tags = raw.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { allowed.contains($0) && seen.insert($0).inserted }
        var description = raw.description.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if description.count > 120 { description = String(description.prefix(120)) }
        return (tags, description)
    }
}
