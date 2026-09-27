import SwiftUI

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var storageUsed: Int64?
    @State private var confirmingDeleteAll = false

    var body: some View {
        @Bindable var settings = environment.settings
        NavigationStack {
            Form {
                Section("Camera") {
                    Picker("Default camera", selection: $settings.defaultCamera) {
                        Text("Back").tag(CameraPosition.back)
                        Text("Front").tag(CameraPosition.front)
                    }
                    Toggle("Remember last lens", isOn: $settings.rememberLastLens)
                    Picker("Photo format", selection: $settings.photoCodec) {
                        ForEach(PhotoCodec.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Resolution", selection: $settings.resolutionTier) {
                        Text("Standard (≈12 MP, fastest)").tag(ResolutionTier.standard)
                        Text("High (≈24 MP where supported)").tag(ResolutionTier.high)
                        Text("Maximum (slowest)").tag(ResolutionTier.maximum)
                    }
                    Toggle("Grid", isOn: $settings.showGrid)
                    Toggle("Mirror front camera photos", isOn: $settings.mirrorFrontPhotos)
                }
                Section {
                    LabeledContent("Start delay", value: settings.shootConfiguration.startDelay == .zero ? "Off" : settings.shootConfiguration.startDelay.shortLabel)
                    LabeledContent("Interval", value: settings.shootConfiguration.interval == .zero ? "Fastest" : settings.shootConfiguration.interval.shortLabel)
                    LabeledContent("Shots", value: settings.shootConfiguration.shotCount.map(String.init) ?? "Unlimited")
                    Toggle("Countdown sounds", isOn: $settings.countdownSounds)
                    Toggle("Haptics", isOn: $settings.haptics)
                } header: {
                    Text("Shoot")
                } footer: {
                    Text("Delay, interval and shots are set on the Camera tab and remembered for the next shoot.")
                }
                Section("Gallery") {
                    Toggle("Open session after shoot", isOn: $settings.autoOpenSessionAfterShoot)
                    Toggle("Confirm before deleting photos", isOn: $settings.confirmDeletion)
                }
                Section("Storage") {
                    LabeledContent("Storage used", value: storageUsed.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                    NavigationLink("Manage sessions") { StorageSessionsView() }
                    Button("Delete All Sessions", role: .destructive) { confirmingDeleteAll = true }
                        .disabled(environment.library.sessions.isEmpty)
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Privacy", value: "On-device only")
                    Text("Photos stay on this phone until you export them. Nothing is uploaded and there is no account.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundPrimary)
            .navigationTitle("Settings")
            .task(id: environment.library.sessions.count) { storageUsed = await environment.library.storageUsed() }
            .onChange(of: settings.cameraConfiguration) { _, configuration in
                Task { await environment.camera.apply(configuration: configuration) }
            }
            .confirmationDialog("Delete all \(environment.library.sessions.count) sessions?", isPresented: $confirmingDeleteAll, titleVisibility: .visible) {
                Button("Delete All Sessions", role: .destructive) {
                    let ids = environment.library.sessions.map(\.id)
                    Task { for id in ids { await environment.library.delete(id) } }
                }
            } message: {
                Text("Photos that were not exported will be gone for good.")
            }
        }
    }
}

/// Sessions sorted by size so the biggest are easy to remove.
struct StorageSessionsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sizes: [UUID: Int64] = [:]

    var body: some View {
        List {
            ForEach(environment.library.sessions.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }) { session in
                HStack {
                    VStack(alignment: .leading) {
                        Text(session.title)
                        Text("\(session.photoCount) photos · \(session.createdAt.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(sizes[session.id].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        Task { await environment.library.delete(session.id) }
                    } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.backgroundPrimary)
        .navigationTitle("Manage Shoots")
        .task(id: environment.library.sessions.count) {
            for session in environment.library.sessions {
                sizes[session.id] = await environment.library.storageUsed(for: session.id)
            }
        }
    }
}
