import SwiftUI

struct MetadataLookupView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var results: [MetadataLookupResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    let onSelect: (MetadataLookupResult) -> Void

    init(
        title: String,
        artist: String,
        onSelect: @escaping (MetadataLookupResult) -> Void
    ) {
        let initialQuery = [title, artist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "Unknown Artist" }
            .joined(separator: " ")
        _query = State(initialValue: initialQuery)
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    TextField("Song title or artist", text: $query)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await search() }
                        }

                    Button {
                        Task { await search() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                    }
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    .accessibilityLabel("Search Apple Music catalog")
                }
                .padding(.horizontal)
                .padding(.vertical, 10)

                if isSearching {
                    ProgressView("Searching Apple's music catalog...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView(
                        "Search Failed",
                        systemImage: "exclamationmark.magnifyingglass",
                        description: Text(errorMessage)
                    )
                } else if results.isEmpty {
                    ContentUnavailableView(
                        hasSearched ? "No Matches" : "Find Metadata",
                        systemImage: "music.note.magnifyingglass",
                        description: Text(
                            hasSearched
                                ? "Try a different title or artist."
                                : "Search Apple's catalog, then choose a match to fill in this song's tags and artwork."
                        )
                    )
                } else {
                    List(results) { result in
                        Button {
                            onSelect(result)
                            dismiss()
                        } label: {
                            resultRow(result)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle("Find Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await search()
            }
        }
        .keyboardDoneToolbar()
    }

    private func resultRow(_ result: MetadataLookupResult) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: result.artworkURL) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "music.note")
                            .foregroundStyle(.secondary)
                    }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(result.trackName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(result.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(result.collectionName ?? "Unknown Album")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let year = result.year {
                Text(String(year))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 3)
    }

    @MainActor
    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isSearching else { return }
        guard !term.isEmpty else {
            hasSearched = false
            results = []
            errorMessage = nil
            return
        }

        isSearching = true
        errorMessage = nil
        defer {
            isSearching = false
            hasSearched = true
        }

        do {
            results = try await MetadataLookupService.search(term)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
