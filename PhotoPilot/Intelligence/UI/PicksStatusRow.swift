import SwiftUI

/// One quiet line under the grid header: what the intelligence layer knows about this shoot.
/// Tapping it opens Picks when they are ready. Never a big "AI" button.
struct PicksStatusRow: View {
    @Environment(AppEnvironment.self) private var environment
    let session: Session

    private var progress: AnalysisProgress? { environment.intelligence.progress[session.id] }
    private var analysis: SessionAnalysis? { environment.intelligence.analysis(for: session.id) }

    var body: some View {
        Group {
            switch state {
            case .ready(let moments, let picks):
                NavigationLink(value: PicksRoute(sessionID: session.id)) {
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: "sparkles")
                        let failed = progress?.failed ?? 0
                        Text("\(moments) Moment\(moments == 1 ? "" : "s") · \(picks) Pick\(picks == 1 ? "" : "s")" + (failed > 0 ? " · \(failed) skipped" : ""))
                        Spacer()
                        Text("PhotoPilot Picks")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .frame(minHeight: Theme.touchTarget)
                    .contentShape(Rectangle())   // the Spacer must be tappable too
                }
                .buttonStyle(.pressable(scale: 0.98))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityIdentifier("picks.open")
            case .analyzing(let done, let total):
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.mini).tint(Theme.textSecondary)
                    Text(total > 0 ? "Analyzing · \(done) / \(total)" : "Analyzing…")
                        .contentTransition(.numericText())
                }
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("picks.analyzing")
            case .paused(let reason):
                Label(reason.title, systemImage: "pause.circle").foregroundStyle(Theme.textSecondary)
            case .failed(let message):
                HStack(spacing: Theme.Space.s) {
                    Label(message, systemImage: "exclamationmark.circle").foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Retry") { Task { await environment.intelligence.reanalyze(session.id) } }
                        .font(.subheadline.weight(.semibold))
                }
            case .notAnalyzed:
                Button {
                    Task { await environment.intelligence.analyzeNow(session.id) }
                } label: {
                    Label("Find Picks", systemImage: "sparkles")
                }
                .buttonStyle(.pressable(scale: 0.98))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityIdentifier("picks.analyze")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, Theme.Space.l)
        .animation(Theme.quick, value: progress)
    }

    private enum RowState: Equatable {
        case notAnalyzed, analyzing(Int, Int), paused(AnalysisPauseReason), ready(moments: Int, picks: Int), failed(String)
    }

    private var state: RowState {
        if let progress {
            switch progress.phase {
            case .ready: return .ready(moments: analysis?.moments.count ?? progress.momentCount, picks: analysis?.picks?.pickPhotoIDs.count ?? progress.pickCount)
            case .analyzing: return .analyzing(progress.analyzed, progress.total)
            case .paused(let reason): return .paused(reason)
            case .failed(let message): return .failed(message)
            case .notAnalyzed: break
            }
        }
        if let analysis, analysis.picksAreCurrent, analysis.visionCompleteCount == session.photoCount {
            return .ready(moments: analysis.moments.count, picks: analysis.picks?.pickPhotoIDs.count ?? 0)
        }
        return .notAnalyzed
    }
}
