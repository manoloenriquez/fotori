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

    static func normalizeLens(_ raw: String) -> String? {
        let cleaned = raw.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        let digits = cleaned.replacingOccurrences(of: "x", with: "")
        guard let value = Double(digits) else { return nil }
        return value == value.rounded() ? "\(Int(value))x" : "\(value)x"
    }
}
