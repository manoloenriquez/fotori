import Foundation
import Testing
@testable import PhotoPilot

@Suite struct KeywordIntentParserTests {
    let today = Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 12))!

    @Test func favoritesAndFraming() {
        let intent = KeywordIntentParser.parse("full body favorites", today: today)
        #expect(intent.favoritesOnly && intent.framing == .fullBody)
        #expect(intent.sceneWords.isEmpty)
    }

    @Test func peopleCountsAndCamera() {
        #expect(KeywordIntentParser.parse("photos where both of us are in frame").personCount == .two)
        #expect(KeywordIntentParser.parse("group shots").personCount == .several)
        #expect(KeywordIntentParser.parse("selfies").cameraSide == .front)
        #expect(KeywordIntentParser.parse("show my 1x photos").lens == "1x")
        #expect(KeywordIntentParser.parse("0.5x pictures").lens == "0.5x")
        #expect(KeywordIntentParser.parse("ultra wide shots").lens == "0.5x")
    }

    @Test func relativeDates() {
        let yesterday = KeywordIntentParser.parse("photos from yesterday", today: today).dateRange!
        #expect(Calendar.current.isDate(yesterday.from, inSameDayAs: today.addingTimeInterval(-86_400)))
        #expect(Calendar.current.isDate(yesterday.to, inSameDayAs: today))
        let month = KeywordIntentParser.parse("photos from May", today: today).dateRange!
        #expect(Calendar.current.component(.month, from: month.from) == 5)
        #expect(Calendar.current.component(.month, from: month.to) == 6)
        let day = KeywordIntentParser.parse("on 12 May 2025", today: today).dateRange!
        #expect(Calendar.current.dateComponents([.year, .month, .day], from: day.from) == DateComponents(year: 2025, month: 5, day: 12))
    }

    @Test func semanticTagsAndSceneWords() {
        let intent = KeywordIntentParser.parse("walking photos from the beach looking at the camera")
        #expect(intent.tags.contains(.walking) && intent.tags.contains(.beach) && intent.tags.contains(.lookingAtCamera))
        #expect(!intent.sceneWords.contains("camera"))
        #expect(intent.sceneWords.contains("walking") && intent.sceneWords.contains("beach"))
        let bali = KeywordIntentParser.parse("photos I rejected from Bali")
        #expect(bali.rejectedOnly && bali.sceneWords == ["bali"])
        #expect(KeywordIntentParser.parse("the sharpest photos").sharpestFirst)
    }
}

@Suite struct SearchIntentRefinementTests {
    /// Regression from the iOS 27 simulator: the model misread framing as a person count.
    @Test func modelNeverOverridesWhatTheParserRecognised() {
        let keyword = KeywordIntentParser.parse("full body photos from today")
        var model = SearchIntent()
        model.personCount = .two
        model.dateRange = SearchIntent.DateRange(from: .distantPast, to: .distantFuture)
        let refined = keyword.refined(by: model)
        #expect(refined.framing == .fullBody)
        #expect(refined.dateRange == keyword.dateRange)
        #expect(refined.personCount == .two)   // an empty field may be filled
    }

    @Test func modelAddsPoseTagsTheParserMissed() {
        let keyword = KeywordIntentParser.parse("photos of me strolling")
        var model = SearchIntent(); model.tags = [.walking]
        #expect(keyword.refined(by: model).tags.contains(.walking))
        #expect(keyword.refined(by: SearchIntent()) == keyword)
    }
}

@Suite struct SearchExecutorTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func doc(_ i: Int, title: String = "Photoshoot", favorite: Bool = false, rejected: Bool = false, lens: String? = "1x",
                     side: CameraPosition = .back, framing: FramingCategory? = .fullBody, people: Int? = 1, scene: [String] = [],
                     tags: [SemanticTag] = [], description: String = "", sharpness: Double? = 0.5, daysAgo: Double = 0) -> SearchDocument {
        SearchDocument(photoID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!, sessionID: UUID(uuidString: "11111111-0000-0000-0000-000000000000")!,
                       sessionTitle: title, capturedAt: t0.addingTimeInterval(-daysAgo * 86_400), sequence: i, isFavorite: favorite, isRejected: rejected,
                       lens: lens, cameraSide: side, framing: framing, personCount: people, sceneTags: scene, semanticTags: tags,
                       description: description, sharpness: sharpness, isPick: false)
    }

    @Test func filtersCombine() {
        let docs = [doc(1, favorite: true, framing: .fullBody), doc(2, favorite: true, framing: .closeUp), doc(3, framing: .fullBody), doc(4, favorite: true, framing: .wide)]
        var intent = SearchIntent(); intent.favoritesOnly = true; intent.framing = .fullBody
        #expect(SearchExecutor.run(intent, over: docs).map(\.document.sequence) == [1, 4])   // wide counts as full body
    }

    @Test func sessionTitleAndSceneWordsMatchByPrefix() {
        let docs = [doc(1, title: "Bali — Thomas Beach"), doc(2, title: "Dinner Outfit"), doc(3, scene: ["beach", "outdoor"]), doc(4, description: "One person walking on the beach")]
        var intent = SearchIntent(); intent.sessionTitle = "thomas"
        #expect(SearchExecutor.run(intent, over: docs).map(\.document.sequence) == [1])
        var words = SearchIntent(); words.sceneWords = ["beach"]
        #expect(Set(SearchExecutor.run(words, over: docs).map(\.document.sequence)) == [1, 3, 4])
    }

    @Test func rejectedHiddenUnlessAskedAndTagsRequireAMatch() {
        let docs = [doc(1, rejected: true, tags: [.walking]), doc(2, tags: [.walking]), doc(3, tags: [.seated]), doc(4, title: "Walking tour")]
        var walking = SearchIntent(); walking.tags = [.walking]
        #expect(SearchExecutor.run(walking, over: docs).map(\.document.sequence) == [2])   // rejected stays hidden
        walking.sceneWords = ["walking"]
        #expect(Set(SearchExecutor.run(walking, over: docs).map(\.document.sequence)) == [2, 4])   // a title word also qualifies
        #expect(SearchExecutor.run(SearchIntent(), over: docs).map(\.document.sequence) == [2, 3, 4])
        var rejected = SearchIntent(); rejected.rejectedOnly = true
        #expect(SearchExecutor.run(rejected, over: docs).map(\.document.sequence) == [1])
    }

    @Test func peopleLensSideDateAndScope() {
        let docs = [doc(1, people: 2, daysAgo: 3), doc(2, lens: "2x", side: .front, people: 1), doc(3, people: 3, daysAgo: 1)]
        var two = SearchIntent(); two.personCount = .two
        #expect(SearchExecutor.run(two, over: docs).map(\.document.sequence) == [1])
        var several = SearchIntent(); several.personCount = .several
        #expect(SearchExecutor.run(several, over: docs).map(\.document.sequence) == [3])
        var front = SearchIntent(); front.cameraSide = .front; front.lens = "2x"
        #expect(SearchExecutor.run(front, over: docs).map(\.document.sequence) == [2])
        var recent = SearchIntent(); recent.dateRange = SearchIntent.DateRange(from: t0.addingTimeInterval(-2 * 86_400), to: t0.addingTimeInterval(1))
        #expect(SearchExecutor.run(recent, over: docs).map(\.document.sequence) == [2, 3])
        #expect(SearchExecutor.run(SearchIntent(), over: docs, scope: SearchScope(sessionID: UUID())).isEmpty)
    }

    @Test func rankingPrefersFavoritesThenRecency() {
        let docs = [doc(1, daysAgo: 2), doc(2, favorite: true, daysAgo: 5), doc(3, daysAgo: 1)]
        #expect(SearchExecutor.run(SearchIntent(), over: docs).map(\.document.sequence) == [2, 3, 1])
        var sharpest = SearchIntent(); sharpest.sharpestFirst = true
        let sharp = [doc(1, sharpness: 0.2), doc(2, sharpness: 0.9)]
        #expect(SearchExecutor.run(sharpest, over: sharp).map(\.document.sequence) == [2, 1])
    }
}

@Suite struct PickAssessmentValidatorTests {
    let ids = (0..<3).map { _ in UUID() }
    let labels = ["A", "B", "C"]

    @Test func validVerdictIsAccepted() {
        let raw = RawPickAssessment(best: "b", ranking: ["B", "A", "C"], reasons: [("B", "sharper"), ("A", "eyesOpen")])
        let record = PickAssessmentValidator.validate(raw, labels: labels, photoIDs: ids, deterministic: ids, profile: "test")!
        #expect(record.rankedPhotoIDs == [ids[1], ids[0], ids[2]])
        #expect(record.reasonsByPhotoID[ids[1]] == [.sharper])
        #expect(record.applied)   // B was deterministic #2
    }

    @Test func inventedLabelsBadPermutationsAndUnknownReasonsAreRejected() {
        #expect(PickAssessmentValidator.validate(RawPickAssessment(best: "D", ranking: ["D", "A", "B"], reasons: []), labels: labels, photoIDs: ids, deterministic: ids, profile: "t") == nil)
        #expect(PickAssessmentValidator.validate(RawPickAssessment(best: "A", ranking: ["A", "A", "B"], reasons: []), labels: labels, photoIDs: ids, deterministic: ids, profile: "t") == nil)
        #expect(PickAssessmentValidator.validate(RawPickAssessment(best: "A", ranking: ["B", "A", "C"], reasons: []), labels: labels, photoIDs: ids, deterministic: ids, profile: "t") == nil)
        #expect(PickAssessmentValidator.validate(RawPickAssessment(best: "A", ranking: ["A", "B", "C"], reasons: [("A", "prettier")]), labels: labels, photoIDs: ids, deterministic: ids, profile: "t") == nil)
        #expect(PickAssessmentValidator.validate(RawPickAssessment(best: "A", ranking: ["A", "B", "C"], reasons: [("Z", "sharper")]), labels: labels, photoIDs: ids, deterministic: ids, profile: "t") == nil)
    }

    @Test func verdictOutsideDeterministicTopTwoIsRecordedButNotApplied() {
        let raw = RawPickAssessment(best: "C", ranking: ["C", "A", "B"], reasons: [])
        let record = PickAssessmentValidator.validate(raw, labels: labels, photoIDs: ids, deterministic: ids, profile: "t")!
        #expect(!record.applied)
    }

    @Test func semanticOutputIsFilteredToVocabularyAndBounded() {
        let clean = PickAssessmentValidator.validate(RawSemanticDescription(tags: ["walking", "gorgeous", "beach", "walking"], description: String(repeating: "x", count: 200) + "\nmore"))
        #expect(clean.tags == ["walking", "beach"])
        #expect(clean.description.count == 120)
    }
}

/// The main-actor search over a real library: documents follow renames, flags, deletions.
@MainActor
@Suite struct PhotoSearchTests {
    let temp = TemporaryStore()

    private func makeLibrary() async throws -> (SessionLibrary, PhotoSearch, Session) {
        let library = SessionLibrary(store: temp.store)
        await library.load()
        var session = try await temp.store.createSession(configuration: .default)
        for i in 1...3 {
            let files = try await PhotoFileStore().save(FakeCapturer.photo(number: i), sequence: i, in: temp.store.directory(for: session.id))
            session = try await temp.store.append(SessionPhoto(id: UUID(), sequence: i, capturedAt: .now, fileName: files.fileName, thumbnailFileName: files.thumbnailFileName,
                                                               pixelWidth: 96, pixelHeight: 72, cameraPosition: .back, lensLabel: "1×", lensDisplayFactor: 1), to: session.id)
        }
        try await temp.store.rename(session.id, to: "Bali Beach")
        // Let the library apply the events.
        try await Task.sleep(for: .milliseconds(50))
        let search = PhotoSearch(library: library, analysisStore: AnalysisStore(sessionStore: temp.store), client: nil)
        await search.rebuild()
        return (library, search, session)
    }

    @Test func documentsFollowTheLibrary() async throws {
        let (library, search, session) = try await makeLibrary()
        #expect(search.documents.count == 3)
        search.query = "bali"
        #expect(search.results.count == 3)
        search.query = "favorites"
        #expect(search.results.isEmpty)

        try await temp.store.setFavorite(true, photoIDs: [session.photos[0].id], in: session.id)
        await search.refresh(sessionID: session.id)
        #expect(search.results.map(\.document.photoID) == [session.photos[0].id])

        try await temp.store.rename(session.id, to: "Dinner Outfit")
        try await Task.sleep(for: .milliseconds(50))
        await search.refresh(sessionID: session.id)
        search.query = "dinner outfit favorites"
        #expect(search.results.count == 1)
        search.query = "bali"
        #expect(search.results.isEmpty)

        try await temp.store.deleteSession(session.id)
        try await Task.sleep(for: .milliseconds(50))
        await search.refresh(sessionID: session.id)
        search.query = "dinner"
        #expect(search.results.isEmpty && search.documents.isEmpty)
        _ = library
    }

    @Test func deletedPhotosLeaveTheIndexOnRefresh() async throws {
        let (_, search, session) = try await makeLibrary()
        search.query = "bali"
        #expect(search.results.count == 3)
        try await temp.store.deletePhotos([session.photos[0].id], in: session.id)
        await search.refresh(sessionID: session.id)
        #expect(search.results.count == 2)
        #expect(!search.results.contains { $0.document.photoID == session.photos[0].id })
    }
}
