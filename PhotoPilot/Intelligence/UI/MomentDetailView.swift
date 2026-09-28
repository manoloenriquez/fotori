import SwiftUI

/// One Moment: the recommended frame large, one line of why, the alternatives underneath,
/// and the four things you can do about it. The user stays in control; nothing is deleted.
struct MomentDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    let momentID: UUID

    @State private var shownPhotoID: UUID?
    @State private var showingAll = false

    private var session: Session? { environment.library.session(sessionID) }
    private var analysis: SessionAnalysis? { environment.intelligence.analysis(for: sessionID) }
    private var moment: Moment? { analysis?.moments.first { $0.id == momentID } }

    var body: some View {
        Group {
            if let session, let analysis, let moment {
                content(session, analysis, moment)
            } else {
                EmptyState(symbol: "sparkles", title: "Moment updated", message: "This Moment changed while you were looking at it.")
            }
        }
        .background(Theme.backgroundPrimary)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.backgroundPrimary, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)   // like the Photos viewer: the photograph gets the screen
    }

    private func content(_ session: Session, _ analysis: SessionAnalysis, _ moment: Moment) -> some View {
        let photosByID = Dictionary(uniqueKeysWithValues: session.photos.map { ($0.id, $0) })
        let chosenID = moment.photoIDs.first { analysis.userChosenPhotoIDs.contains($0) }
        let recommendedID = chosenID ?? moment.recommended ?? moment.representativePhotoID
        let currentID = shownPhotoID ?? recommendedID
        let current = photosByID[currentID] ?? photosByID[recommendedID]
        let ordered = moment.recommendedPhotoIDs + moment.photoIDs.filter { !moment.recommendedPhotoIDs.contains($0) }
        let alternatives = ordered.compactMap { photosByID[$0] }
        let visibleAlternatives = showingAll ? alternatives : Array(alternatives.prefix(6))

        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if let current {
                    Color.clear
                        .aspectRatio(CGFloat(max(1, current.pixelWidth)) / CGFloat(max(1, current.pixelHeight)), contentMode: .fit)
                        .overlay {
                            LoadedImage(url: environment.library.photoURL(current, in: session.id), maxPixelSize: 1600, contentMode: .fit)
                        }
                        .frame(maxWidth: .infinity, maxHeight: 420)
                        .accessibilityIdentifier("moment.photo")
                        .accessibilityLabel("Photo \(current.sequence)")
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    HStack(spacing: Theme.Space.s) {
                        Text(currentID == chosenID ? "Your pick" : currentID == moment.recommended ? "Recommended" : "Alternative")
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        if let current, current.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.favorite).font(.subheadline) }
                        if let current, current.isMarkedForDeletion { Text("Rejected").font(.subheadline).foregroundStyle(Theme.destructive) }
                    }
                    if let reasons = moment.reasonsByPhotoID[currentID], !reasons.isEmpty {
                        Text(reasons.prefix(2).map(\.title).joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                            .accessibilityIdentifier("moment.reason")
                    }
                }
                .padding(.horizontal, Theme.Space.l)

                if alternatives.count > 1 {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        Text("Alternatives · \(moment.count) in this Moment")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, Theme.Space.l)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 3) {
                                ForEach(visibleAlternatives) { photo in
                                    Button { withAnimation(Theme.quick) { shownPhotoID = photo.id } } label: {
                                        Color.clear
                                            .frame(width: 84, height: 112)
                                            .overlay { LoadedImage(url: environment.library.thumbnailURL(photo, in: session.id), maxPixelSize: ImageLoader.thumbnailPixelSize) }
                                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                                            .overlay {
                                                if photo.id == currentID {
                                                    RoundedRectangle(cornerRadius: Theme.Radius.small).strokeBorder(Theme.brandAccent, lineWidth: 2)
                                                }
                                            }
                                            .opacity(photo.isMarkedForDeletion ? 0.4 : 1)
                                    }
                                    .buttonStyle(.pressable(scale: 0.95))
                                    .accessibilityLabel("Alternative \(photo.sequence)")
                                    .accessibilityIdentifier("moment.alternative")
                                }
                                if !showingAll, alternatives.count > visibleAlternatives.count {
                                    Button { withAnimation(Theme.quick) { showingAll = true } } label: {
                                        Text("+\(alternatives.count - visibleAlternatives.count)")
                                            .font(.headline)
                                            .foregroundStyle(Theme.textPrimary)
                                            .frame(width: 84, height: 112)
                                            .background(Theme.controlBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                                    }
                                    .buttonStyle(.pressable(scale: 0.95))
                                    .accessibilityLabel("Show all \(alternatives.count)")
                                }
                            }
                            .padding(.horizontal, Theme.Space.l)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Space.l)
        }
        .safeAreaInset(edge: .bottom) {
            if let current { actions(current, session: session, moment: moment, isChosen: current.id == chosenID) }
        }
    }

    private func actions(_ photo: SessionPhoto, session: Session, moment: Moment, isChosen: Bool) -> some View {
        BottomActionBar {
            HStack(spacing: Theme.Space.s) {
                actionButton(photo.isFavorite ? "heart.fill" : "heart", "Favorite", tint: photo.isFavorite ? Theme.favorite : Theme.textPrimary, identifier: "moment.favorite") {
                    Haptics.decision()
                    Task {
                        await environment.library.setReviewDecision(ReviewFlags(isFavorite: !photo.isFavorite, isMarkedForDeletion: false, isReviewed: true), photoID: photo.id, in: session.id)
                    }
                }
                actionButton(photo.isMarkedForDeletion ? "xmark.circle.fill" : "xmark.circle", "Reject", tint: photo.isMarkedForDeletion ? Theme.destructive : Theme.textPrimary, identifier: "moment.reject") {
                    Haptics.decision()
                    Task {
                        await environment.library.setReviewDecision(ReviewFlags(isFavorite: false, isMarkedForDeletion: !photo.isMarkedForDeletion, isReviewed: true), photoID: photo.id, in: session.id)
                    }
                }
                actionButton(isChosen ? "checkmark.circle.fill" : "checkmark.circle", isChosen ? "Chosen" : "Choose", tint: isChosen ? Theme.brandAccent : Theme.textPrimary, identifier: "moment.choose") {
                    guard !isChosen else { return }
                    Haptics.selection()
                    Task { await environment.intelligence.choose(photo.id, in: session.id) }
                }
                .disabled(photo.isMarkedForDeletion)
                actionButton("square.grid.2x2", "In shoot", tint: Theme.textPrimary, identifier: "moment.viewAll") {
                    environment.sessionToOpen = session.id
                }
            }
        }
    }

    private func actionButton(_ symbol: String, _ title: String, tint: Color, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.semibold))
                Text(title).font(.caption2.weight(.medium))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: Theme.touchTarget)
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityIdentifier(identifier)
    }
}
