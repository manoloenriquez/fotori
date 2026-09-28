import Foundation

nonisolated struct SearchScope: Equatable, Sendable {
    var sessionID: UUID?
    static let all = SearchScope(sessionID: nil)
}

nonisolated struct SearchHit: Sendable, Equatable, Identifiable {
    let document: SearchDocument
    let score: Double
    var id: UUID { document.photoID }
}

/// Filters and ranks documents for an intent. Pure and cheap: thousands of documents in
/// well under a millisecond, so it runs on the main actor on every keystroke.
nonisolated enum SearchExecutor {
    static func run(_ intent: SearchIntent, over documents: [SearchDocument], scope: SearchScope = .all) -> [SearchHit] {
        var hits: [SearchHit] = []
        for document in documents {
            if let sessionID = scope.sessionID, document.sessionID != sessionID { continue }
            if intent.favoritesOnly, !document.isFavorite { continue }
            // Rejected photos only appear when the query asks for them.
            if intent.rejectedOnly != document.isRejected { continue }
            if let range = intent.dateRange, !(document.capturedAt >= range.from && document.capturedAt < range.to) { continue }
            if let lens = intent.lens, document.lens != lens { continue }
            if let side = intent.cameraSide, document.cameraSide != side { continue }
            if let count = intent.personCount {
                guard let people = document.personCount else { continue }
                switch count {
                case .one: if people != 1 { continue }
                case .two: if people != 2 { continue }
                case .several: if people < 3 { continue }
                }
            }
            if let framing = intent.framing {
                guard let actual = document.framing else { continue }
                if framing == .fullBody { if actual != .fullBody && actual != .wide { continue } }
                else if actual != framing { continue }
            }
            var score = 0.0
            // Tags and scene words are two ways of asking for the same thing: a photo qualifies
            // when it carries a requested tag or when a requested word appears in its title,
            // scene labels or description.
            var contentMatched = intent.tags.isEmpty && intent.sceneWords.isEmpty
            let tagMatches = intent.tags.filter { document.semanticTags.contains($0) }.count
            if tagMatches > 0 { contentMatched = true; score += Double(tagMatches) * 3 }
            if !intent.sceneWords.isEmpty {
                let words = document.words
                let matched = intent.sceneWords.filter { word in words.contains { $0.hasPrefix(word) } }.count
                if matched > 0 { contentMatched = true; score += Double(matched) * 2 }
            }
            if !contentMatched { continue }
            if let title = intent.sessionTitle {
                let titleTokens = SearchTokenizer.tokens(title)
                let docTokens = SearchTokenizer.tokens(document.sessionTitle)
                let matched = titleTokens.filter { token in docTokens.contains { $0.hasPrefix(token) } }.count
                if matched < max(1, titleTokens.count) { continue }
                score += 2
            }
            if document.isFavorite { score += 1 }
            if document.isPick { score += 0.5 }
            if intent.sharpestFirst { score += (document.sharpness ?? 0) * 4 }
            hits.append(SearchHit(document: document, score: score))
        }
        return hits.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.document.capturedAt != $1.document.capturedAt { return $0.document.capturedAt > $1.document.capturedAt }
            return $0.document.sequence < $1.document.sequence
        }
    }
}
