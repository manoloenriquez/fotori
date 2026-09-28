import SwiftUI

/// "12 recommended from 183 photos": one strong frame per Moment, favorites underneath.
/// The photograph dominates; reasoning is one secondary line on the Moment screen.
struct PicksView: View {
    @Environment(AppEnvironment.self) private var environment
    let sessionID: UUID

    @State private var exportRequest: ExportRequest?

    private var session: Session? { environment.library.session(sessionID) }
    private var analysis: SessionAnalysis? { environment.intelligence.analysis(for: sessionID) }

    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        Group {
            if let session, let analysis, let picks = analysis.picks {
                content(session, analysis, picks)
            } else {
                EmptyState(symbol: "sparkles", title: "No Picks yet", message: "PhotoPilot is still looking through this shoot.")
            }
        }
        .background(Theme.backgroundPrimary)
        .navigationTitle("PhotoPilot Picks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let picks = analysis?.picks, !picks.pickPhotoIDs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { exportRequest = ExportRequest(mode: .selected(Set(picks.pickPhotoIDs))) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Export Picks")
                    .accessibilityIdentifier("picks.export")
                }
            }
        }
        .sheet(item: $exportRequest) { request in
            if let session { ExportSheet(session: session, mode: request.mode) }
        }
        .task { await environment.intelligence.loadAnalysis(for: sessionID) }
    }

    private func content(_ session: Session, _ analysis: SessionAnalysis, _ picks: SessionPicks) -> some View {
        let photosByID = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, $0) })
        let momentPicks = analysis.moments.compactMap { moment -> (Moment, SessionPhoto)? in
            let chosen = moment.photoIDs.first { analysis.userChosenPhotoIDs.contains($0) } ?? moment.recommended
            guard let id = chosen, let photo = photosByID[id], !photo.isMarkedForDeletion else { return nil }
            return (moment, photo)
        }
        let favorites = session.photos.filter { $0.isFavorite && !$0.isMarkedForDeletion }
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Text("\(picks.pickPhotoIDs.count) recommended from \(session.photoCount) photos")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.l)
                    .accessibilityIdentifier("picks.header")
                if momentPicks.isEmpty {
                    EmptyState(symbol: "photo", title: "Nothing to recommend", message: "Every photo in this shoot was rejected or too soft to pick.")
                } else {
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(momentPicks, id: \.0.id) { moment, photo in
                            NavigationLink(value: MomentRoute(sessionID: sessionID, momentID: moment.id)) {
                                pickCell(photo, session: session, count: moment.count)
                            }
                            .buttonStyle(.pressable(scale: 0.98))
                            .accessibilityIdentifier("picks.cell")
                        }
                    }
                }
                let extraFavorites = favorites.filter { fav in !momentPicks.contains { $0.1.id == fav.id } }
                if !extraFavorites.isEmpty {
                    Text("Favorites")
                        .font(.headline)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, Theme.Space.l)
                        .padding(.top, Theme.Space.s)
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(extraFavorites) { photo in
                            if let moment = analysis.moment(containing: photo.id) {
                                NavigationLink(value: MomentRoute(sessionID: sessionID, momentID: moment.id)) {
                                    pickCell(photo, session: session, count: nil)
                                }
                                .buttonStyle(.pressable(scale: 0.98))
                            } else {
                                pickCell(photo, session: session, count: nil)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, Theme.Space.s)
        }
    }

    private func pickCell(_ photo: SessionPhoto, session: Session, count: Int?) -> some View {
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                LoadedImage(url: environment.library.thumbnailURL(photo, in: session.id), maxPixelSize: ImageLoader.thumbnailPixelSize)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if photo.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.favorite) }
                    if let count, count > 1 {
                        Text("+\(count - 1)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .font(.caption2)
                .foregroundStyle(Theme.textPrimary)
                .padding(6)
            }
            .accessibilityLabel("Pick \(photo.sequence)" + (count.map { ", \($0) similar" } ?? ""))
    }
}
