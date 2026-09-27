import SwiftUI

/// Camera is the default launch tab: the app must be ready to shoot within seconds.
struct RootTabView: View {
    enum Section: Hashable { case camera, sessions, settings }

    @Environment(AppEnvironment.self) private var environment
    @State private var selection: Section = .camera

    var body: some View {
        TabView(selection: $selection) {
            Tab("Camera", systemImage: "camera", value: Section.camera) {
                CameraView(camera: environment.camera)
            }
            Tab("Sessions", systemImage: "photo.stack", value: Section.sessions) {
                Text("Sessions")
            }
            Tab("Settings", systemImage: "gearshape", value: Section.settings) {
                Text("Settings")
            }
        }
    }
}
