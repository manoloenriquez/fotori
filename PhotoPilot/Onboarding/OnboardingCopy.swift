import Foundation

/// Every onboarding and coaching string, keyed for `Localizable.xcstrings`. Views never
/// hard-code this copy. Keep it short: one title and one line per step.
nonisolated enum OnboardingCopy {
    // Pages
    static let setTitle = LocalizedStringResource("onboarding.set.title", defaultValue: "Set your shoot", comment: "Onboarding page 1 title")
    static let setBody = LocalizedStringResource("onboarding.set.body", defaultValue: "Pick a delay to get into position, how often to shoot, and how many shots.", comment: "Onboarding page 1 line")
    static let setStage = LocalizedStringResource("onboarding.set.stage", defaultValue: "The shoot controls: delay 10 seconds, interval 1 second, 25 shots, then the Start button.", comment: "VoiceOver description of the page 1 animation")

    static let shootTitle = LocalizedStringResource("onboarding.shoot.title", defaultValue: "Fotori takes the photos", comment: "Onboarding page 2 title")
    static let shootBody = LocalizedStringResource("onboarding.shoot.body", defaultValue: "Set your phone down and pose. Fotori counts you in and keeps shooting.", comment: "Onboarding page 2 line")
    static let shootStage = LocalizedStringResource("onboarding.shoot.stage", defaultValue: "A countdown from 3, then Fotori takes photo after photo on its own: 1 of 25, 2 of 25, 3 of 25.", comment: "VoiceOver description of the page 2 animation")

    static let pickTitle = LocalizedStringResource("onboarding.pick.title", defaultValue: "Keep the best", comment: "Onboarding page 3 title")
    static let pickBody = LocalizedStringResource("onboarding.pick.body", defaultValue: "Swipe through your shoot. Favorites are the ones you export to Photos.", comment: "Onboarding page 3 line")
    static let pickStage = LocalizedStringResource("onboarding.pick.stage", defaultValue: "Photos being reviewed: swipe right to keep, left to reject, up to favorite.", comment: "VoiceOver description of the page 3 animation")

    // Buttons
    static let next = LocalizedStringResource("onboarding.next", defaultValue: "Continue", comment: "Onboarding: next page")
    static let finish = LocalizedStringResource("onboarding.finish", defaultValue: "Open Camera", comment: "Onboarding: last page, first run")
    static let done = LocalizedStringResource("onboarding.done", defaultValue: "Done", comment: "Onboarding replayed from Settings: last page")
    static let skip = LocalizedStringResource("onboarding.skip", defaultValue: "Skip", comment: "Onboarding: skip the introduction")
    static let close = LocalizedStringResource("onboarding.close", defaultValue: "Close", comment: "Onboarding replayed from Settings: close")
    static func pageLabel(_ page: Int, of total: Int) -> LocalizedStringResource {
        LocalizedStringResource("onboarding.page", defaultValue: "Step \(page) of \(total)", comment: "VoiceOver page indicator")
    }

    // Demo labels (mirror the camera's own labels)
    static let delay = LocalizedStringResource("onboarding.demo.delay", defaultValue: "Delay", comment: "Demo control label, same as the camera's")
    static let interval = LocalizedStringResource("onboarding.demo.interval", defaultValue: "Interval", comment: "Demo control label, same as the camera's")
    static let shots = LocalizedStringResource("onboarding.demo.shots", defaultValue: "Shots", comment: "Demo control label, same as the camera's")
    static let start = LocalizedStringResource("onboarding.demo.start", defaultValue: "Start", comment: "Demo Start button")

    // Settings
    static let replayRow = LocalizedStringResource("settings.howItWorks", defaultValue: "How Fotori Works", comment: "Settings row that replays the introduction")

    // Review hint
    static let hintReject = LocalizedStringResource("reviewHint.reject", defaultValue: "Reject", comment: "Review hint: swipe left")
    static let hintKeep = LocalizedStringResource("reviewHint.keep", defaultValue: "Keep", comment: "Review hint: swipe right")
    static let hintFavorite = LocalizedStringResource("reviewHint.favorite", defaultValue: "Favorite", comment: "Review hint: swipe up")
    static let hintLine = LocalizedStringResource("reviewHint.line", defaultValue: "Swipe or tap. Favorites are the ones you export.", comment: "Review hint explanation")
    static let hintDismiss = LocalizedStringResource("reviewHint.dismiss", defaultValue: "Got it", comment: "Dismiss the review hint")
    static let hintAccessibility = LocalizedStringResource("reviewHint.accessibility", defaultValue: "Swipe right or tap Keep to keep a photo, swipe left or tap Reject to reject it, swipe up or tap Favorite to favorite it. Favorites are the ones you export.", comment: "VoiceOver version of the review hint")
}
