import SwiftUI

/// Full-screen decision cards: swipe right = keep, left = mark for deletion, up = favorite.
/// Buttons mirror the gestures. Presented as a full-screen cover so iOS's content-wide
/// swipe-back gesture cannot steal the right swipe. Nothing is deleted until the user
/// confirms at the end.
struct PhotoReviewView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID

    @State private var review: ReviewSession
    @State private var dragOffset: CGSize = .zero
    @State private var exitDirection: CGSize = .zero
    @State private var confirmingDelete = false
    @State private var exportRequest: ExportRequest?
    /// Flag writes are chained so they reach the store in decision order.
    @State private var persistence: Task<Void, Never>?

    static let cardPixelSize = 1600
    private static let threshold: CGFloat = 90

    init(session: Session) {
        sessionID = session.id
        _review = State(initialValue: ReviewSession(photos: session.photos))
    }

    private var library: SessionLibrary { environment.library }
    private var session: Session? { library.session(sessionID) }

    private func photo(_ id: UUID) -> SessionPhoto? { session?.photo(id: id) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if review.isComplete {
                    completion
                } else {
                    cards
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    buttons
                        .padding(.bottom, 12)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: review.current, initial: true) { _, _ in prefetchUpcoming() }
        .sheet(item: $exportRequest) { request in
            if let session { ExportSheet(session: session, mode: request.mode) }
        }
        .confirmationDialog(
            "Delete \(review.deleteCount) photo\(review.deleteCount == 1 ? "" : "s")?",
            isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { Task { await deleteMarked() } }
        } message: {
            Text("Photos that were not exported will be gone for good.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("Close review")
            .accessibilityIdentifier("review.close")
            Spacer()
            Text(review.isComplete ? "Review complete" : "\(review.position) / \(review.total)")
                .font(.headline.monospacedDigit())
                .accessibilityIdentifier("review.progress")
            Spacer()
            Menu {
                if let id = review.current {
                    Button { exportRequest = ExportRequest(mode: .single(id)) } label: { Label("Export This Photo", systemImage: "square.and.arrow.up") }
                }
                Button { exportRequest = ExportRequest(mode: .favorites) } label: { Label("Export Favorites", systemImage: "heart") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("More")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: Cards

    private var cards: some View {
        ZStack {
            ForEach(Array(review.upcoming.enumerated().reversed()), id: \.element) { offset, id in
                if let photo = photo(id) {
                    ReviewCard(url: library.photoURL(photo, in: sessionID), photo: photo)
                        .scaleEffect(1 - CGFloat(offset + 1) * 0.04)
                        .offset(y: CGFloat(offset + 1) * 10)
                        .opacity(0.9)
                }
            }
            if let id = review.current, let photo = photo(id) {
                ReviewCard(url: library.photoURL(photo, in: sessionID), photo: photo)
                    .overlay { decisionOverlay }
                    .offset(dragOffset)
                    .rotationEffect(.degrees(Double(dragOffset.width / 20)))
                    .gesture(dragGesture)
                    .id(id)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.96).combined(with: .opacity),
                        removal: .offset(exitDirection).combined(with: .opacity)
                    ))
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("review.card")
                    .accessibilityLabel("Photo \(photo.sequence)")
                    .accessibilityHint("Swipe right to keep, left to mark for deletion, up to favorite")
            }
        }
        .animation(.spring(duration: 0.3), value: review.current)
    }

    @ViewBuilder
    private var decisionOverlay: some View {
        let horizontal = dragOffset.width
        let vertical = dragOffset.height
        if vertical < -Self.threshold / 2, abs(horizontal) < abs(vertical) {
            stamp("FAVORITE", color: .pink, opacity: min(1, -vertical / Self.threshold))
        } else if horizontal > Self.threshold / 2 {
            stamp("KEEP", color: .green, opacity: min(1, horizontal / Self.threshold))
        } else if horizontal < -Self.threshold / 2 {
            stamp("DELETE", color: .red, opacity: min(1, -horizontal / Self.threshold))
        }
    }

    private func stamp(_ text: String, color: Color, opacity: Double) -> some View {
        Text(text)
            .font(.system(size: 34, weight: .heavy, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(-12))
            .opacity(opacity)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in
                let t = value.translation
                if t.height < -Self.threshold, abs(t.width) < abs(t.height) {
                    decide(.favorite, exit: CGSize(width: 0, height: -900))
                } else if t.width > Self.threshold {
                    decide(.keep, exit: CGSize(width: 900, height: t.height))
                } else if t.width < -Self.threshold {
                    decide(.delete, exit: CGSize(width: -900, height: t.height))
                } else {
                    withAnimation(.spring(duration: 0.3)) { dragOffset = .zero }
                }
            }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 22) {
            reviewButton("trash", label: "Delete", color: .red, identifier: "review.delete") {
                decide(.delete, exit: CGSize(width: -900, height: 0))
            }
            reviewButton("arrow.uturn.backward", label: "Undo", color: .white, identifier: "review.undo", small: true) {
                undo()
            }
            .disabled(!review.canUndo)
            .opacity(review.canUndo ? 1 : 0.35)
            reviewButton("heart.fill", label: "Favorite", color: .pink, identifier: "review.favorite") {
                decide(.favorite, exit: CGSize(width: 0, height: -900))
            }
            reviewButton("checkmark", label: "Keep", color: .green, identifier: "review.keep") {
                decide(.keep, exit: CGSize(width: 900, height: 0))
            }
        }
        .padding(.top, 4)
    }

    private func reviewButton(_ symbol: String, label: String, color: Color, identifier: String, small: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: small ? 20 : 26, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: small ? 52 : 64, height: small ? 52 : 64)
                    .background(.white.opacity(0.12), in: Circle())
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: Completion

    private var completion: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
            Text("\(review.favoriteCount) favorite\(review.favoriteCount == 1 ? "" : "s") · \(review.keepCount) kept · \(review.deleteCount) to delete")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("review.summary")
            if review.deleteCount > 0 {
                Button("Delete \(review.deleteCount) photo\(review.deleteCount == 1 ? "" : "s")", role: .destructive) {
                    if environment.settings.confirmDeletion { confirmingDelete = true } else { Task { await deleteMarked() } }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .accessibilityIdentifier("review.deleteMarked")
            }
            if review.favoriteCount > 0 {
                Button("Export favorites to Photos") { exportRequest = ExportRequest(mode: .favorites) }
                    .buttonStyle(.borderedProminent)
                    .tint(.yellow)
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("review.exportFavorites")
            }
            HStack(spacing: 16) {
                Button("Undo last") { undo() }
                    .buttonStyle(.bordered)
                    .disabled(!review.canUndo)
                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("review.done")
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(24)
    }

    // MARK: Actions

    private func decide(_ decision: ReviewSession.Decision, exit: CGSize) {
        exitDirection = exit
        withAnimation(.spring(duration: 0.3)) {
            guard let id = review.decide(decision) else { return }
            dragOffset = .zero
            persist(id)
        }
    }

    private func undo() {
        exitDirection = .zero
        withAnimation(.spring(duration: 0.3)) {
            guard let id = review.undo() else { return }
            dragOffset = .zero
            persist(id)
        }
    }

    /// Writes the decision's favorite / marked flags so leaving mid-review keeps progress.
    /// Each write waits for the previous one, so an undo issued right after a decision
    /// lands after it rather than racing it.
    private func persist(_ id: UUID) {
        let flags = review.flags(for: id)
        let previous = persistence
        let library = library
        let sessionID = sessionID
        persistence = Task {
            await previous?.value
            guard let photo = library.session(sessionID)?.photo(id: id) else { return }
            if photo.isFavorite != flags.isFavorite {
                await library.setFavorite(flags.isFavorite, photoIDs: [id], in: sessionID)
            }
            if photo.isMarkedForDeletion != flags.isMarkedForDeletion {
                await library.setMarkedForDeletion(flags.isMarkedForDeletion, photoIDs: [id], in: sessionID)
            }
        }
    }

    private func deleteMarked() async {
        await persistence?.value
        await library.deleteMarkedPhotos(in: sessionID)
        if let session {
            review = ReviewSession(photos: session.photos)
        }
        dismiss()
    }

    private func prefetchUpcoming() {
        for id in review.upcoming {
            if let photo = photo(id) {
                environment.imageLoader.prefetch(library.photoURL(photo, in: sessionID), maxPixelSize: Self.cardPixelSize)
            }
        }
    }
}

struct ReviewCard: View {
    let url: URL
    let photo: SessionPhoto

    var body: some View {
        ZStack {
            Color(white: 0.1)
            LoadedImage(url: url, maxPixelSize: PhotoReviewView.cardPixelSize, contentMode: .fit)
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 6) {
                if photo.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                if photo.isMarkedForDeletion { Image(systemName: "trash.fill").foregroundStyle(.red) }
                if photo.isExported { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                if let lens = photo.lensLabel {
                    Text(lens).font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
            }
            .font(.footnote)
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }
}

struct ExportRequest: Identifiable {
    let id = UUID()
    let mode: ExportMode
}
