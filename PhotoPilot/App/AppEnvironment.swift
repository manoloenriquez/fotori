import Foundation

/// Builds the long-lived objects once and hands them to the view tree. Plain wiring, no
/// container framework.
@Observable
final class AppEnvironment {
    let settings: AppSettings
    let cameraEngine: CameraEngine
    let camera: CameraModel
    let store: SessionStore
    let library: SessionLibrary
    let shoot: ShootEngine
    let intelligence: PhotoIntelligence
    let imageLoader = ImageLoader()

    var selectedTab: RootTabView.Section = .camera
    /// A finished shoot asks the Sessions tab to open this session.
    var sessionToOpen: UUID?
    /// Continue Shoot target: the next Start appends to this session.
    var continuingSessionID: UUID?

    init(settings providedSettings: AppSettings? = nil, storeRoot: URL? = nil) {
        let settings = providedSettings ?? AppSettings(defaults: Self.defaults())
        self.settings = settings
        if Self.isUITesting, !Self.isFreshInstall {
            settings.hasCompletedOnboarding = true
            settings.hasSeenReviewHint = true
        }
        if Self.isUITesting {
            // Keep UI test runs silent and independent of cue timing.
            settings.voiceGuidance = false
            settings.countdownSounds = false
        }
        Haptics.isEnabled = { [settings] in settings.haptics }
        cameraEngine = CameraEngine(configuration: settings.cameraConfiguration)
        camera = CameraModel(engine: cameraEngine, preferredPosition: settings.defaultCamera)
        store = SessionStore(rootURL: storeRoot ?? Self.storeRoot())
        library = SessionLibrary(store: store)
        let feedback = FirstShootTracker(wrapping: ShootAnnouncer(
            voiceEnabled: { [settings] in settings.voiceGuidance },
            soundsEnabled: { [settings] in settings.countdownSounds }
        ), settings: settings)
        let capturer: any PhotoCapturing
        #if DEBUG && targetEnvironment(simulator)
        capturer = SimulatedPhotoCapturer()
        #else
        capturer = cameraEngine
        #endif
        shoot = ShootEngine(capturer: capturer, store: store, feedback: feedback)
        intelligence = PhotoIntelligence(library: library, sessionStore: store, settings: settings) { [shoot] in shoot.state.isActive }
        library.activeShootSessionID = { [shoot] in shoot.targetSessionID ?? shoot.state.progress?.sessionID }
        camera.onInterruption = { [shoot] reason in shoot.cameraInterrupted(reason) }
        camera.onInterruptionEnded = { [shoot] in shoot.cameraInterruptionEnded() }
    }

    // MARK: Continue Shoot

    /// Continue Shoot: back to the camera with the shoot's last settings, camera side and
    /// zoom restored (all still editable); the next Start appends to this session.
    func beginContinue(_ sessionID: UUID) {
        guard !shoot.state.isActive, let session = library.session(sessionID) else { return }
        shoot.dismissSummary()
        settings.shootConfiguration = session.configuration
        continuingSessionID = sessionID
        selectedTab = .camera
        if let last = session.lastPhoto {
            Task { await camera.restore(position: last.cameraPosition, displayZoom: last.lensDisplayFactor) }
        }
    }

    func cancelContinue() {
        continuingSessionID = nil
    }

    /// UI-test hook: behave like a brand-new install (intro and hints unseen). Wins over the
    /// defaults `--ui-testing` sets. Compiled out of release builds.
    private static var isFreshInstall: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--fresh-install")
        #else
        false
        #endif
    }

    /// UI-test hook; compiled out of release builds.
    private static var isUITesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        false
        #endif
    }

    /// UI tests must not touch the user's real preferences.
    private static func defaults() -> UserDefaults {
        guard isUITesting, let suite = UserDefaults(suiteName: "ui-testing-\(UUID().uuidString)") else { return .standard }
        return suite
    }

    /// UI tests pass `--ui-testing` to get an empty, throwaway sessions root.
    private static func storeRoot() -> URL {
        if isUITesting {
            return URL.temporaryDirectory.appending(path: "ui-testing-sessions-\(UUID().uuidString)", directoryHint: .isDirectory)
        }
        return SessionStore.defaultRootURL()
    }
}
