import SwiftUI

struct SessionListView: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var path: [UUID] = []
    @State private var renaming: Session?
    @State private var renameTitle = ""
    @State private var deleting: Session?

    private var library: SessionLibrary { environment.library }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.sessions.isEmpty {
                    ContentUnavailableView {
                        Label("No sessions yet", systemImage: "photo.stack")
                    } description: {
                        Text("Photos from each shoot are collected here. Start one from the Camera tab.")
                    } actions: {
                        Button("Go to Camera") { environment.selectedTab = .camera }
                    }
                } else {
                    List {
                        ForEach(library.sessions) { session in
                            NavigationLink(value: session.id) {
                                SessionRow(session: session)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { deleting = session } label: { Label("Delete", systemImage: "trash") }
                                Button { beginRename(session) } label: { Label("Rename", systemImage: "pencil") }
                                    .tint(.blue)
                            }
                            .contextMenu {
                                Button { beginRename(session) } label: { Label("Rename", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = session } label: { Label("Delete Session", systemImage: "trash") }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Sessions")
            .navigationDestination(for: UUID.self) { id in
                SessionDetailView(sessionID: id)
            }
            .alert("Rename Session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $renameTitle)
                Button("Save") {
                    if let session = renaming { Task { await library.rename(session.id, to: renameTitle) } }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog(
                deleting.map { "Delete “\($0.title)” and its \($0.photoCount) photos?" } ?? "",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete Session", role: .destructive) {
                    if let session = deleting { Task { await library.delete(session.id) } }
                    deleting = nil
                }
            } message: {
                Text("Photos that were not exported will be gone for good.")
            }
        }
        .onChange(of: environment.sessionToOpen, initial: true) { _, id in
            guard let id else { return }
            path = [id]
            environment.sessionToOpen = nil
        }
    }

    private func beginRename(_ session: Session) {
        renameTitle = session.title
        renaming = session
    }
}

struct SessionRow: View {
    @Environment(AppEnvironment.self) private var environment
    let session: Session

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if let cover = session.coverPhoto {
                    LoadedImage(url: environment.library.thumbnailURL(cover, in: session.id), maxPixelSize: ImageLoader.thumbnailPixelSize)
                } else {
                    Color(white: 0.15)
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(session.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session.row")
    }

    private var subtitle: String {
        var parts = ["\(session.photoCount) photo\(session.photoCount == 1 ? "" : "s")"]
        if session.favoriteCount > 0 { parts.append("\(session.favoriteCount) favorite\(session.favoriteCount == 1 ? "" : "s")") }
        if session.markedForDeletionCount > 0 { parts.append("\(session.markedForDeletionCount) to delete") }
        return parts.joined(separator: " · ")
    }
}
