import SwiftUI
import SwiftData

struct TrackRenameView: View {
    let track: Track

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var audio: AudioEngineManager

    @State private var title: String
    @State private var renameAudioFile = false
    @State private var organizeAudioFile = false
    @State private var errorMessage: String?

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Song Name") {
                    TextField("Title", text: $title)
                        .textInputAutocapitalization(.words)
                }

                if track.source == .local && track.isDownloaded {
                    Section("Audio File") {
                        Toggle("Rename audio file too", isOn: $renameAudioFile)
                        Text("The file extension will be preserved. Existing files won't be overwritten.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Toggle("Organize into Artist/Album folders", isOn: $organizeAudioFile)
                        Text("Moves the audio file into folders based on its artist and album.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Rename Song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", action: saveTitle)
                        .fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .keyboardDoneToolbar()
    }

    private func saveTitle() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        let previousTitle = track.title
        let previousFileName = track.fileName
        let previousURL = track.localURL
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var movedFile = false

        if (renameAudioFile || organizeAudioFile), track.source == .local, track.isDownloaded {
            do {
                let newBaseName = renameAudioFile
                    ? try renamedFileName(from: trimmedTitle, preserving: previousURL.pathExtension)
                    : previousURL.lastPathComponent
                let destinationDirectory: URL
                if organizeAudioFile {
                    destinationDirectory = documentsURL
                        .appendingPathComponent(safeFolderComponent(track.artist, fallback: "Unknown Artist"), isDirectory: true)
                        .appendingPathComponent(safeFolderComponent(track.album, fallback: "Unknown Album"), isDirectory: true)
                } else {
                    destinationDirectory = previousURL.deletingLastPathComponent()
                }
                let newURL = destinationDirectory.appendingPathComponent(newBaseName)
                let newFileName = try relativePath(of: newURL, within: documentsURL)
                let isSameLocation = previousURL.standardizedFileURL.path.caseInsensitiveCompare(
                    newURL.standardizedFileURL.path
                ) == .orderedSame

                if !isSameLocation {
                    if FileManager.default.fileExists(atPath: newURL.path) {
                        throw RenameError.destinationAlreadyExists(newBaseName)
                    }

                    try FileManager.default.createDirectory(
                        at: destinationDirectory,
                        withIntermediateDirectories: true
                    )
                    try FileManager.default.moveItem(at: previousURL, to: newURL)
                    track.fileName = newFileName
                    movedFile = true
                }
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        track.title = trimmedTitle
        do {
            try context.save()
            audio.refreshNowPlayingIfNeeded(for: track)
            dismiss()
        } catch {
            let saveError = error.localizedDescription
            track.title = previousTitle
            if movedFile {
                let renamedURL = track.localURL
                do {
                    try FileManager.default.moveItem(at: renamedURL, to: previousURL)
                    track.fileName = previousFileName
                } catch {
                    errorMessage = """
                    Couldn't save the song details (\(saveError)). The audio file couldn't be moved back: \(error.localizedDescription). Its current file name is \(track.fileName).
                    """
                    return
                }
            }
            errorMessage = saveError
        }
    }

    private func renamedFileName(from title: String, preserving fileExtension: String) throws -> String {
        let safeBaseName = sanitizedComponent(title)
        guard !safeBaseName.isEmpty else {
            throw RenameError.invalidFileName
        }

        return fileExtension.isEmpty ? safeBaseName : "\(safeBaseName).\(fileExtension)"
    }

    private func safeFolderComponent(_ value: String, fallback: String) -> String {
        let component = sanitizedComponent(value)
        return component.isEmpty ? fallback : component
    }

    private func sanitizedComponent(_ value: String) -> String {
        let forbiddenCharacters = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let component = value
            .components(separatedBy: forbiddenCharacters)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .prefix(180)

        let result = String(component)
        return result == "." || result == ".." ? "" : result
    }

    private func relativePath(of fileURL: URL, within directory: URL) throws -> String {
        let directoryPath = directory.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        guard filePath.hasPrefix(prefix) else {
            throw RenameError.invalidFileName
        }
        return String(filePath.dropFirst(prefix.count))
    }

    private enum RenameError: LocalizedError {
        case invalidFileName
        case destinationAlreadyExists(String)

        var errorDescription: String? {
            switch self {
            case .invalidFileName:
                "The title doesn't produce a valid file name."
            case .destinationAlreadyExists(let fileName):
                "A file named \(fileName) already exists. Choose a different title."
            }
        }
    }
}
