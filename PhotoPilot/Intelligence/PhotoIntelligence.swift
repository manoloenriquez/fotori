import Foundation
import UIKit

/// Main-actor façade over the intelligence layer: progress per session for the UI, the
/// analysis trigger wiring, and the read side (moments, picks). It observes `SessionLibrary`
/// events; it never touches the capture path.
@Observable
final class PhotoIntelligence {
    let availability = IntelligenceAvailability()
    let analysisStore: AnalysisStore
    let coordinator: AnalysisCoordinator
    let search: PhotoSearch
    private let library: SessionLibrary
    private let settings: AppSettings
    private let isShooting: () -> Bool

    private(set) var progress: [UUID: AnalysisProgress] = [:]
    /// Cached sidecars for the sessions the UI has asked about.
    private(set) var analyses: [UUID: SessionAnalysis] = [:]
    private var knownPhotoIDs: [UUID: Set<UUID>] = [:]
    private var knownFlags: [UUID: [UUID: (Bool, Bool)]] = [:]
    @ObservationIgnored private var conditionsTask: Task<Void, Never>?
    /// A memory warning pauses analysis until this date.
    @ObservationIgnored private var memoryPressureUntil: Date = .distantPast

    init(library: SessionLibrary, sessionStore: SessionStore, settings: AppSettings,
         analyzer: any PhotoAnalyzing = VisionPhotoAnalyzer(), modelClient: (any LanguageModelClient)? = PhotoIntelligence.systemClient(),
         isShooting: @escaping () -> Bool) {
        self.library = library
        self.settings = settings
        self.isShooting = isShooting
        analysisStore = AnalysisStore(sessionStore: sessionStore)
        coordinator = AnalysisCoordinator(analysisStore: analysisStore, sessionStore: sessionStore, analyzer: analyzer)
        search = PhotoSearch(library: library, analysisStore: analysisStore, client: modelClient)
        self.modelClient = modelClient
    }

    private let modelClient: (any LanguageModelClient)?

    /// The on-device model when the OS has it; availability is checked per call.
    nonisolated static func systemClient() -> (any LanguageModelClient)? {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return SystemLanguageModelClient() }
        #endif
        return nil
    }

    /// Call once after the library loaded.
    func start() async {
        await coordinator.setHandlers(
            progress: { [weak self] id, value in Task { @MainActor in self?.progress[id] = value } },
            finished: { [weak self] id in Task { @MainActor in await self?.reloadAnalysis(id) } }
        )
        library.onEvent = { [weak self] event in self?.handle(event) }
        await availability.refresh()
        if availability.languageModel.isAvailable, let modelClient {
            await coordinator.setModelClient(modelClient)
        }
        observeConditions()
        await search.rebuild()
        for session in library.sessions {
            knownPhotoIDs[session.id] = Set(session.photos.map(\.id))
            knownFlags[session.id] = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, ($0.isFavorite, $0.isMarkedForDeletion)) })
        }
        if settings.analyzeAutomatically {
            await coordinator.enqueueAll(library.sessions.map(\.id))
        }
    }

    var isEnabled: Bool { settings.intelligenceUIEnabled }

    // MARK: Reads

    func analysis(for sessionID: UUID) -> SessionAnalysis? { analyses[sessionID] }

    func loadAnalysis(for sessionID: UUID) async {
        await reloadAnalysis(sessionID)
        await coordinator.setPrioritySession(sessionID)
    }

    private func reloadAnalysis(_ sessionID: UUID) async {
        guard let session = library.session(sessionID) else { analyses[sessionID] = nil; return }
        analyses[sessionID] = await analysisStore.analysis(for: sessionID, photoIDs: Set(session.photos.map(\.id)))
        await search.refresh(sessionID: sessionID)
    }

    // MARK: Writes (user decisions)

    /// "Choose this one" inside a Moment. Keyed by photo so it survives re-clustering.
    func choose(_ photoID: UUID, in sessionID: UUID) async {
        guard let session = library.session(sessionID) else { return }
        let ids = Set(session.photos.map(\.id))
        guard let analysis = try? await analysisStore.update(sessionID, photoIDs: ids, { analysis in
            if let moment = analysis.moment(containing: photoID) {
                for member in moment.photoIDs { analysis.userChosenPhotoIDs.remove(member) }
            }
            analysis.userChosenPhotoIDs.insert(photoID)
        }) else { return }
        analyses[sessionID] = analysis
        await coordinator.buildMomentsAndPicks(sessionID)
        await reloadAnalysis(sessionID)
    }

    func analyzeNow(_ sessionID: UUID) async {
        await coordinator.enqueue(sessionID, front: true)
    }

    func reanalyze(_ sessionID: UUID) async {
        await coordinator.invalidate(sessionID)   // work in flight for this session is discarded
        await analysisStore.reset(sessionID)
        analyses[sessionID] = nil
        progress[sessionID] = nil
        await coordinator.enqueue(sessionID, front: true)
    }

    func reanalyzeLibrary() async {
        for session in library.sessions {
            await coordinator.invalidate(session.id)
            await analysisStore.reset(session.id)
        }
        analyses.removeAll()
        progress.removeAll()
        await coordinator.enqueueAll(library.sessions.map(\.id))
    }

    // MARK: Events

    private func handle(_ event: SessionStoreEvent) {
        switch event {
        case .deleted(let id):
            knownPhotoIDs[id] = nil
            knownFlags[id] = nil
            analyses[id] = nil
            progress[id] = nil
            Task {
                await coordinator.forget(id)
                await search.refresh(sessionID: id)
            }
        case .updated(let session):
            // While a run is writing photos, wait for it to end (finishRun clears
            // activeRunStartedAt); the known ids are left as they were so that the finish
            // event sees the new photos as a change.
            guard session.activeRunStartedAt == nil else { return }
            let ids = Set(session.photos.map(\.id))
            let flags = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, ($0.isFavorite, $0.isMarkedForDeletion)) })
            let photosChanged = knownPhotoIDs[session.id] != ids
            let flagsChanged = knownFlags[session.id].map { old in
                old.count != flags.count || flags.contains { key, value in old[key].map { $0.0 != value.0 || $0.1 != value.1 } ?? true }
            } ?? false
            knownPhotoIDs[session.id] = ids
            knownFlags[session.id] = flags
            // Titles, flags and membership all live in the search documents.
            Task { await search.refresh(sessionID: session.id) }
            if photosChanged, settings.analyzeAutomatically {
                Task { await coordinator.enqueue(session.id, front: true) }
            } else if flagsChanged, analyses[session.id] != nil || progress[session.id] != nil {
                Task {
                    await coordinator.buildMomentsAndPicks(session.id)
                    await reloadAnalysis(session.id)
                }
            }
        }
    }

    // MARK: Conditions

    private func observeConditions() {
        conditionsTask?.cancel()
        conditionsTask = Task { [weak self] in
            let center = NotificationCenter.default
            let names: [Notification.Name] = [
                ProcessInfo.thermalStateDidChangeNotification,
                .NSProcessInfoPowerStateDidChange,
                UIApplication.didReceiveMemoryWarningNotification,
            ]
            await self?.pushConditions()
            await withTaskGroup(of: Void.self) { group in
                for name in names {
                    group.addTask { [weak self] in
                        for await _ in center.notifications(named: name).map({ _ in () }) {
                            if name == UIApplication.didReceiveMemoryWarningNotification {
                                await self?.noteMemoryWarning()
                            }
                            await self?.pushConditions()
                        }
                    }
                }
            }
        }
    }

    private func noteMemoryWarning() {
        memoryPressureUntil = .now.addingTimeInterval(10)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10.5))
            await self?.pushConditions()
        }
    }

    /// Called by the app when the shoot state changes and by the notification observers.
    func pushConditions() async {
        let info = ProcessInfo.processInfo
        await coordinator.updateConditions(AnalysisConditions(
            isShooting: isShooting(), isLowPowerMode: info.isLowPowerModeEnabled,
            thermalState: info.thermalState, memoryPressure: Date.now < memoryPressureUntil
        ))
    }
}
