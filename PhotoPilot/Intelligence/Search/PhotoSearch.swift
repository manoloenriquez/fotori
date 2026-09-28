import Foundation

/// The in-app search: an index of `SearchDocument`s derived from the library and sidecars, a
/// query path that answers instantly from the keyword parser and then, when a model is
/// available, swaps in its interpretation if it differs. Results are photo ids that exist in
/// the library at the moment they are shown.
@Observable
final class PhotoSearch {
    private(set) var documents: [SearchDocument] = []
    private(set) var results: [SearchHit] = []
    private(set) var intent = SearchIntent()
    private(set) var isInterpreting = false
    private(set) var interpretedByModel = false
    var scope: SearchScope = .all
    var query = "" {
        didSet { if query != oldValue { search() } }
    }

    private let library: SessionLibrary
    private let analysisStore: AnalysisStore
    private let client: (any LanguageModelClient)?
    @ObservationIgnored private var interpretTask: Task<Void, Never>?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var analyses: [UUID: SessionAnalysis] = [:]

    init(library: SessionLibrary, analysisStore: AnalysisStore, client: (any LanguageModelClient)?) {
        self.library = library
        self.analysisStore = analysisStore
        self.client = client
    }

    /// Rebuilds every document from the library and the cached sidecars.
    func rebuild() async {
        var docs: [SearchDocument] = []
        for session in library.sessions {
            let analysis = await analysisStore.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
            analyses[session.id] = analysis
            for photo in session.photos { docs.append(SearchDocument.make(photo: photo, session: session, analysis: analysis)) }
        }
        documents = docs
        if !query.isEmpty { execute(intent) }
    }

    /// Replays one session (rename, flags, appended photos, analysis finished, deletion) from
    /// the store, which is the truth even while the library cache is still catching up.
    func refresh(sessionID: UUID) async {
        let session = await analysisStore.sessionStore.session(sessionID)
        documents.removeAll { $0.sessionID == sessionID }
        if let session {
            let analysis = await analysisStore.analysis(for: session.id, photoIDs: Set(session.photos.map(\.id)))
            analyses[session.id] = analysis
            documents.append(contentsOf: session.photos.map { SearchDocument.make(photo: $0, session: session, analysis: analysis) })
        } else {
            analyses[sessionID] = nil
        }
        if !query.isEmpty { execute(intent) }
    }

    var exampleQueries: [String] {
        ["Full body favorites", "Both of us in frame", "Photos from yesterday", "Walking photos"]
    }

    private func search() {
        interpretTask?.cancel()
        interpretedByModel = false
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            intent = SearchIntent()
            isInterpreting = false
            return
        }
        let keyword = KeywordIntentParser.parse(trimmed)
        execute(keyword)
        guard let client else { isInterpreting = false; return }
        isInterpreting = true
        interpretTask = Task { [weak self] in
            // Debounce typing; the keyword results are already on screen.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            let modelIntent: SearchIntent?
            do {
                modelIntent = try await client.interpretSearch(trimmed, today: .now)
                Log.intelligence.info("search interpreted by model: \(String(describing: modelIntent), privacy: .public)")
            } catch {
                modelIntent = nil
                Log.intelligence.notice("search model interpretation unavailable: \(error.localizedDescription, privacy: .public)")
            }
            guard !Task.isCancelled, let self else { return }
            self.isInterpreting = false
            guard let modelIntent else { return }
            let refined = keyword.refined(by: modelIntent)
            guard refined != keyword else { return }
            let refinedResults = SearchExecutor.run(refined, over: self.documents, scope: self.scope)
            // A refinement that empties a non-empty answer is more likely a misreading than a
            // better one: keep what the user already sees.
            guard !refinedResults.isEmpty || self.results.isEmpty else { return }
            self.interpretedByModel = true
            self.intent = refined
            self.results = refinedResults
        }
    }

    /// Results are documents; the results grid resolves each id against the library at render
    /// time and skips anything that no longer exists.
    private func execute(_ intent: SearchIntent) {
        self.intent = intent
        results = SearchExecutor.run(intent, over: documents, scope: scope)
    }
}
