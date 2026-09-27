import SwiftUI
import UIKit

/// Runs an export and shows progress / outcome. Presented for every export entry point so
/// the user always sees success, partial failure, or a denied-access explanation.
struct ExportSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    let mode: ExportMode

    @State private var service: PhotoExportService?
    @State private var includeExported = false

    init(session: Session, mode: ExportMode) {
        sessionID = session.id
        self.mode = mode
    }

    /// Read fresh on every export so a retry sees the identifiers persisted by earlier batches.
    private var currentSession: Session? { environment.library.session(sessionID) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let service {
                    content(service)
                } else {
                    ProgressView()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Export to Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isRunning ? "Cancel" : "Close") { dismiss() }
                        .disabled(isRunning)
                        .accessibilityIdentifier("export.close")
                }
            }
        }
        .interactiveDismissDisabled(isRunning)
        .task {
            let service = PhotoExportService(library: environment.library)
            self.service = service
            await run(service)
        }
    }

    private func run(_ service: PhotoExportService) async {
        guard let session = currentSession else { dismiss(); return }
        await service.export(session: session, mode: mode, includeExported: includeExported)
    }

    private var isRunning: Bool {
        switch service?.phase {
        case .requestingAccess, .exporting: true
        default: false
        }
    }

    @ViewBuilder
    private func content(_ service: PhotoExportService) -> some View {
        switch service.phase {
        case .idle, .requestingAccess:
            ProgressView("Preparing…")
        case .exporting(let done, let total):
            ProgressView(value: Double(done), total: Double(total)) {
                Text("Exporting \(mode.title)")
            } currentValueLabel: {
                Text("\(done) of \(total)")
            }
            .progressViewStyle(.linear)
        case .finished(let result):
            finished(result, service)
        case .denied:
            ContentUnavailableView {
                Label("Photos access is off", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text("PhotoPilot needs permission to add photos to your library. Your photos are still safe in this app.")
            } actions: {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url).buttonStyle(.borderedProminent)
                }
            }
        case .nothingToExport(let skipped):
            ContentUnavailableView {
                Label(skipped > 0 ? "Already in Photos" : "Nothing to export", systemImage: "checkmark.circle")
            } description: {
                Text(skipped > 0 ? "\(skipped) photo\(skipped == 1 ? " is" : "s are") already in your library." : "There are no photos matching this export.")
            } actions: {
                if skipped > 0 {
                    Button("Export again") {
                        includeExported = true
                        Task { await run(service) }
                    }
                }
            }
        }
    }

    private func finished(_ result: PhotoExportService.Result, _ service: PhotoExportService) -> some View {
        VStack(spacing: 14) {
            Image(systemName: result.isPartial ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(result.isPartial ? .orange : .green)
            Text(result.isPartial ? "\(result.exported) of \(result.requested) exported" : "\(result.exported) photo\(result.exported == 1 ? "" : "s") added to Photos")
                .font(.headline)
                .accessibilityIdentifier("export.result")
            if let message = result.failureMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Retry") { Task { await run(service) } }
                    .buttonStyle(.borderedProminent)
            }
            if result.skippedExported > 0 {
                Text("\(result.skippedExported) already in Photos · skipped")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Export those again too") {
                    includeExported = true
                    Task { await run(service) }
                }
                .font(.footnote)
            }
            Button("Done") { dismiss() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("export.done")
        }
    }
}
