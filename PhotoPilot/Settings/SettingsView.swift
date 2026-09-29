import SwiftUI

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var storageUsed: Int64?
    @State private var confirmingDeleteAll = false
    @State private var channel: DistributionChannel = .appStore
    @State private var replayingIntro = false
    #if DEBUG
    @State private var evalRunning = false
    @State private var evalReport: String?

    /// Debug only: runs the model evaluation over `Documents/IntelligenceEval` (see
    /// `IntelligenceEval` for the folder layout; copy it in with Finder / Files).
    private func runEvaluation() {
        guard let client = PhotoIntelligence.systemClient() else { evalReport = "No language model on this OS."; return }
        evalRunning = true
        let root = URL.documentsDirectory.appending(path: "IntelligenceEval", directoryHint: .isDirectory)
        let documents = environment.intelligence.search.documents
        Task {
            let eval = IntelligenceEval(client: client)
            let picks = await eval.evaluatePicks(root: root)
            let search = await eval.evaluateSearch(root: root, documents: documents, useModel: environment.intelligence.availability.languageModel.isAvailable)
            evalReport = "Picks: \(picks)\nSearch: \(search)\nFolder: \(root.path(percentEncoded: false))"
            evalRunning = false
        }
    }
    #endif

    private var modelStatus: String {
        let availability = environment.intelligence.availability
        switch availability.languageModel {
        case .available: return availability.imageUnderstanding ? "Available, images" : "Available, text"
        case .deviceNotEligible: return "Device not eligible"
        case .appleIntelligenceNotEnabled: return "Apple Intelligence off"
        case .modelNotReady: return "Model not ready"
        case .unsupportedOS: return "Needs iOS 26"
        case .unknown: return "Unknown"
        }
    }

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
                    Toggle("Voice guidance", isOn: $settings.voiceGuidance)
                    Toggle("Shoot sounds", isOn: $settings.countdownSounds)
                } header: {
                    Text("Shoot feedback")
                } footer: {
                    Text("So you can follow the shoot from a distance: a spoken countdown, “Halfway”, “Five left” and “Done”, plus countdown beeps and a soft tick for each photo. They play even when your iPhone is on silent. With both off, Fotori also silences the camera shutter where the law allows. You can also switch these from the speaker button on the Camera tab.")
                }
                Section("General") {
                    Toggle("Haptics", isOn: $settings.haptics)
                }
                if settings.intelligenceUIEnabled {
                    Section {
                        Toggle("Fotori Picks", isOn: $settings.picksEnabled)
                        Toggle("Analyze new shoots automatically", isOn: $settings.analyzeAutomatically)
                        Toggle("Photo Search", isOn: $settings.photoSearchEnabled)
                        Button("Reanalyze Library") { Task { await environment.intelligence.reanalyzeLibrary() } }
                            .disabled(environment.library.sessions.isEmpty)
                    } header: {
                        Text("Photo Intelligence")
                    } footer: {
                        Text("Photo Intelligence runs on this iPhone using Apple's on-device frameworks. Your photos and their descriptions never leave the device. " + environment.intelligence.availability.searchCapabilityDescription)
                    }
                }
                if channel == .testFlight {
                    Section {
                        Toggle("Fotori Picks & Search", isOn: $settings.intelligenceUIEnabled)
                            .onChange(of: settings.intelligenceUIEnabled) { _, on in
                                // Beta on = analyse shoots as they finish; off = stop starting new work.
                                settings.analyzeAutomatically = on
                                if on { Task { await environment.intelligence.start() } }
                            }
                    } header: {
                        Text("Beta")
                    } footer: {
                        Text("Early features for TestFlight testers. Photo Intelligence analyzes your shoots on this iPhone after they finish; nothing leaves the device. Tell us what Picks got right and wrong.")
                    }
                }
                #if DEBUG
                Section {
                    Toggle("Photo Intelligence UI", isOn: $settings.intelligenceUIEnabled)
                    LabeledContent("Language model", value: modelStatus)
                    Button(evalRunning ? "Running evaluation…" : "Run intelligence evaluation") { runEvaluation() }
                        .disabled(evalRunning)
                    if let evalReport {
                        Text(evalReport).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Debug builds only. Picks and Search stay hidden in release builds until the camera loop is signed off on a device (docs/DEVICE_TESTING.md).")
                }
                #endif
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
                    Button {
                        replayingIntro = true
                    } label: {
                        Label { Text(OnboardingCopy.replayRow) } icon: { Image(systemName: "play.circle") }
                    }
                    .accessibilityIdentifier("settings.howItWorks")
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
            .task { channel = await DistributionChannel.current() }
            .fullScreenCover(isPresented: $replayingIntro) {
                OnboardingView(mode: .replay) { _ in replayingIntro = false }
            }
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
