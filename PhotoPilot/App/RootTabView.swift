import SwiftUI

/// Camera is the default launch tab: the app must be ready to shoot within seconds.
struct RootTabView: View {
    enum Section: Hashable { case camera, sessions, settings }

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var environment = environment
        TabView(selection: $environment.selectedTab) {
            Tab("Camera", systemImage: "camera", value: Section.camera) {
                CameraView(camera: environment.camera)
            }
            Tab("Sessions", systemImage: "photo.stack", value: Section.sessions) {
                SessionListView()
            }
            Tab("Settings", systemImage: "gearshape", value: Section.settings) {
                SettingsView()
            }
        }
    }
}
