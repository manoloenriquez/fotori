import Foundation

/// The no-model path: a synonym table over the same vocabulary the model is given, so both
/// paths agree. Words it doesn't recognise become scene words matched against tags,
/// descriptions and session titles.
nonisolated enum KeywordIntentParser {
    static let favoriteWords: Set<String> = ["favorite", "favorites", "favourite", "favourites", "fav", "favs", "hearted", "liked", "loved"]
    static let rejectedWords: Set<String> = ["rejected", "rejects", "deleted", "trashed", "trash", "discarded"]
    static let frontWords: Set<String> = ["selfie", "selfies", "front"]
    static let fullBodyPhrases = ["full body", "full-body", "fullbody", "head to toe", "whole body"]
    static let halfBodyPhrases = ["half body", "half-body", "waist up", "upper body"]
    static let closeUpPhrases = ["close up", "close-up", "closeup", "headshot", "portrait"]
    static let twoPhrases = ["both of us", "two of us", "two people", "couple", "us two", "pair"]
    static let severalPhrases = ["group", "everyone", "several people", "many people", "three people", "four people"]
    static let onePhrases = ["alone", "just me", "solo", "one person", "only me"]
    static let sharpestPhrases = ["sharpest", "sharp", "best", "clearest", "crisp"]
    static let stopWords: Set<String> = ["show", "me", "my", "the", "a", "an", "photos", "photo", "pictures", "picture", "pics", "pic", "shots", "shot", "of", "from", "in", "with", "where", "im", "i", "am", "and", "all", "session", "sessions", "shoot", "shoots", "at", "on", "for", "please", "find", "search", "images", "image", "only", "that", "are", "was", "were", "taken", "look", "looking", "camera", "which", "one", "ones", "any"]

    static func parse(_ query: String, today: Date = .now, calendar: Calendar = .current) -> SearchIntent {
        var intent = SearchIntent()
        var text = " " + query.lowercased().replacingOccurrences(of: "’", with: "'") + " "

        func consume(_ phrases: [String]) -> Bool {
            var found = false
            for phrase in phrases where text.contains(" \(phrase) ") || text.contains(" \(phrase)s ") {
                text = text.replacingOccurrences(of: " \(phrase)s ", with: " ").replacingOccurrences(of: " \(phrase) ", with: " ")
                found = true
            }
            return found
        }

        // Dates
        if consume(["yesterday"]) {
            let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: today)!)
            intent.dateRange = SearchIntent.DateRange(from: start, to: calendar.startOfDay(for: today))
        } else if consume(["today"]) {
            let start = calendar.startOfDay(for: today)
            intent.dateRange = SearchIntent.DateRange(from: start, to: calendar.date(byAdding: .day, value: 1, to: start)!)
        } else if consume(["last week", "this week", "past week"]) {
            let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -7, to: today)!)
            intent.dateRange = SearchIntent.DateRange(from: start, to: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today))!)
        } else if consume(["last month", "this month", "past month"]) {
            let start = calendar.startOfDay(for: calendar.date(byAdding: .month, value: -1, to: today)!)
            intent.dateRange = SearchIntent.DateRange(from: start, to: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today))!)
        } else if let range = monthRange(in: text, today: today, calendar: calendar) {
            intent.dateRange = range.range
            text = text.replacingOccurrences(of: range.matched, with: " ")
        }

        // Lens: "0.5x", "1x", "2 x", "ultra wide", "telephoto"
        if let match = text.firstMatch(of: /\s(\d(?:\.\d)?)\s?[x×]\s/) {
            intent.lens = SearchIntent.normalizeLens(String(match.1) + "x")
            text = text.replacingOccurrences(of: String(match.0), with: " ")
        } else if consume(["ultra wide", "ultrawide", "ultra-wide"]) {
            intent.lens = "0.5x"
        } else if consume(["telephoto", "zoomed", "zoom"]) {
            intent.lens = "3x"
        }

        if consume(fullBodyPhrases) { intent.framing = .fullBody }
        else if consume(halfBodyPhrases) { intent.framing = .halfBody }
        else if consume(closeUpPhrases) { intent.framing = .closeUp }

        if consume(twoPhrases) { intent.personCount = .two }
        else if consume(severalPhrases) { intent.personCount = .several }
        else if consume(onePhrases) { intent.personCount = .one }

        if consume(sharpestPhrases) { intent.sharpestFirst = true }

        // Semantic tags by their search words (longest phrases first so "looking at the camera"
        // wins over "camera"). The words stay in the text as well: a tag is one way to match,
        // the same word in a session title or description is another ("Dinner Outfit").
        let tagPhrases = SemanticTag.allCases.flatMap { tag in tag.searchWords.map { ($0, tag) } }.sorted { $0.0.count > $1.0.count }
        for (phrase, tag) in tagPhrases where text.contains(" \(phrase) ") || text.contains(" \(phrase)s ") {
            if !intent.tags.contains(tag) { intent.tags.append(tag) }
        }

        // Remaining single words.
        var remaining: [String] = []
        for word in SearchTokenizer.tokens(text) {
            if favoriteWords.contains(word) { intent.favoritesOnly = true }
            else if rejectedWords.contains(word) { intent.rejectedOnly = true }
            else if frontWords.contains(word) { intent.cameraSide = .front }
            else if word == "back" || word == "rear" { intent.cameraSide = .back }
            else if !stopWords.contains(word) { remaining.append(word) }
        }
        intent.sceneWords = remaining
        return intent
    }

    /// "in May", "May 2026", "on 12 May", "May 12".
    private static func monthRange(in text: String, today: Date, calendar: Calendar) -> (matched: String, range: SearchIntent.DateRange)? {
        let months = calendar.monthSymbols.map { $0.lowercased() } + calendar.shortMonthSymbols.map { $0.lowercased() }
        for (index, name) in months.enumerated() {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            guard let regex = try? Regex("\\s(?:on\\s|in\\s)?(?:(\\d{1,2})\\s)?\(escaped)(?:\\s(\\d{1,2}))?(?:\\s(\\d{4}))?\\s"),
                  let match = text.firstMatch(of: regex) else { continue }
            let month = index % 12 + 1
            let output = match.output
            let dayString = output[1].substring.map(String.init) ?? output[2].substring.map(String.init)
            let year = output[3].substring.flatMap { Int($0) } ?? calendar.component(.year, from: today)
            var components = DateComponents(year: year, month: month, day: dayString.flatMap { Int($0) } ?? 1)
            guard let start = calendar.date(from: components) else { continue }
            let end: Date
            if dayString != nil {
                end = calendar.date(byAdding: .day, value: 1, to: start)!
            } else {
                components.month = month + 1
                end = calendar.date(from: components) ?? calendar.date(byAdding: .month, value: 1, to: start)!
            }
            return (String(output[0].substring ?? ""), SearchIntent.DateRange(from: start, to: end))
        }
        return nil
    }
}
