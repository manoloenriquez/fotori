import SwiftUI

/// Full-screen, edge-to-edge decision review: the photo fills the width; chrome floats
/// on translucent material over it. Swipe right = keep, left = mark for deletion,
/// up = favorite; buttons mirror the gestures. The card tracks the finger 1:1, the
/// decision is made from where a flick would land (momentum projection), and the card
/// leaves along the finger's trajectory. Presented as a full-screen cover so the
/// system's content-wide swipe-back cannot steal the right swipe. Nothing is deleted
/// until the user confirms at the end.
struct PhotoReviewView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sessionID: UUID

    @State private var review: ReviewSession
    @State private var dragOffset: CGSize = .zero
    @State private var exitDirection: CGSize = .zero
    @State private var undoCount = 0
    @State private var confirmingDelete = false
    @State private var exportRequest: ExportRequest?
    /// Flag writes are chained so they reach the store in decision order.
    @State private var persistence: Task<Void, Never>?

    static let cardPixelSize = 1800
    /// Commit distance as a fraction of the screen width; a fast flick commits sooner.
    private static let commitFraction: CGFloat = 0.28

    init(session: Session) {
        sessionID = session.id
        _review = State(initialValue: ReviewSession(photos: session.photos))
    }

    private var library: SessionLibrary { environment.library }
    private var session: Session? { library.session(sessionID) }

    private func photo(_ id: UUID) -> SessionPhoto? { session?.photo(id: id) }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Theme.chrome.ignoresSafeArea()
                if review.isComplete {
                    completion
                } else {
                    cards(in: proxy.size)
                }
            }
            .overlay(alignment: .top) { header }
            .overlay(alignment: .bottom) { if !review.isComplete { buttons } }
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light), trigger: review.decidedCount)
        .sensoryFeedback(.selection, trigger: undoCount)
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

    // MARK: Floating header

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            .background(.ultraThinMaterial, in: Circle())
            .buttonStyle(.pressable)
            .accessibilityLabel("Close review")
            .accessibilityIdentifier("review.close")
            Spacer()
            Text(review.isComplete ? "Review complete" : "\(review.position) / \(review.total)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : Theme.settle, value: review.position)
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
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("More")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: Photo stack

    private func cards(in size: CGSize) -> some View {
        ZStack {
            ForEach(Array(review.upcoming.enumerated().reversed()), id: \.element) { offset, id in
                if let photo = photo(id) {
                    ReviewPhoto(url: library.photoURL(photo, in: sessionID), photo: photo)
                        .scaleEffect(1 - CGFloat(offset + 1) * 0.03)
                        .opacity(0.6)
                }
            }
            if let id = review.current, let photo = photo(id) {
                ReviewPhoto(url: library.photoURL(photo, in: sessionID), photo: photo)
                    .overlay { decisionStamp(width: size.width) }
                    .offset(dragOffset)
                    .rotationEffect(reduceMotion ? .zero : .degrees(Double(dragOffset.width / size.width) * 8))
                    .gesture(dragGesture(width: size.width))
                    .id(id)
                    .transition(reduceMotion
                        ? .opacity
                        : .asymmetric(insertion: .scale(scale: 0.97).combined(with: .opacity),
                                      removal: .offset(exitDirection).combined(with: .opacity)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("review.card")
                    .accessibilityLabel("Photo \(photo.sequence)")
                    .accessibilityHint("Swipe right to keep, left to mark for deletion, up to favorite")
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.flick, value: review.current)
    }

    @ViewBuilder
    private func decisionStamp(width: CGFloat) -> some View {
        let commit = width * Self.commitFraction
        let horizontal = dragOffset.width
        let vertical = dragOffset.height
        if vertical < -commit / 2, abs(horizontal) < abs(vertical) {
            stamp("FAVORITE", color: Theme.favorite, opacity: min(1, -vertical / commit))
        } else if horizontal > commit / 2 {
            stamp("KEEP", color: Theme.keep, opacity: min(1, horizontal / commit))
        } else if horizontal < -commit / 2 {
            stamp("DELETE", color: Theme.delete, opacity: min(1, -horizontal / commit))
        }
    }

    private func stamp(_ text: String, color: Color, opacity: Double) -> some View {
        Text(text)
            .font(.system(size: 34, weight: .heavy, design: .rounded))
            .tracking(1)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(-12))
            .opacity(opacity)
            .padding(.top, 72)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 1:1 tracking; on release the landing point is projected from velocity, so a short
    /// fast flick commits and a long slow drag back home does not.
    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in
                let commit = width * Self.commitFraction
                let projected = CGSize(
                    width: value.translation.width + Momentum.project(value.velocity.width),
                    height: value.translation.height + Momentum.project(value.velocity.height)
                )
                let velocity = value.velocity
                if projected.height < -commit, abs(projected.width) < abs(projected.height) {
                    decide(.favorite, exit: CGSize(width: velocity.width / 4, height: -1200))
                } else if projected.width > commit {
                    decide(.keep, exit: CGSize(width: 1200, height: velocity.height / 4))
                } else if projected.width < -commit {
                    decide(.delete, exit: CGSize(width: -1200, height: velocity.height / 4))
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Theme.settle) { dragOffset = .zero }
                }
            }
    }

    // MARK: Floating bar

    private var buttons: some View {
        HStack(spacing: 18) {
            reviewButton("trash", label: "Delete", color: Theme.delete, identifier: "review.delete") {
                decide(.delete, exit: CGSize(width: -1200, height: 0))
            }
            reviewButton("arrow.uturn.backward", label: "Undo", color: .white, identifier: "review.undo", small: true) {
                undo()
            }
            .disabled(!review.canUndo)
            .opacity(review.canUndo ? 1 : 0.35)
            reviewButton("heart.fill", label: "Favorite", color: Theme.favorite, identifier: "review.favorite") {
                decide(.favorite, exit: CGSize(width: 0, height: -1200))
            }
            reviewButton("checkmark", label: "Keep", color: Theme.keep, identifier: "review.keep") {
                decide(.keep, exit: CGSize(width: 1200, height: 0))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func reviewButton(_ symbol: String, label: String, color: Color, identifier: String, small: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: small ? 18 : 24, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: small ? 48 : 58, height: small ? 48 : 58)
                    .background(Theme.control, in: Circle())
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .buttonStyle(.pressable(scale: 0.9))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: Completion

    private var completion: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.keep)
            Text("\(review.favoriteCount) favorite\(review.favoriteCount == 1 ? "" : "s") · \(review.keepCount) kept · \(review.deleteCount) to delete")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("review.summary")
            if review.deleteCount > 0 {
                Button("Delete \(review.deleteCount) photo\(review.deleteCount == 1 ? "" : "s")", role: .destructive) {
                    if environment.settings.confirmDeletion { confirmingDelete = true } else { Task { await deleteMarked() } }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.delete)
                .accessibilityIdentifier("review.deleteMarked")
            }
            if review.favoriteCount > 0 {
                Button("Export favorites to Photos") { exportRequest = ExportRequest(mode: .favorites) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(Theme.onAccent)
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
        .transition(.opacity)
    }

    // MARK: Actions

    private func decide(_ decision: ReviewSession.Decision, exit: CGSize) {
        exitDirection = exit
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.flick) {
            guard let id = review.decide(decision) else { return }
            dragOffset = .zero
            persist(id)
        }
    }

    private func undo() {
        exitDirection = .zero
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.settle) {
            guard let id = review.undo() else { return }
            undoCount += 1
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

/// The photo at its own aspect ratio, full width, with its state badges tucked in a corner.
struct ReviewPhoto: View {
    let url: URL
    let photo: SessionPhoto

    var body: some View {
        LoadedImage(url: url, maxPixelSize: PhotoReviewView.cardPixelSize, contentMode: .fit)
            .aspectRatio(CGFloat(max(photo.pixelWidth, 1)) / CGFloat(max(photo.pixelHeight, 1)), contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                if photo.isFavorite || photo.isMarkedForDeletion || photo.isExported || photo.lensLabel != nil {
                    HStack(spacing: 6) {
                        if photo.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.favorite) }
                        if photo.isMarkedForDeletion { Image(systemName: "trash.fill").foregroundStyle(Theme.delete) }
                        if photo.isExported { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.keep) }
                        if let lens = photo.lensLabel {
                            Text(lens).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .font(.footnote)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(10)
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
    }
}

struct ExportRequest: Identifiable {
    let id = UUID()
    let mode: ExportMode
}
