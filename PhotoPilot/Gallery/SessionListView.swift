import SwiftUI

/// A photo library, not a file browser: large cover images grouped by day.
struct SessionListView: View {
    @Environment(AppEnvironment.self) private var environment

    @State private var path = NavigationPath()
    @State private var renaming: Session?
    @State private var renameTitle = ""
    @State private var deleting: Session?

    private var library: SessionLibrary { environment.library }
    private var searchVisible: Bool { environment.settings.intelligenceUIEnabled && environment.settings.photoSearchEnabled }
    @State private var isSearching = false

    private var groups: [(title: String, sessions: [Session])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: library.sessions) { calendar.startOfDay(for: $0.createdAt) }
        return grouped.keys.sorted(by: >).map { day in
            let title: String = if calendar.isDateInToday(day) { "Today" }
                else if calendar.isDateInYesterday(day) { "Yesterday" }
                else { day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) }
            return (title, grouped[day] ?? [])
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if library.sessions.isEmpty {
                    EmptyState(
                        symbol: "camera.aperture",
                        title: "No shoots yet.",
                        message: "Your photoshoots will appear here.",
                        actionTitle: "Open Camera"
                    ) { environment.selectedTab = .camera }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Theme.Space.xl, pinnedViews: []) {
                            ForEach(groups, id: \.title) { group in
                                VStack(alignment: .leading, spacing: Theme.Space.m) {
                                    Text(group.title)
                                        .font(.headline)
                                        .foregroundStyle(Theme.textSecondary)
                                        .padding(.horizontal, Theme.Space.l)
                                    ForEach(group.sessions) { session in
                                        NavigationLink(value: session.id) {
                                            SessionCard(session: session)
                                        }
                                        .buttonStyle(.pressable(scale: 0.98))
                                        .contextMenu {
                                            Button { beginRename(session) } label: { Label("Rename", systemImage: "pencil") }
                                            Button(role: .destructive) { deleting = session } label: { Label("Delete Shoot", systemImage: "trash") }
                                        }
                                        .padding(.horizontal, Theme.Space.l)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, Theme.Space.m)
                    }
                }
            }
            .overlay {
                if searchVisible, isSearching {
                    SearchResultsView(path: $path)
                }
            }
            .background(Theme.backgroundPrimary)
            .navigationTitle("Sessions")
            .modifier(SessionsSearchModifier(enabled: searchVisible, isSearching: $isSearching))
            .navigationDestination(for: UUID.self) { id in
                SessionDetailView(sessionID: id)
            }
            .navigationDestination(for: PicksRoute.self) { route in
                PicksView(sessionID: route.sessionID)
            }
            .navigationDestination(for: MomentRoute.self) { route in
                MomentDetailView(sessionID: route.sessionID, momentID: route.momentID)
            }
            .alert("Rename Shoot", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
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
                Button("Delete Shoot", role: .destructive) {
                    if let session = deleting { Task { await library.delete(session.id) } }
                    deleting = nil
                }
            } message: {
                Text("Photos that were not exported will be gone for good.")
            }
        }
        .onChange(of: environment.sessionToOpen, initial: true) { _, id in
            guard let id else { return }
            path = NavigationPath([id])
            environment.sessionToOpen = nil
        }
    }

    private func beginRename(_ session: Session) {
        renameTitle = session.title
        renaming = session
    }
}

/// `.searchable` only when the development gate is open; otherwise the screen is untouched.
private struct SessionsSearchModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    let enabled: Bool
    @Binding var isSearching: Bool

    func body(content: Content) -> some View {
        if enabled {
            @Bindable var search = environment.intelligence.search
            content
                .searchable(text: $search.query, isPresented: $isSearching, prompt: "Search your photos")
                .onChange(of: isSearching) { _, active in
                    if !active { search.query = "" }
                    if active { search.scope = .all }
                }
        } else {
            content
        }
    }
}

/// Navigation values for the intelligence screens, pushed onto the Sessions stack.
struct PicksRoute: Hashable { let sessionID: UUID }
struct MomentRoute: Hashable { let sessionID: UUID; let momentID: UUID }

/// Large cover image, title, one line of metadata.
struct SessionCard: View {
    @Environment(AppEnvironment.self) private var environment
    let session: Session

    static let coverPixelSize = 1200

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let cover = session.coverPhoto {
                        LoadedImage(url: environment.library.photoURL(cover, in: session.id), maxPixelSize: Self.coverPixelSize)
                    } else {
                        Theme.backgroundElevated
                        Image(systemName: "photo").font(.title).foregroundStyle(Theme.textTertiary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
            .overlay(alignment: .topTrailing) {
                if session.favoriteCount > 0 {
                    Label("\(session.favoriteCount)", systemImage: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, Theme.Space.s)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(Theme.Space.s)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, Theme.Space.xs)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session.row")
    }

    private var subtitle: String {
        var parts = ["\(session.photoCount) photo\(session.photoCount == 1 ? "" : "s")"]
        if session.markedForDeletionCount > 0 { parts.append("\(session.markedForDeletionCount) to delete") }
        parts.append(session.createdAt.formatted(.dateTime.hour().minute()))
        return parts.joined(separator: " · ")
    }
}
