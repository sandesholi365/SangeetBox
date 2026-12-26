import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

struct TagEditorView: View {
    @Bindable var track: Track

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var audio: AudioEngineManager
    @EnvironmentObject private var offlineCache: OfflineCacheService

    @State private var title: String
    @State private var artist: String
    @State private var albumArtist: String
    @State private var album: String
    @State private var genre: String
    @State private var yearText: String
    @State private var trackNumberText: String
    @State private var lyrics: String
    @State private var rating: Int
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showArtworkFilePicker = false
    @State private var pendingArtworkData: Data?
    @State private var didChangeArtwork = false
    @State private var showMetadataLookup = false
    @State private var artworkError: String?
    @State private var saveError: String?

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist)
        _albumArtist = State(initialValue: track.albumArtist ?? "")
        _album = State(initialValue: track.album)
        _genre = State(initialValue: track.genre ?? "")
        _yearText = State(initialValue: track.year.map(String.init) ?? "")
        _trackNumberText = State(initialValue: track.trackNumber.map(String.init) ?? "")
        _lyrics = State(initialValue: track.lyrics ?? "")
        _rating = State(initialValue: track.rating)
        _pendingArtworkData = State(initialValue: track.artworkData)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Artwork") {
                    HStack(spacing: 16) {
                        artworkPreview

                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("Choose from Photos", systemImage: "photo")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                showArtworkFilePicker = true
                            } label: {
                                Label("Choose from Files", systemImage: "folder")
                            }
                            .buttonStyle(.bordered)

                            if pendingArtworkData != nil {
                                Button(role: .destructive) {
                                    pendingArtworkData = nil
                                    didChangeArtwork = true
                                } label: {
                                    Label("Remove Artwork", systemImage: "trash")
                                        .font(.caption)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Basic Info") {
                    Button {
                        showMetadataLookup = true
                    } label: {
                        Label("Find Metadata & Artwork", systemImage: "sparkles")
                    }
                    TextField("Title", text: $title)
                    TextField("Artist", text: $artist)
                    TextField("Album", text: $album)
                    TextField("Album Artist", text: $albumArtist)
                }

                Section("Rating") {
                    HStack(spacing: 12) {
                        ForEach(1...5, id: \.self) { star in
                            Button {
                                rating = (rating == star) ? 0 : star
                            } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star")
                                    .font(.title2)
                                    .foregroundStyle(star <= rating ? .yellow : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        if rating > 0 {
                            Button("Clear") { rating = 0 }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Additional Metadata") {
                    TextField("Genre", text: $genre)
                    TextField("Year", text: $yearText)
                        .keyboardType(.numberPad)
                    TextField("Track Number", text: $trackNumberText)
                        .keyboardType(.numberPad)
                }

                Section("Lyrics") {
                    TextEditor(text: $lyrics)
                        .frame(minHeight: 120)
                        .font(.subheadline)
                }

                Section("File Info") {
                    LabeledContent("Source", value: track.source.displayName)
                    LabeledContent("Offline Status", value: offlineStatusText)
                    if track.isDownloaded {
                        LabeledContent("File", value: track.fileName)
                            .lineLimit(1)
                    } else if let remote = track.remoteURLString {
                        LabeledContent("Link", value: remote)
                            .lineLimit(1)
                    }
                    LabeledContent("Play Count", value: "\(track.playCount)")
                    if let lastPlayed = track.lastPlayed {
                        LabeledContent("Last Played", value: lastPlayed.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Edit Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { saveChanges() }
                        .fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    do {
                        guard let data = try await newItem.loadTransferable(type: Data.self),
                              let normalized = ArtworkService.normalizeArtworkData(data) else {
                            artworkError = "The selected photo couldn't be used as artwork."
                            return
                        }
                        pendingArtworkData = normalized
                        didChangeArtwork = true
                    } catch {
                        artworkError = error.localizedDescription
                    }
                }
            }
            .fileImporter(
                isPresented: $showArtworkFilePicker,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let hasAccess = url.startAccessingSecurityScopedResource()
                    defer {
                        if hasAccess {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    do {
                        let data = try Data(contentsOf: url)
                        guard let normalized = ArtworkService.normalizeArtworkData(data) else {
                            artworkError = "The selected file isn't a supported image."
                            return
                        }
                        pendingArtworkData = normalized
                        didChangeArtwork = true
                    } catch {
                        artworkError = error.localizedDescription
                    }
                case .failure(let error):
                    if !(error is CancellationError) {
                        artworkError = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $showMetadataLookup) {
                MetadataLookupView(title: title, artist: artist) { result in
                    title = result.trackName
                    artist = result.artistName
                    if let collectionName = result.collectionName {
                        album = collectionName
                    }
                    if let genre = result.primaryGenreName {
                        self.genre = genre
                    }
                    if let year = result.year {
                        yearText = String(year)
                    }
                    Task {
                        do {
                            if let artwork = try await MetadataLookupService.downloadArtwork(from: result) {
                                pendingArtworkData = artwork
                                didChangeArtwork = true
                            }
                        } catch {
                            artworkError = error.localizedDescription
                        }
                    }
                }
            }
            .alert(
                "Couldn't Load Artwork",
                isPresented: Binding(
                    get: { artworkError != nil },
                    set: { if !$0 { artworkError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { artworkError = nil }
            } message: {
                Text(artworkError ?? "")
            }
            .alert(
                "Couldn't Save Tags",
                isPresented: Binding(
                    get: { saveError != nil },
                    set: { if !$0 { saveError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
        .keyboardDoneToolbar()
    }

    @ViewBuilder
    private var artworkPreview: some View {
        if let pendingArtworkData, let uiImage = UIImage(data: pendingArtworkData) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.18))
                .frame(width: 76, height: 76)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                )
        }
    }

    private var offlineStatusText: String {
        if track.isDownloaded {
            let bytes = offlineCache.cachedFileSize(for: track)
            return bytes > 0 ? "Offline (\(offlineCache.formattedBytes(bytes)))" : "Available Offline"
        }
        if offlineCache.cachingTrackIDs.contains(track.id) {
            return "Caching for Offline..."
        }
        if offlineCache.isAudioCached(for: track) {
            let bytes = offlineCache.cachedFileSize(for: track)
            return bytes > 0 ? "Cached Offline (\(offlineCache.formattedBytes(bytes)))" : "Cached Offline"
        }
        if OfflineCacheService.isCacheableDirectAudioURL(for: track) {
            return "Will Cache When Online"
        }
        return "Stream Only (Metadata Cached)"
    }

    private func saveChanges() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGenre = genre.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLyrics = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)

        track.title = trimmedTitle
        track.artist = trimmedArtist.isEmpty ? "Unknown Artist" : trimmedArtist
        let trimmedAlbumArtist = albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        track.albumArtist = trimmedAlbumArtist.isEmpty ? nil : trimmedAlbumArtist
        track.album = trimmedAlbum.isEmpty ? "Unknown Album" : trimmedAlbum
        let parsedTrackNumber = Int(trackNumberText.trimmingCharacters(in: .whitespacesAndNewlines))
        track.trackNumber = parsedTrackNumber.flatMap { $0 > 0 ? $0 : nil }
        track.genre = trimmedGenre.isEmpty ? nil : trimmedGenre
        track.year = Int(yearText.trimmingCharacters(in: .whitespacesAndNewlines))
        track.lyrics = trimmedLyrics.isEmpty ? nil : trimmedLyrics
        track.rating = rating

        if didChangeArtwork {
            ArtworkService.updateCache(for: track, data: pendingArtworkData)
        }

        do {
            try context.save()
            audio.refreshNowPlayingIfNeeded(for: track)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
