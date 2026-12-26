import SwiftUI

struct SpotifyConnectionView: View {
    @EnvironmentObject private var spotify: SpotifyWebAPIService

    var body: some View {
        Form {
            Section {
                if spotify.clientID == nil {
                    Label(
                        "Spotify playlist import is currently unavailable.",
                        systemImage: "exclamationmark.circle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else if spotify.isAuthorized {
                    Label("Spotify account connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)

                    Button("Disconnect Spotify", role: .destructive) {
                        spotify.signOut()
                    }
                } else {
                    Button {
                        Task {
                            do {
                                try await spotify.authorize()
                            } catch {
                                spotify.errorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            if spotify.isAuthenticating {
                                ProgressView().padding(.trailing, 6)
                            }
                            Label("Connect Spotify", systemImage: "person.badge.key.fill")
                        }
                    }
                    .disabled(spotify.isAuthenticating || spotify.clientID == nil)
                }

                if let error = spotify.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Spotify Playlist Import")
            } footer: {
                Text("Spotify authorization is used only to read playlist and album track metadata through the official Web API. Songs continue to play in Spotify's official embed or app.")
            }
        }
        .navigationTitle("Spotify Connection")
        .navigationBarTitleDisplayMode(.inline)
    }
}
