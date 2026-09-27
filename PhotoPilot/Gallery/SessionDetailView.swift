import SwiftUI

/// Thumbnail grid for one session with multi-select, favorites filter, sort order, and
/// the entry point to the review flow.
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
                ContentUnavailableView("Session deleted", systemImage: "trash")
            }
        }
        .navigationTitle(session?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showingInfo) {
            if let session { SessionInfoSheet(session: session) }
        }
        .sheet(item: $exportRequest) { request in
            if let session { ExportSheet(session: session, mode: request.mode) }
        }
        .fullScreenCover(isPresented: $reviewing) {
            if let session { PhotoReviewView(session: session) }
        }
    }

    private func content(_ session: Session) -> some View {
        let photos = visiblePhotos(session)
        return ScrollView {
            if photos.isEmpty {
                ContentUnavailableView(
                    favoritesOnly ? "No favorites yet" : "No photos",
                    systemImage: favoritesOnly ? "heart" : "photo",
                    description: Text(favoritesOnly ? "Swipe up or tap the heart while reviewing to favorite a photo." : "")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(photos) { photo in
                        PhotoCell(photo: photo, sessionID: session.id, isSelecting: isSelecting, isSelected: selection.contains(photo.id))
                            .onTapGesture {
                                guard isSelecting else { return }
                                if selection.contains(photo.id) { selection.remove(photo.id) } else { selection.insert(photo.id) }
                            }
                            .accessibilityIdentifier("photo.cell")
                    }
                }
                .padding(.bottom, isSelecting ? 80 : 20)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                selectionBar(session, visible: photos)
            } else if !session.photos.isEmpty {
                reviewBar(session)
            }
        }
        .confirmationDialog(
            "Delete \(selection.count) photo\(selection.count == 1 ? "" : "s")?",
            isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteSelected(session) }
        } message: {
            Text("Photos that were not exported will be gone for good.")
        }
    }

    private func deleteSelected(_ session: Session) {
        let ids = selection
        selection = []
        Task { await library.deletePhotos(ids, in: session.id) }
    }

    private func reviewBar(_ session: Session) -> some View {
        HStack {
            Button {
                reviewing = true
            } label: {
                Label(reviewTitle(session), systemImage: "rectangle.stack")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Theme.onAccent)
            .accessibilityIdentifier("grid.review")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func reviewTitle(_ session: Session) -> String {
        let undecided = session.photos.count { !$0.isFavorite && !$0.isMarkedForDeletion }
        return undecided == session.photoCount ? "Review \(session.photoCount) photos" : "Continue review"
    }

    private func visiblePhotos(_ session: Session) -> [SessionPhoto] {
        var photos = session.photos
        if favoritesOnly { photos = photos.filter(\.isFavorite) }
        if newestFirst { photos.reverse() }
        return photos
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(isSelecting ? "Done" : "Select") {
                isSelecting.toggle()
                if !isSelecting { selection = [] }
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
                Button { showingInfo = true } label: { Label("Session Info", systemImage: "info.circle") }
            } label: {
                Image(systemName: favoritesOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("Filter and sort")
        }
    }

    private func selectionBar(_ session: Session, visible: [SessionPhoto]) -> some View {
        HStack(spacing: 20) {
            Button(selection.count == visible.count ? "Deselect All" : "Select All") {
                selection = selection.count == visible.count ? [] : Set(visible.map(\.id))
            }
            .accessibilityIdentifier("grid.selectAll")
            Spacer()
            Text("\(selection.count) selected")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                let ids = selection
                let allFavorite = ids.allSatisfy { id in session.photo(id: id)?.isFavorite == true }
                Task { await library.setFavorite(!allFavorite, photoIDs: ids, in: session.id) }
            } label: {
                Image(systemName: "heart")
            }
            .disabled(selection.isEmpty)
            .accessibilityLabel("Favorite selected")
            Button {
                exportRequest = ExportRequest(mode: .selected(selection))
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .disabled(selection.isEmpty)
            .accessibilityLabel("Export selected")
            .accessibilityIdentifier("grid.exportSelected")
            Button(role: .destructive) {
                if environment.settings.confirmDeletion { confirmingDelete = true } else { deleteSelected(session) }
            } label: {
                Image(systemName: "trash")
            }
            .disabled(selection.isEmpty)
            .accessibilityLabel("Delete selected")
        }
        .font(.body)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}

struct PhotoCell: View {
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
                HStack(spacing: 4) {
                    if photo.isFavorite {
                        Image(systemName: "heart.fill").foregroundStyle(.pink)
                    }
                    if photo.isMarkedForDeletion {
                        Image(systemName: "trash.fill").foregroundStyle(.red)
                    }
                    if photo.isExported {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .shadow(radius: 2)
                .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Theme.accent : Color.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .opacity(photo.isMarkedForDeletion ? 0.45 : 1)
            .contentShape(Rectangle())
            .accessibilityLabel("Photo \(photo.sequence)" + (photo.isFavorite ? ", favorite" : "") + (photo.isMarkedForDeletion ? ", marked for deletion" : ""))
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
                    LabeledContent("Marked for deletion", value: "\(session.markedForDeletionCount)")
                    LabeledContent("Exported", value: "\(session.exportedCount)")
                    if let first = session.photos.first {
                        LabeledContent("Size", value: "\(first.pixelWidth) × \(first.pixelHeight)")
                    }
                    if let storage {
                        LabeledContent("Storage", value: ByteCountFormatter.string(fromByteCount: storage, countStyle: .file))
                    }
                }
                Section("Shoot settings") {
                    LabeledContent("Start delay", value: session.configuration.startDelay == .zero ? "Off" : session.configuration.startDelay.shortLabel)
                    LabeledContent("Interval", value: session.configuration.interval == .zero ? "Fastest" : session.configuration.interval.shortLabel)
                    if let count = session.configuration.shotCount {
                        LabeledContent("Shot limit", value: "\(count)")   // sessions from earlier builds
                    }
                }
            }
            .navigationTitle("Session Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { storage = await environment.library.storageUsed(for: session.id) }
        }
    }
}
