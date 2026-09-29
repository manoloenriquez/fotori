import SwiftUI
import UIKit

@main
struct PhotoPilotApp: App {
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .preferredColorScheme(.dark)
                .tint(Theme.brandAccent)
                .task {
                    // Beta features are switched on from TestFlight's Settings › Beta; an App
                    // Store install over a TestFlight one keeps its defaults, so reset them.
                    if await DistributionChannel.current() == .appStore {
                        environment.settings.intelligenceUIEnabled = false
                        environment.settings.analyzeAutomatically = false
                    }
                    await environment.library.load()
                    // An install that predates the onboarding flag but already has shoots is
                    // an existing user: don't greet them with the introduction.
                    let settings = environment.settings
                    if !settings.hasCompletedOnboarding,
                       FirstRun.isExistingUser(hasCompletedOnboarding: false, sessionCount: environment.library.sessions.count) {
                        settings.hasCompletedOnboarding = true
                    }
                    await environment.intelligence.start()
                }
                .onChange(of: environment.shoot.state.isActive) { _, _ in
                    Task { await environment.intelligence.pushConditions() }
                }
                .onChange(of: scenePhase) { _, phase in
                    // `.inactive` is deliberately ignored: a notification banner or Control
                    // Center must not stop the camera or a running shoot.
                    switch phase {
                    case .active:
                        Task { await environment.camera.activate() }
                    case .background:
                        enterBackground()
                    default:
                        break
                    }
                }
        }
    }

    /// Ends a running shoot and lets its pending saves finish under a background task.
    private func enterBackground() {
        let taskID = UIApplication.shared.beginBackgroundTask(withName: "finish-shoot", expirationHandler: nil)
        environment.shoot.stop(reason: .backgrounded)
        Task {
            await environment.camera.suspend()
            await environment.shoot.waitUntilFinished()
            if taskID != .invalid { UIApplication.shared.endBackgroundTask(taskID) }
        }
    }
}
