import SwiftUI

/// Thumbnail grid for one shoot. Photos dominate; the toolbar stays compact; review is a
/// floating action; selection gets a material bar.
struct SessionDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    let sessionID: UUID

    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var favoritesOnly = false
    @State private var newestFirst = false
    @State private var showingInfo = false
    @State private var confirmingDelete = false
    @State private var reviewing = false
    @State private var exportRequest: ExportRequest?

    private var library: SessionLibrary { environment.library }
    private var session: Session? { library.session(sessionID) }

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 2)]

    var body: some View {
        Group {
            if let session {
                content(session)
            } else {
                EmptyState(symbol: "trash", title: "Shoot deleted", message: "This shoot is no longer available.")
            }
        }
        .background(Theme.backgroundPrimary)
        .navigationTitle(session?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showingInfo) {
            if let session { SessionInfoSheet(session: session) }
        }
        .sheet(item: $exportRequest) { request in
            if let session { ExportSheet(session: session, mode: request.mode) }
        }
        .task(id: sessionID) {
            guard picksVisible else { return }
            await environment.intelligence.loadAnalysis(for: sessionID)
        }
        .fullScreenCover(isPresented: $reviewing) {
            if let session {
                PhotoReviewView(session: session, onViewFavorites: { favoritesOnly = true }) {
                    environment.beginContinue(session.id)
                }
            }
        }
    }

    private func content(_ session: Session) -> some View {
        let photos = visiblePhotos(session)
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text(headerLine(session))
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.top, Theme.Space.xs)
                    .accessibilityIdentifier("grid.header")
                if picksVisible, !session.photos.isEmpty {
                    PicksStatusRow(session: session)
                }
                if photos.isEmpty {
                    EmptyState(
                        symbol: favoritesOnly ? "heart" : "photo",
                        title: favoritesOnly ? "No favorites yet" : "No photos",
                        message: favoritesOnly ? "Swipe up or tap the heart while reviewing to favorite a photo." : "This shoot has no photos."
                    )
                    .padding(.top, Theme.Space.xxl)
                } else {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(photos) { photo in
                            PhotoThumbnail(photo: photo, sessionID: session.id, isSelecting: isSelecting, isSelected: selection.contains(photo.id))
                                .onTapGesture {
                                    guard isSelecting else { return }
                                    Haptics.selection()
                                    if selection.contains(photo.id) { selection.remove(photo.id) } else { selection.insert(photo.id) }
                                }
                                .accessibilityIdentifier("photo.cell")
                        }
                    }
                }
            }
            .padding(.bottom, 96)
        }
        .overlay(alignment: .bottom) {
            if isSelecting {
                selectionBar(session, visible: photos)
            } else if !session.photos.isEmpty {
                reviewAction(session)
            }
        }
        .animation(Theme.quick, value: isSelecting)
        .confirmationDialog(
            "Delete \(selection.count) photo\(selection.count == 1 ? "" : "s")?",
            isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteSelected(session) }
        } message: {
            Text("Photos that were not exported will be gone for good.")
        }
    }

    /// Development gate (PRD §7): Picks stay hidden until the camera loop passed on a device.
    private var picksVisible: Bool {
        environment.settings.intelligenceUIEnabled && environment.settings.picksEnabled
    }

    private func headerLine(_ session: Session) -> String {
        var parts = ["\(session.photoCount) photo\(session.photoCount == 1 ? "" : "s")"]
        if session.reviewedCount > 0, session.reviewedCount < session.photoCount { parts.append("\(session.reviewedCount) reviewed") }
        if session.favoriteCount > 0 { parts.append("\(session.favoriteCount) favorite\(session.favoriteCount == 1 ? "" : "s")") }
        if session.markedForDeletionCount > 0 { parts.append("\(session.markedForDeletionCount) to delete") }
        return parts.joined(separator: " · ")
    }

    private func visiblePhotos(_ session: Session) -> [SessionPhoto] {
        var photos = session.photos
        if favoritesOnly { photos = photos.filter(\.isFavorite) }
        if newestFirst { photos.reverse() }
        return photos
    }

    private func deleteSelected(_ session: Session) {
        let ids = selection
        selection = []
        Task { await library.deletePhotos(ids, in: session.id) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(isSelecting ? "Done" : "Select") {
                withAnimation(Theme.quick) {
                    isSelecting.toggle()
                    if !isSelecting { selection = [] }
                }
            }
            .accessibilityIdentifier("grid.select")
            Menu {
                Toggle(isOn: $favoritesOnly) { Label("Favorites only", systemImage: "heart") }
                Picker("Sort", selection: $newestFirst) {
                    Text("Oldest first").tag(false)
                    Text("Newest first").tag(true)
                }
                Divider()
                Button { exportRequest = ExportRequest(mode: .all) } label: { Label("Export All to Photos", systemImage: "square.and.arrow.up") }
                Button { exportRequest = ExportRequest(mode: .favorites) } label: { Label("Export Favorites", systemImage: "heart") }
                Divider()
                if picksVisible {
                    NavigationLink(value: PicksRoute(sessionID: sessionID)) { Label("PhotoPilot Picks", systemImage: "sparkles") }
                    Button { Task { await environment.intelligence.reanalyze(sessionID) } } label: { Label("Reanalyze Shoot", systemImage: "arrow.clockwise") }
                }
                Button { showingInfo = true } label: { Label("Shoot Info", systemImage: "info.circle") }
            } label: {
                Image(systemName: favoritesOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("Filter, sort and export")
        }
    }

    /// Review and Continue Shoot are the two things you do with a shoot. Whichever is the
    /// natural next step is the accent capsule: review while photos are undecided, then
    /// taking more once everything has been reviewed.
    private func reviewAction(_ session: Session) -> some View {
        let needsReview = session.undecidedCount > 0
        return HStack(spacing: Theme.Space.m) {
            actionCapsule(needsReview ? "Continue Shoot" : "Summary",
                          symbol: needsReview ? "camera" : "checkmark.circle",
                          prominent: false,
                          identifier: needsReview ? "grid.continue" : "grid.review") {
                if needsReview { environment.beginContinue(session.id) } else { reviewing = true }
            }
            .disabled(needsReview && environment.shoot.state.isActive)
            actionCapsule(needsReview ? reviewTitle(session) : "Continue Shoot",
                          symbol: needsReview ? "rectangle.stack" : "camera",
                          prominent: true,
                          identifier: needsReview ? "grid.review" : "grid.continue") {
                if needsReview { reviewing = true } else { environment.beginContinue(session.id) }
            }
            .disabled(!needsReview && environment.shoot.state.isActive)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.bottom, Theme.Space.m)
        .transition(.opacity)
    }

    private func actionCapsule(_ title: String, symbol: String, prominent: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(prominent ? Theme.onAccent : Theme.textPrimary)
                .padding(.horizontal, Theme.Space.l)
                .frame(minHeight: 50)
                .frame(maxWidth: prominent ? .infinity : nil)
                .background {
                    if prominent { Capsule().fill(Theme.brandAccent) } else { Capsule().fill(.regularMaterial) }
                }
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier(identifier)
    }

    /// "Review 50 photos" for a fresh shoot, "Review 25 new photos" after Continue Shoot.
    private func reviewTitle(_ session: Session) -> String {
        let undecided = session.undecidedCount
        return undecided == session.photoCount ? "Review \(undecided) photos" : "Review \(undecided) new"
    }

    private func selectionBar(_ session: Session, visible: [SessionPhoto]) -> some View {
        BottomActionBar {
            HStack(spacing: Theme.Space.l) {
                Button(selection.count == visible.count ? "Deselect All" : "Select All") {
                    selection = selection.count == visible.count ? [] : Set(visible.map(\.id))
                }
                .font(.subheadline.weight(.medium))
                .accessibilityIdentifier("grid.selectAll")
                Spacer()
                Text("\(selection.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                barButton("heart", label: "Favorite selected") {
                    let ids = selection
                    let allFavorite = ids.allSatisfy { id in session.photo(id: id)?.isFavorite == true }
                    Haptics.decision()
                    Task { await library.setFavorite(!allFavorite, photoIDs: ids, in: session.id) }
                }
                barButton("square.and.arrow.up", label: "Export selected", identifier: "grid.exportSelected") {
                    exportRequest = ExportRequest(mode: .selected(selection))
                }
                barButton("trash", label: "Delete selected", tint: Theme.destructive) {
                    if environment.settings.confirmDeletion { confirmingDelete = true } else { deleteSelected(session) }
                }
            }
            .foregroundStyle(Theme.textPrimary)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func barButton(_ symbol: String, label: String, tint: Color = Theme.textPrimary, identifier: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: Theme.touchTarget, height: Theme.touchTarget)
        }
        .buttonStyle(.pressable(scale: 0.9))
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.4 : 1)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// Square thumbnail with a subtle selected state and small status marks.
struct PhotoThumbnail: View {
    @Environment(AppEnvironment.self) private var environment
    let photo: SessionPhoto
    let sessionID: UUID
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                LoadedImage(url: environment.library.thumbnailURL(photo, in: sessionID), maxPixelSize: ImageLoader.thumbnailPixelSize)
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if photo.isFavorite { Image(systemName: "heart.fill").foregroundStyle(Theme.favorite) }
                    if photo.isExported { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.textPrimary.opacity(0.9)) }
                }
                .font(.caption2)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .padding(5)
            }
            .overlay {
                if isSelected {
                    Rectangle().strokeBorder(Theme.brandAccent, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Theme.brandAccent : Theme.textPrimary)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(5)
                }
            }
            .opacity(photo.isMarkedForDeletion ? 0.4 : 1)
            .contentShape(Rectangle())
            .accessibilityLabel("Photo \(photo.sequence)" + (photo.isFavorite ? ", favorite" : "") + (photo.isMarkedForDeletion ? ", rejected" : ""))
    }
}

struct SessionInfoSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let session: Session

    @State private var storage: Int64?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Title", value: session.title)
                    LabeledContent("Created", value: session.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if let duration = session.duration {
                        LabeledContent("Duration", value: Duration.seconds(Int(duration.totalSeconds)).formatted(.time(pattern: .minuteSecond)))
                    }
                }
                Section("Photos") {
                    LabeledContent("Photos", value: "\(session.photoCount)")
                    LabeledContent("Favorites", value: "\(session.favoriteCount)")
                    LabeledContent("Rejected", value: "\(session.markedForDeletionCount)")
                    LabeledContent("Exported", value: "\(session.exportedCount)")
                    if let first = session.photos.first {
                        LabeledContent("Size", value: "\(first.pixelWidth) × \(first.pixelHeight)")
                    }
                    if let storage {
                        LabeledContent("Storage", value: ByteCountFormatter.string(fromByteCount: storage, countStyle: .file))
                    }
                }
                Section("Shoot settings") {
                    LabeledContent("Delay", value: session.configuration.value(for: .delay))
                    LabeledContent("Interval", value: session.configuration.value(for: .interval))
                    LabeledContent("Shots", value: session.configuration.shotCount.map(String.init) ?? "Unlimited")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.backgroundElevated)
            .navigationTitle("Shoot Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { storage = await environment.library.storageUsed(for: session.id) }
        }
        .presentationBackground(Theme.backgroundElevated)
    }
}
