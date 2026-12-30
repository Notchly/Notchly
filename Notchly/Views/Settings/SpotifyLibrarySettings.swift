import SwiftUI

struct SpotifyLibrarySettings: View {
    @ObservedObject private var library = SpotifyLibrary.shared
    @State private var clientID = ""

    private var trimmedClientID: String {
        clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Section {
            if library.clientID == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("""
                        Add a heart to the player to save or remove songs. With Spotify Premium, create a personal \
                        Web API app in the [Spotify Dashboard](https://developer.spotify.com/dashboard) \
                        with this redirect URI.
                        """)
                    Text(SpotifyLibraryAPI.redirect)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)

                HStack {
                    TextField("Public client ID", text: $clientID)
                        .textFieldStyle(.roundedBorder)
                    if library.busy {
                        ProgressView().controlSize(.small)
                    }
                    Button("Connect Spotify") {
                        library.connect(clientID: trimmedClientID)
                    }
                    .disabled(trimmedClientID.isEmpty || library.busy)
                }
            } else {
                LabeledContent {
                    if library.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Disconnect") { library.disconnect() }
                    }
                } label: {
                    Text("Connected")
                    Text("Use the heart in the expanded player to add or remove a track from Liked Songs.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let message = library.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Spotify Likes")
        } footer: {
            if library.clientID == nil {
                Text("""
                    Never enter a client secret. Spotify asks for library read and modify access. \
                    The refresh token stays in Keychain.
                    """)
            }
        }
    }
}
