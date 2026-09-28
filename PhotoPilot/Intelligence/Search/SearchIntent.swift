import Foundation

/// A structured filter over the library. The model (or the keyword parser) fills it; the
/// executor runs it. Nothing here is a photo id: the model never sees or returns ids.
nonisolated struct SearchIntent: Equatable, Sendable {
    enum PersonCount: String, Sendable { case one, two, several }
    struct DateRange: Equatable, Sendable { var from: Date; var to: Date }   // half-open [from, to)

    var sessionTitle: String?
    var dateRange: DateRange?
    var favoritesOnly = false
    var rejectedOnly = false
    /// Normalised like "0.5x", "1x", "2x".
    var lens: String?
    var cameraSide: CameraPosition?
    var personCount: PersonCount?
    var framing: FramingCategory?
    var tags: [SemanticTag] = []
    var sceneWords: [String] = []
    var sharpestFirst = false

    var isEmpty: Bool {
        self == SearchIntent()
    }

    /// The model refines the keyword parser; it never overrides it. Anything the parser
    /// recognised stands, and the model only fills fields the parser left empty (tested on the
    /// iOS 27 simulator: the model read "full body photos from today" as two people with no
    /// framing, which replacing would have turned into zero results).
    func refined(by model: SearchIntent) -> SearchIntent {
        var merged = self
        if merged.sessionTitle == nil { merged.sessionTitle = model.sessionTitle }
        if merged.dateRange == nil { merged.dateRange = model.dateRange }
        merged.favoritesOnly = favoritesOnly || model.favoritesOnly
        merged.rejectedOnly = rejectedOnly || model.rejectedOnly
        if merged.lens == nil { merged.lens = model.lens }
        if merged.cameraSide == nil { merged.cameraSide = model.cameraSide }
        if merged.personCount == nil { merged.personCount = model.personCount }
        if merged.framing == nil { merged.framing = model.framing }
        for tag in model.tags where !merged.tags.contains(tag) { merged.tags.append(tag) }
        merged.sharpestFirst = sharpestFirst || model.sharpestFirst
        return merged
    }

    static func normalizeLens(_ raw: String) -> String? {
        let cleaned = raw.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        let digits = cleaned.replacingOccurrences(of: "x", with: "")
        guard let value = Double(digits) else { return nil }
        return value == value.rounded() ? "\(Int(value))x" : "\(value)x"
    }
}
