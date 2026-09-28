import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What the device can do right now. Refreshed on launch and whenever the app becomes active.
/// Mirrors Apple's `SystemLanguageModel.Availability` rather than inventing states.
@Observable
final class IntelligenceAvailability {
    enum LanguageModel: Equatable, Sendable {
        case available
        case deviceNotEligible
        case appleIntelligenceNotEnabled
        case modelNotReady
        case unsupportedOS
        case unknown

        var isAvailable: Bool { self == .available }
    }

    private(set) var languageModel: LanguageModel = .unknown
    /// The model accepts images in prompts (iOS 27 capability).
    private(set) var imageUnderstanding = false
    private(set) var modelProfile = "none"

    /// Injected for tests; the default probes the system.
    var probe: @Sendable () async -> (LanguageModel, Bool, String) = IntelligenceAvailability.systemProbe

    func refresh() async {
        let (model, images, profile) = await probe()
        languageModel = model
        imageUnderstanding = images
        modelProfile = profile
    }

    /// Neutral wording for Settings; never nags the user to enable anything.
    var searchCapabilityDescription: String {
        switch (languageModel, imageUnderstanding) {
        case (.available, true):
            "Search understands session names, dates, favorites, lenses, scenes and poses."
        case (.available, false):
            "Search understands session names, dates, favorites, lenses and scenes."
        default:
            "Search understands session names, dates, favorites, lenses and scenes."
        }
    }

    static let systemProbe: @Sendable () async -> (LanguageModel, Bool, String) = {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            let model = SystemLanguageModel.default
            let availability: LanguageModel
            switch model.availability {
            case .available: availability = .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: availability = .deviceNotEligible
                case .appleIntelligenceNotEnabled: availability = .appleIntelligenceNotEnabled
                case .modelNotReady: availability = .modelNotReady
                @unknown default: availability = .unknown
                }
            }
            var images = false
            var profile = "system-language-model"
            if #available(iOS 27, *) {
                images = availability == .available && model.capabilities.contains(.vision)
                profile = model.variant.displayName
            }
            let os = ProcessInfo.processInfo.operatingSystemVersion
            return (availability, images, "\(profile) / iOS \(os.majorVersion).\(os.minorVersion)")
        }
        #endif
        return (.unsupportedOS, false, "none")
    }
}
