import SwiftUI

/// Camera is the default launch tab: the app must be ready to shoot within seconds.
struct RootTabView: View {
    enum Section: Hashable { case camera, sessions, settings }

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var environment = environment
        @Bindable var settings = environment.settings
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
        .fullScreenCover(isPresented: Binding(get: { !settings.hasCompletedOnboarding }, set: { if !$0 { settings.hasCompletedOnboarding = true } })) {
            OnboardingView { settings.hasCompletedOnboarding = true }
        }
    }
}
