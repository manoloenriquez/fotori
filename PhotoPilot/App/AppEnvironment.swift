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
    let imageLoader = ImageLoader()

    var selectedTab: RootTabView.Section = .camera
    /// A finished shoot asks the Sessions tab to open this session.
    var sessionToOpen: UUID?

    init(settings: AppSettings = AppSettings(), storeRoot: URL? = nil) {
        self.settings = settings
        cameraEngine = CameraEngine(configuration: settings.cameraConfiguration)
        camera = CameraModel(engine: cameraEngine, preferredPosition: settings.defaultCamera)
        store = SessionStore(rootURL: storeRoot ?? Self.storeRoot())
        library = SessionLibrary(store: store)
        let feedback = SystemCountdownFeedback(
            soundsEnabled: { [settings] in settings.countdownSounds },
            hapticsEnabled: { [settings] in settings.haptics }
        )
        let capturer: any PhotoCapturing
        #if DEBUG && targetEnvironment(simulator)
        capturer = SimulatedPhotoCapturer()
        #else
        capturer = cameraEngine
        #endif
        shoot = ShootEngine(capturer: capturer, store: store, feedback: feedback)
        library.activeShootSessionID = { [shoot] in shoot.state.progress?.sessionID }
        camera.onInterruption = { [shoot] reason in shoot.cameraInterrupted(reason) }
        camera.onInterruptionEnded = { [shoot] in shoot.cameraInterruptionEnded() }
    }

    /// UI tests pass `--ui-testing` to get an empty, throwaway sessions root.
    private static func storeRoot() -> URL {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            return URL.temporaryDirectory.appending(path: "ui-testing-sessions-\(UUID().uuidString)", directoryHint: .isDirectory)
        }
        return SessionStore.defaultRootURL()
    }
}
