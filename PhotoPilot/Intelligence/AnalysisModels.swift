import Foundation

/// Version constants for every derived-data stage. Bump a stage's version and every record
/// produced by an older version is treated as missing and recomputed; other stages are kept.
nonisolated enum AnalysisPipeline {
    /// Shape of `analysis.json`. Only bumps when the file can no longer be decoded as is.
    static let schemaVersion = 1
    /// Vision + image-signal stage (`VisionStage`).
    static let visionVersion = 1
    /// Moment clustering (`SessionAnalysis.momentsVersion`).
    static let momentsVersion = 2   // 2: Moment ids are the first photo id
    /// Deterministic ranking and pick selection (`SessionPicks.version`).
    static let picksVersion = 1
    /// Foundation Models semantic stage (`SemanticStage.version`); bump with the prompt.
    static let semanticVersion = 1
    /// Foundation Models pick assessment (`MomentAssessmentRecord.version`); bump with the prompt.
    static let assessmentVersion = 1
}

/// Per-session derived data, persisted as `<session>/analysis.json`. Everything in here can
/// be deleted and rebuilt from the photos; nothing the user decided lives here except
/// `userChosenPhotoIDs`, which is keyed by photo so it survives re-clustering.
nonisolated struct SessionAnalysis: Codable, Sendable, Equatable {
    var schemaVersion: Int = AnalysisPipeline.schemaVersion
    let sessionID: UUID
    var photos: [UUID: PhotoAnalysis] = [:]
    var moments: [Moment] = []
    var momentsVersion: Int?
    var picks: SessionPicks?
    /// Photos the user picked as "this one" inside a Moment.
    var userChosenPhotoIDs: Set<UUID> = []
    var updatedAt: Date = .now

    init(sessionID: UUID) {
        self.sessionID = sessionID
    }

    func analysis(for photoID: UUID) -> PhotoAnalysis? { photos[photoID] }

    /// Photos whose Vision stage is current.
    var visionCompleteCount: Int {
        photos.values.count { $0.vision?.version == AnalysisPipeline.visionVersion }
    }

    var momentsAreCurrent: Bool { momentsVersion == AnalysisPipeline.momentsVersion }
    var picksAreCurrent: Bool { picks?.version == AnalysisPipeline.picksVersion }

    func moment(containing photoID: UUID) -> Moment? {
        moments.first { $0.photoIDs.contains(photoID) }
    }
}

nonisolated struct PhotoAnalysis: Codable, Sendable, Equatable, Identifiable {
    let photoID: UUID
    var vision: VisionStage?
    var semantic: SemanticStage?
    /// Consecutive failures of the Vision stage; the coordinator gives up after 3.
    var visionFailures: Int = 0
    var lastFailureReason: String?

    var id: UUID { photoID }

    init(photoID: UUID) {
        self.photoID = photoID
    }

    var hasCurrentVision: Bool { vision?.version == AnalysisPipeline.visionVersion }
    var hasCurrentSemantic: Bool { semantic?.version == AnalysisPipeline.semanticVersion }
}

// MARK: Vision stage

nonisolated enum ExposureQuality: String, Codable, Sendable {
    case good, underexposed, overexposed, flat
}

nonisolated enum FramingCategory: String, Codable, Sendable, CaseIterable {
    case noPerson, closeUp, halfBody, fullBody, wide

    var title: String {
        switch self {
        case .noPerson: "No one in frame"
        case .closeUp: "Close-up"
        case .halfBody: "Half body"
        case .fullBody: "Full body"
        case .wide: "Wide"
        }
    }
}

/// Normalised image coordinates (0…1, origin bottom-left, as Vision reports them).
nonisolated struct NormalizedBox: Codable, Sendable, Equatable {
    var x: Double, y: Double, width: Double, height: Double

    var minX: Double { x }
    var maxX: Double { x + width }
    var minY: Double { y }
    var maxY: Double { y + height }
    var area: Double { width * height }
    var centerX: Double { x + width / 2 }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

/// Which frame edges the primary subject touches.
nonisolated struct EdgeClipping: OptionSet, Codable, Sendable, Hashable {
    let rawValue: Int
    static let top = EdgeClipping(rawValue: 1)
    static let bottom = EdgeClipping(rawValue: 2)
    static let left = EdgeClipping(rawValue: 4)
    static let right = EdgeClipping(rawValue: 8)

    var count: Int { [Self.top, .bottom, .left, .right].count { contains($0) } }
}

nonisolated struct FaceSignal: Codable, Sendable, Equatable {
    var box: NormalizedBox
    /// Apple's face capture quality (0…1), comparable across photos of the same person.
    var captureQuality: Double?
    var yawDegrees: Double
    var rollDegrees: Double
    /// `nil` when the face is too small for the landmark heuristic to be trusted.
    var eyesOpen: Bool?
}

nonisolated struct VisionStage: Codable, Sendable, Equatable {
    var version: Int = AnalysisPipeline.visionVersion
    var analyzedAt: Date
    var pixelWidth: Int
    var pixelHeight: Int

    // Technical (computed by PhotoPilot, see ImageSignals)
    /// Normalised Laplacian variance, 0…1, measured on the primary subject when there is one.
    var sharpness: Double
    /// Absolute floor: below this the frame is soft on its own, regardless of siblings.
    var likelyBlurred: Bool
    var meanLuminance: Double
    var clippedHighlightFraction: Double
    var crushedShadowFraction: Double
    var exposureQuality: ExposureQuality

    // Subjects
    var faces: [FaceSignal]
    var personCount: Int
    var personBoxes: [NormalizedBox]
    var primarySubject: NormalizedBox?
    var fullBodyLikelyVisible: Bool?
    var framing: FramingCategory
    var edgeClipping: EdgeClipping
    var headroom: Double?

    // Scene
    var sceneTags: [String]
    /// Apple's aesthetics score, −1…1. A tie-breaker; never shown.
    var aestheticsScore: Double?
    var isUtilityImage: Bool?
    var hasFeaturePrint: Bool

    var faceCaptureQuality: Double? {
        let scores = faces.compactMap(\.captureQuality)
        guard !scores.isEmpty else { return nil }
        return scores.reduce(0, +) / Double(scores.count)
    }

    /// Only a *trusted* closed-eye reading counts against a photo.
    var eyesClosedTrusted: Bool { faces.contains { $0.eyesOpen == false } }

    var exposurePenalty: Double {
        switch exposureQuality {
        case .good: 0
        case .flat: 0.3
        case .underexposed, .overexposed: 1
        }
    }
}

// MARK: Semantic stage

nonisolated struct SemanticStage: Codable, Sendable, Equatable {
    var version: Int = AnalysisPipeline.semanticVersion
    var modelProfile: String
    var analyzedAt: Date
    /// Closed vocabulary (`SemanticTag`).
    var tags: [String]
    /// ≤ 120 characters, factual, for retrieval only.
    var description: String
    /// Copied from the Moment's representative rather than generated for this photo.
    var inherited: Bool
}

/// The only pose / activity words the model may use. Search and the prompt share this list.
nonisolated enum SemanticTag: String, CaseIterable, Codable, Sendable {
    case walking, standing, seated, jumping, lyingDown, lookingAtCamera, backToCamera, profile
    case smiling, armsRaised, holdingObject, mirrorSelfie
    case indoors, outdoors, beach, city, nature, restaurant, home
    case daylight, night, goldenHour

    var searchWords: [String] {
        switch self {
        case .walking: ["walking", "walk", "stroll", "strolling"]
        case .standing: ["standing", "stand"]
        case .seated: ["seated", "sitting", "sit", "sat"]
        case .jumping: ["jumping", "jump", "mid-air"]
        case .lyingDown: ["lying", "lying down", "laying"]
        case .lookingAtCamera: ["looking at the camera", "looking at camera", "eye contact", "facing the camera"]
        case .backToCamera: ["back to the camera", "from behind", "back turned"]
        case .profile: ["profile", "side view", "sideways"]
        case .smiling: ["smiling", "smile", "laughing"]
        case .armsRaised: ["arms raised", "arms up", "hands up"]
        case .holdingObject: ["holding", "with a"]
        case .mirrorSelfie: ["mirror", "mirror selfie"]
        case .indoors: ["indoors", "inside", "indoor"]
        case .outdoors: ["outdoors", "outside", "outdoor"]
        case .beach: ["beach", "sea", "ocean", "sand"]
        case .city: ["city", "street", "urban", "downtown"]
        case .nature: ["nature", "forest", "park", "mountain", "hike"]
        case .restaurant: ["restaurant", "cafe", "café", "dinner", "bar"]
        case .home: ["home", "apartment", "bedroom", "living room"]
        case .daylight: ["daylight", "daytime", "sunny"]
        case .night: ["night", "evening", "dark"]
        case .goldenHour: ["golden hour", "sunset", "sunrise"]
        }
    }
}

// MARK: Moments and picks

/// Why a photo is recommended. Fixed wording; the model can only choose from these.
nonisolated enum PickReason: String, Codable, Sendable, CaseIterable {
    case sharper, eyesOpen, cleanerFraming, fullPoseVisible, lessMotionBlur, betterExposure
    case mostDistinctPose, subjectUnobstructed, moreNaturalMoment, onlyCandidate

    var title: String {
        switch self {
        case .sharper: "Sharper frame"
        case .eyesOpen: "Eyes open"
        case .cleanerFraming: "Cleaner framing"
        case .fullPoseVisible: "Full pose visible"
        case .lessMotionBlur: "Less motion blur"
        case .betterExposure: "Better exposure"
        case .mostDistinctPose: "Most distinct pose in this Moment"
        case .subjectUnobstructed: "Subject unobstructed"
        case .moreNaturalMoment: "More natural moment"
        case .onlyCandidate: "The strongest of this Moment"
        }
    }
}

/// A validated model verdict on one Moment.
nonisolated struct MomentAssessmentRecord: Codable, Sendable, Hashable {
    var version: Int = AnalysisPipeline.assessmentVersion
    var modelProfile: String
    var assessedAt: Date
    /// The candidates that were sent, best-first as the model ranked them.
    var rankedPhotoIDs: [UUID]
    var reasonsByPhotoID: [UUID: [PickReason]]
    /// Whether the verdict was applied (agreed with the deterministic top 2) or only recorded.
    var applied: Bool
}

/// A short run of visually similar frames.
nonisolated struct Moment: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    /// Capture order.
    var photoIDs: [UUID]
    var startedAt: Date
    var endedAt: Date
    var representativePhotoID: UUID
    /// Best first, deterministic (or model-adjusted) order of the shortlist.
    var recommendedPhotoIDs: [UUID]
    var reasonsByPhotoID: [UUID: [PickReason]]
    var assessment: MomentAssessmentRecord?

    var count: Int { photoIDs.count }
    var recommended: UUID? { recommendedPhotoIDs.first }
}

nonisolated struct SessionPicks: Codable, Sendable, Equatable {
    var version: Int = AnalysisPipeline.picksVersion
    /// One recommended photo per Moment that has a usable candidate, in capture order.
    var pickPhotoIDs: [UUID]
    var builtAt: Date
}
