import Foundation

/// User preferences over `UserDefaults`. Stored properties with `didSet` so `@Observable`
/// tracks them and every change lands in defaults immediately.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    // Camera
    var defaultCamera: CameraPosition { didSet { defaults.set(defaultCamera.rawValue, forKey: Key.defaultCamera) } }
    var rememberLastLens: Bool { didSet { defaults.set(rememberLastLens, forKey: Key.rememberLastLens) } }
    var lastLensDisplayFactor: Double? { didSet { defaults.set(lastLensDisplayFactor, forKey: Key.lastLensDisplayFactor) } }
    var photoCodec: PhotoCodec { didSet { defaults.set(photoCodec.rawValue, forKey: Key.photoCodec) } }
    var resolutionTier: ResolutionTier { didSet { defaults.set(resolutionTier.rawValue, forKey: Key.resolutionTier) } }
    var showGrid: Bool { didSet { defaults.set(showGrid, forKey: Key.showGrid) } }
    var mirrorFrontPhotos: Bool { didSet { defaults.set(mirrorFrontPhotos, forKey: Key.mirrorFrontPhotos) } }

    // Shoot
    var shootConfiguration: ShootConfiguration {
        didSet { defaults.set(try? JSONEncoder().encode(shootConfiguration), forKey: Key.shootConfiguration) }
    }
    /// "Shoot sounds": countdown beeps, start tone, the capture tick, done / stopped tones.
    var countdownSounds: Bool { didSet { defaults.set(countdownSounds, forKey: Key.countdownSounds) } }
    /// Spoken countdown start, milestones and the end of the shoot.
    var voiceGuidance: Bool { didSet { defaults.set(voiceGuidance, forKey: Key.voiceGuidance) } }
    /// First-run hint on the camera disappears after the first shoot that saves photos.
    var hasCompletedFirstShoot: Bool { didSet { defaults.set(hasCompletedFirstShoot, forKey: Key.firstShoot) } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: Key.haptics) } }

    // Photo Intelligence
    /// Development gate: the Picks row, the search field and the settings section stay hidden
    /// until the camera loop is signed off on a physical iPhone (PRD §7). Default off.
    var intelligenceUIEnabled: Bool { didSet { defaults.set(intelligenceUIEnabled, forKey: Key.intelligenceUI) } }
    var picksEnabled: Bool { didSet { defaults.set(picksEnabled, forKey: Key.picksEnabled) } }
    var analyzeAutomatically: Bool { didSet { defaults.set(analyzeAutomatically, forKey: Key.analyzeAutomatically) } }
    var photoSearchEnabled: Bool { didSet { defaults.set(photoSearchEnabled, forKey: Key.photoSearchEnabled) } }

    // Onboarding
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.onboarding) } }
    /// The one-time swipe hint on the first review was shown (or skipped for an existing user).
    var hasSeenReviewHint: Bool { didSet { defaults.set(hasSeenReviewHint, forKey: Key.reviewHint) } }

    // Gallery
    var autoOpenSessionAfterShoot: Bool { didSet { defaults.set(autoOpenSessionAfterShoot, forKey: Key.autoOpenSession) } }
    var confirmDeletion: Bool { didSet { defaults.set(confirmDeletion, forKey: Key.confirmDeletion) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultCamera = CameraPosition(rawValue: defaults.string(forKey: Key.defaultCamera) ?? "") ?? .back
        rememberLastLens = defaults.object(forKey: Key.rememberLastLens) as? Bool ?? true
        lastLensDisplayFactor = defaults.object(forKey: Key.lastLensDisplayFactor) as? Double
        photoCodec = PhotoCodec(rawValue: defaults.string(forKey: Key.photoCodec) ?? "") ?? .heif
        resolutionTier = ResolutionTier(rawValue: defaults.string(forKey: Key.resolutionTier) ?? "") ?? .standard
        showGrid = defaults.bool(forKey: Key.showGrid)
        mirrorFrontPhotos = defaults.object(forKey: Key.mirrorFrontPhotos) as? Bool ?? true
        shootConfiguration = defaults.data(forKey: Key.shootConfiguration)
            .flatMap { try? JSONDecoder().decode(ShootConfiguration.self, from: $0) } ?? .default
        countdownSounds = defaults.object(forKey: Key.countdownSounds) as? Bool ?? true
        voiceGuidance = defaults.object(forKey: Key.voiceGuidance) as? Bool ?? true
        hasCompletedFirstShoot = defaults.bool(forKey: Key.firstShoot)
        haptics = defaults.object(forKey: Key.haptics) as? Bool ?? true
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboarding)
        hasSeenReviewHint = defaults.bool(forKey: Key.reviewHint)
        #if DEBUG
        let launchFlag = ProcessInfo.processInfo.arguments.contains("--intelligence-ui")
        #else
        let launchFlag = false
        #endif
        let uiEnabled = defaults.object(forKey: Key.intelligenceUI) as? Bool ?? launchFlag
        intelligenceUIEnabled = uiEnabled
        picksEnabled = defaults.object(forKey: Key.picksEnabled) as? Bool ?? true
        // Off until the development gate opens: analysing a library nobody can see wastes battery.
        analyzeAutomatically = defaults.object(forKey: Key.analyzeAutomatically) as? Bool ?? uiEnabled
        photoSearchEnabled = defaults.object(forKey: Key.photoSearchEnabled) as? Bool ?? true
        autoOpenSessionAfterShoot = defaults.object(forKey: Key.autoOpenSession) as? Bool ?? true
        confirmDeletion = defaults.object(forKey: Key.confirmDeletion) as? Bool ?? true
    }

    /// The camera screen's quick control over the two feedback settings.
    enum ShootAudio: String, CaseIterable, Identifiable {
        case voiceAndSounds, soundsOnly, silent
        var id: String { rawValue }
        var title: String {
            switch self {
            case .voiceAndSounds: "Voice & sounds"
            case .soundsOnly: "Sounds only"
            case .silent: "Silent"
            }
        }
        var subtitle: String {
            switch self {
            case .voiceAndSounds: "Countdown, milestones and “Done”"
            case .soundsOnly: "Beeps and a tick per photo"
            case .silent: "No sounds, including the shutter where allowed"
            }
        }
        var symbol: String {
            switch self {
            case .voiceAndSounds: "speaker.wave.3"
            case .soundsOnly: "speaker.wave.1"
            case .silent: "speaker.slash"
            }
        }
    }

    var shootAudio: ShootAudio {
        get {
            if voiceGuidance { return .voiceAndSounds }   // voice without sounds reads as full audio here
            return countdownSounds ? .soundsOnly : .silent
        }
        set {
            voiceGuidance = newValue == .voiceAndSounds
            countdownSounds = newValue != .silent
        }
    }

    var cameraConfiguration: CameraConfiguration {
        CameraConfiguration(preferredCodec: photoCodec, resolutionTier: resolutionTier, mirrorFrontPhotos: mirrorFrontPhotos)
    }

    private enum Key {
        static let defaultCamera = "camera.defaultPosition"
        static let rememberLastLens = "camera.rememberLastLens"
        static let lastLensDisplayFactor = "camera.lastLensDisplayFactor"
        static let photoCodec = "camera.photoCodec"
        static let resolutionTier = "camera.resolutionTier"
        static let showGrid = "camera.showGrid"
        static let mirrorFrontPhotos = "camera.mirrorFrontPhotos"
        static let shootConfiguration = "shoot.configuration"
        static let countdownSounds = "shoot.countdownSounds"
        static let haptics = "shoot.haptics"
        static let onboarding = "onboarding.completed"
        static let reviewHint = "onboarding.reviewHintSeen"
        static let voiceGuidance = "shoot.voiceGuidance"
        static let firstShoot = "onboarding.firstShootDone"
        static let autoOpenSession = "gallery.autoOpenSessionAfterShoot"
        static let confirmDeletion = "gallery.confirmDeletion"
        static let intelligenceUI = "intelligence.uiEnabled"
        static let picksEnabled = "intelligence.picksEnabled"
        static let analyzeAutomatically = "intelligence.analyzeAutomatically"
        static let photoSearchEnabled = "intelligence.photoSearchEnabled"
    }
}
