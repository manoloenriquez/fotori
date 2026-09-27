import SwiftUI

@main
struct PhotoPilotApp: App {
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(environment)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    // `.inactive` is deliberately ignored: a notification banner or Control
                    // Center must not stop the camera or a running shoot.
                    switch phase {
                    case .active: Task { await environment.camera.activate() }
                    case .background: Task { await environment.camera.suspend() }
                    default: break
                    }
                }
        }
    }
}
