import SwiftUI

/// Signature review: full-screen photo, three decisions (reject / favorite / keep) by
/// swipe or button, undo via a toast, a thin progress line, and a completion summary.
/// Drags track 1:1 with a slight tilt; the decision is made from the projected landing
/// point; the photo leaves quietly rather than flying off like a dating app.
/// Presented as a full-screen cover so the system's swipe-back cannot steal the right swipe.
struct PhotoReviewView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sessionID: UUID
    var onViewFavorites: () -> Void = {}
    var onContinueShoot: () -> Void = {}

    @State private var review: ReviewSession
    @State private var dragOffset: CGSize = .zero
    @State private var exitDirection: CGSize = .zero
    @State private var toast: ToastState?
    @State private var toastTask: Task<Void, Never>?
    @State private var confirmingDelete = false
    @State private var showsHint = false
    @State private var exportRequest: ExportRequest?
    /// Flag writes are chained so they reach the store in decision order.
    @State private var persistence: Task<Void, Never>?

    static let cardPixelSize = 1800
    private static let commitFraction: CGFloat = 0.28

    private struct ToastState: Equatable {
        let id = UUID()
        let message: String
    }

    init(session: Session, onViewFavorites: @escaping () -> Void = {}, onContinueShoot: @escaping () -> Void = {}) {
        self.onContinueShoot = onContinueShoot
        sessionID = session.id
        self.onViewFavorites = onViewFavorites
        _review = State(initialValue: ReviewSession(photos: session.photos))
    }

    private var library: SessionLibrary { environment.library }
    private var session: Session? { library.session(sessionID) }

    private func photo(_ id: UUID) -> SessionPhoto? { session?.photo(id: id) }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Theme.backgroundPrimary.ignoresSafeArea()
                if review.isComplete {
                    completion
                } else {
                    photos(in: proxy.size)
                }
            }
            .overlay {
                if showsHint, !review.isComplete {
                    ReviewHintOverlay { withAnimation(Theme.quick) { showsHint = false } }
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) { header }
            .overlay(alignment: .bottom) {
                VStack(spacing: Theme.Space.m) {
                    if let toast {
                        Toast(message: toast.message, actionTitle: review.canUndo ? "Undo" : nil) { undo() }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .id(toast.id)
                    }
                    if !review.isComplete { actions }
                }
                .animation(reduceMotion ? nil : Theme.settle, value: toast)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: review.current, initial: true) { _, _ in prefetchUpcoming() }
        .onAppear {
            // Decided once, on the first review ever: shown to a brand-new reviewer, silently
            // retired for anyone who has decided photos before.
            let settings = environment.settings
            guard !settings.hasSeenReviewHint else { return }
            showsHint = FirstRun.showsReviewHint(hasSeenReviewHint: false, sessions: library.sessions)
            settings.hasSeenReviewHint = true
            if showsHint { ProductEvents.record(.reviewHintShown) }
        }
        .sheet(item: $exportRequest) { request in
            if let session { ExportSheet(session: session, mode: request.mode) }
        }
        .confirmationDialog(
            "Delete \(review.deleteCount) rejected photo\(review.deleteCount == 1 ? "" : "s")?",
            isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { Task { await deleteRejected() } }
        } message: {
            Text("Photos that were not exported will be gone for good.")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: Theme.Space.s) {
            HStack {
                CameraControlButton(symbol: "chevron.left", label: "Back to shoot", size: 40, identifier: "review.close") { dismiss() }
                Spacer()
                Text(review.isComplete ? "Review complete" : "\(review.position) / \(review.total)")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.vertical, Theme.Space.s)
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
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("More")
            }
            if !review.isComplete {
                ThinProgressBar(fraction: Double(review.decidedCount) / Double(max(review.total, 1)))
                    .padding(.horizontal, Theme.Space.xxl)
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.top, Theme.Space.xs)
    }

    // MARK: Photo

    private func photos(in size: CGSize) -> some View {
        ZStack {
            ForEach(Array(review.upcoming.prefix(1)), id: \.self) { id in
                if let photo = photo(id) {
                    ReviewPhoto(url: library.photoURL(photo, in: sessionID), photo: photo)
                        .scaleEffect(0.96)
                        .opacity(0.5)
                }
            }
            if let id = review.current, let photo = photo(id) {
                ReviewPhoto(url: library.photoURL(photo, in: sessionID), photo: photo)
                    .overlay { decisionStamp(width: size.width) }
                    .offset(dragOffset)
                    .rotationEffect(reduceMotion ? .zero : .degrees(Double(dragOffset.width / size.width) * 5))
                    .gesture(dragGesture(width: size.width))
                    .id(id)
                    .transition(reduceMotion
                        ? .opacity
                        : .asymmetric(insertion: .scale(scale: 0.98).combined(with: .opacity),
                                      removal: .offset(exitDirection).combined(with: .opacity).combined(with: .scale(scale: 0.96))))
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("review.card")
                    .accessibilityLabel("Photo \(photo.sequence)")
                    .accessibilityHint("Swipe right to keep, left to reject, up to favorite")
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
            stamp(.favorite, opacity: min(1, -vertical / commit))
        } else if horizontal > commit / 2 {
            stamp(.keep, opacity: min(1, horizontal / commit))
        } else if horizontal < -commit / 2 {
            stamp(.reject, opacity: min(1, -horizontal / commit))
        }
    }

    private func stamp(_ style: ReviewDecisionStyle, opacity: Double) -> some View {
        DecisionStamp(style: style)
            .opacity(opacity)
            .padding(.top, 96)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in
                let commit = width * Self.commitFraction
                let projected = CGSize(
                    width: value.translation.width + Momentum.project(value.velocity.width),
                    height: value.translation.height + Momentum.project(value.velocity.height)
                )
                if projected.height < -commit, abs(projected.width) < abs(projected.height) {
                    decide(.favorite, exit: CGSize(width: 0, height: -width * 0.8))
                } else if projected.width > commit {
                    decide(.keep, exit: CGSize(width: width * 0.9, height: value.translation.height / 3))
                } else if projected.width < -commit {
                    decide(.delete, exit: CGSize(width: -width * 0.9, height: value.translation.height / 3))
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Theme.settle) { dragOffset = .zero }
                }
            }
    }

    // MARK: Actions bar

    private var actions: some View {
        HStack(spacing: Theme.Space.xxl) {
            ReviewActionButton(symbol: "xmark", label: "Reject", color: Theme.destructive, identifier: "review.reject") {
                decide(.delete, exit: CGSize(width: -600, height: 0))
            }
            ReviewActionButton(symbol: "heart.fill", label: "Favorite", color: Theme.favorite, identifier: "review.favorite", prominent: true) {
                decide(.favorite, exit: CGSize(width: 0, height: -600))
            }
            ReviewActionButton(symbol: "checkmark", label: "Keep", color: Theme.keep, identifier: "review.keep") {
                decide(.keep, exit: CGSize(width: 600, height: 0))
            }
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.m)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, Theme.Space.s)
    }

    // MARK: Completion

    private var completion: some View {
        VStack(spacing: Theme.Space.xl) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.brandAccent)
            HStack(spacing: Theme.Space.xxl) {
                stat("Favorites", review.favoriteCount, Theme.favorite)
                stat("Kept", review.keepCount, Theme.keep)
                stat("Rejected", review.deleteCount, Theme.destructive)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review.summary")
            .accessibilityLabel("\(review.favoriteCount) favorites, \(review.keepCount) kept, \(review.deleteCount) to delete")
            VStack(spacing: Theme.Space.m) {
                if review.favoriteCount > 0 {
                    completionButton("View favorites", symbol: "heart", prominent: true, identifier: "review.viewFavorites") {
                        onViewFavorites()
                        dismiss()
                    }
                    completionButton("Export favorites", symbol: "square.and.arrow.up", identifier: "review.exportFavorites") {
                        exportRequest = ExportRequest(mode: .favorites)
                    }
                }
                if review.deleteCount > 0 {
                    completionButton("Delete \(review.deleteCount) rejected", symbol: "trash", destructive: true, identifier: "review.deleteMarked") {
                        if environment.settings.confirmDeletion { confirmingDelete = true } else { Task { await deleteRejected() } }
                    }
                }
                // "None of these are quite right": take another set into the same shoot.
                completionButton("Continue Shoot", symbol: "camera", identifier: "review.continue") {
                    Task {
                        await persistence?.value
                        dismiss()
                        onContinueShoot()
                    }
                }
                completionButton("Return to shoot", symbol: "rectangle.grid.3x2", identifier: "review.done") { dismiss() }
            }
            .padding(.horizontal, Theme.Space.xxl)
            if review.canUndo {
                Button("Undo last decision") { undo() }
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .transition(.opacity)
        .onAppear { Haptics.success() }
    }

    private func stat(_ label: String, _ value: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.cameraValue(34))
                .foregroundStyle(Theme.textPrimary)
            Text(label)
                .font(.cameraLabel)
                .foregroundStyle(color)
        }
        .frame(minWidth: 72)
    }

    private func completionButton(_ title: String, symbol: String, prominent: Bool = false, destructive: Bool = false, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(prominent ? Theme.brandAccent : (destructive ? Theme.destructive.opacity(0.25) : Theme.controlBackground))
        .foregroundStyle(prominent ? Theme.onAccent : (destructive ? Theme.destructive : Theme.textPrimary))
        .accessibilityIdentifier(identifier)
    }

    // MARK: Decisions

    private func decide(_ decision: ReviewSession.Decision, exit: CGSize) {
        if showsHint { withAnimation(Theme.quick) { showsHint = false } }
        exitDirection = exit
        Haptics.decision()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.flick) {
            guard let id = review.decide(decision) else { return }
            dragOffset = .zero
            persist(id)
        }
        // The summary has its own undo; a toast over it would be noise.
        if review.isComplete { hideToast() } else { showToast(for: decision) }
    }

    private func undo() {
        exitDirection = .zero
        Haptics.selection()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.settle) {
            guard let id = review.undo() else { return }
            dragOffset = .zero
            persist(id)
        }
        hideToast()
    }

    private func showToast(for decision: ReviewSession.Decision) {
        let message: String = switch decision {
        case .delete: "Photo rejected"
        case .favorite: "Added to favorites"
        case .keep: "Photo kept"
        }
        toastTask?.cancel()
        toast = ToastState(message: message)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    private func hideToast() {
        toastTask?.cancel()
        toast = nil
    }

    /// Writes the decision's favorite / marked flags so leaving mid-review keeps progress.
    /// Each write waits for the previous one so an undo can never overtake its decision.
    private func persist(_ id: UUID) {
        let flags = review.flags(for: id)
        let previous = persistence
        let library = library
        let sessionID = sessionID
        persistence = Task {
            await previous?.value
            guard let photo = library.session(sessionID)?.photo(id: id) else { return }
            let onDisk = ReviewFlags(isFavorite: photo.isFavorite, isMarkedForDeletion: photo.isMarkedForDeletion,
                                     isReviewed: photo.reviewedAt != nil)
            guard onDisk != flags else { return }
            await library.setReviewDecision(flags, photoID: id, in: sessionID)
        }
    }

    private func deleteRejected() async {
        await persistence?.value
        await library.deleteMarkedPhotos(in: sessionID)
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

/// Round decision button with its label beneath; the favorite is slightly larger.
struct ReviewActionButton: View {
    let symbol: String
    let label: String
    let color: Color
    var identifier: String? = nil
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: prominent ? 26 : 22, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: prominent ? 64 : 56, height: prominent ? 64 : 56)
                    .background(Theme.controlBackground, in: Circle())
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .buttonStyle(.pressable(scale: 0.9))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// The photo at its own aspect ratio, full width, with state marks tucked in a corner.
struct ReviewPhoto: View {
    let url: URL
    let photo: SessionPhoto

    var body: some View {
        LoadedImage(url: url, maxPixelSize: PhotoReviewView.cardPixelSize, contentMode: .fit)
            .aspectRatio(CGFloat(max(photo.pixelWidth, 1)) / CGFloat(max(photo.pixelHeight, 1)), contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                if photo.isFavorite || photo.isMarkedForDeletion || photo.isExported {
                    HStack(spacing: 6) {
                        if photo.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.favorite) }
                        if photo.isMarkedForDeletion { Image(systemName: "xmark").foregroundStyle(Theme.destructive) }
                        if photo.isExported { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.textPrimary) }
                    }
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, Theme.Space.s)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(Theme.Space.m)
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
    }
}

struct ExportRequest: Identifiable {
    let id = UUID()
    let mode: ExportMode
}
