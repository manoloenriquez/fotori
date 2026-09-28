import Foundation

/// What search knows about one photo. Derived from the manifest (always) and the sidecar
/// (when present), rebuilt from those files, never a third source of truth.
nonisolated struct SearchDocument: Sendable, Equatable, Identifiable {
    let photoID: UUID
    let sessionID: UUID
    let sessionTitle: String
    let capturedAt: Date
    let sequence: Int
    let isFavorite: Bool
    let isRejected: Bool
    let lens: String?
    let cameraSide: CameraPosition
    // From the sidecar
    let framing: FramingCategory?
    let personCount: Int?
    let sceneTags: [String]
    let semanticTags: [SemanticTag]
    let description: String
    let sharpness: Double?
    let isPick: Bool
    /// Lower-cased words the free-text part of a query can match; computed once.
    let words: Set<String>

    var id: UUID { photoID }

    init(photoID: UUID, sessionID: UUID, sessionTitle: String, capturedAt: Date, sequence: Int, isFavorite: Bool, isRejected: Bool,
         lens: String?, cameraSide: CameraPosition, framing: FramingCategory?, personCount: Int?, sceneTags: [String],
         semanticTags: [SemanticTag], description: String, sharpness: Double?, isPick: Bool) {
        self.photoID = photoID; self.sessionID = sessionID; self.sessionTitle = sessionTitle; self.capturedAt = capturedAt
        self.sequence = sequence; self.isFavorite = isFavorite; self.isRejected = isRejected; self.lens = lens; self.cameraSide = cameraSide
        self.framing = framing; self.personCount = personCount; self.sceneTags = sceneTags; self.semanticTags = semanticTags
        self.description = description; self.sharpness = sharpness; self.isPick = isPick
        var words = Set(SearchTokenizer.tokens(sessionTitle))
        words.formUnion(sceneTags.flatMap { SearchTokenizer.tokens($0.replacingOccurrences(of: "_", with: " ")) })
        words.formUnion(SearchTokenizer.tokens(description))
        for tag in semanticTags { words.formUnion(tag.searchWords.flatMap(SearchTokenizer.tokens)) }
        self.words = words
    }

    static func make(photo: SessionPhoto, session: Session, analysis: SessionAnalysis?) -> SearchDocument {
        let entry = analysis?.photos[photo.id]
        let moment = analysis?.moment(containing: photo.id)
        let semantic = entry?.semantic ?? moment.flatMap { analysis?.photos[$0.representativePhotoID]?.semantic }
        return SearchDocument(
            photoID: photo.id, sessionID: session.id, sessionTitle: session.title, capturedAt: photo.capturedAt, sequence: photo.sequence,
            isFavorite: photo.isFavorite, isRejected: photo.isMarkedForDeletion,
            lens: photo.lensDisplayFactor.map { SearchIntent.normalizeLens("\($0)") ?? "\($0)x" } ?? photo.lensLabel.flatMap(SearchIntent.normalizeLens),
            cameraSide: photo.cameraPosition,
            framing: entry?.vision?.framing, personCount: entry?.vision?.personCount,
            sceneTags: entry?.vision?.sceneTags ?? [],
            semanticTags: (semantic?.tags ?? []).compactMap(SemanticTag.init(rawValue:)),
            description: semantic?.description ?? "",
            sharpness: entry?.vision?.sharpness,
            isPick: analysis?.picks?.pickPhotoIDs.contains(photo.id) ?? false
        )
    }
}

nonisolated enum SearchTokenizer {
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
    }
}
