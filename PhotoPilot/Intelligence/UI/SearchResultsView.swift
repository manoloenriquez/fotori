import SwiftUI

/// Photo-first results for the Sessions search field. Examples while empty, a count and a
/// 3-column grid otherwise; tapping opens the photo's shoot.
struct SearchResultsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var path: NavigationPath

    private var search: PhotoSearch { environment.intelligence.search }
    private let columns = [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]

    var body: some View {
        @Bindable var search = search
        Group {
            if search.query.trimmingCharacters(in: .whitespaces).isEmpty {
                examples
            } else if search.results.isEmpty {
                EmptyState(symbol: "magnifyingglass", title: "No matches", message: search.isInterpreting ? "Looking…" : "Try a session name, a date, favorites, a lens, or what's in the photo.")
                    .accessibilityIdentifier("search.empty")
            } else {
                results
            }
        }
        .background(Theme.backgroundPrimary)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Try")
                .font(.headline)
                .foregroundStyle(Theme.textSecondary)
            FlowLayout(spacing: Theme.Space.s) {
                ForEach(search.exampleQueries, id: \.self) { example in
                    Button(example) { search.query = example }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.vertical, Theme.Space.s)
                        .background(Theme.controlBackground, in: Capsule())
                        .buttonStyle(.pressable(scale: 0.96))
                        .accessibilityIdentifier("search.example")
                }
            }
            Spacer()
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.s) {
                    Text("\(search.results.count) result\(search.results.count == 1 ? "" : "s")")
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("search.count")
                    if search.isInterpreting { ProgressView().controlSize(.mini) }
                    Spacer()
                    if search.scope.sessionID != nil {
                        Button("All shoots") { search.scope = .all }
                            .font(.subheadline.weight(.medium))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Space.l)
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(search.results) { hit in
                        if let session = environment.library.session(hit.document.sessionID),
                           let photo = session.photo(id: hit.document.photoID) {
                            Button {
                                path.append(session.id)
                            } label: {
                                PhotoThumbnail(photo: photo, sessionID: session.id, isSelecting: false, isSelected: false)
                            }
                            .buttonStyle(.pressable(scale: 0.97))
                            .accessibilityIdentifier("search.result")
                        }
                    }
                }
            }
            .padding(.vertical, Theme.Space.s)
        }
        .animation(Theme.quick, value: search.results.map(\.id))
    }
}
