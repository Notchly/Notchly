import SwiftUI

struct SpotifyLikeButton: View {
    @ObservedObject var musicManager: MusicManager
    @ObservedObject private var library = SpotifyLibrary.shared
    @State private var retry = 0

    var body: some View {
        if musicManager.currentSource == .spotify, let clientID = library.clientID {
            let track = musicManager.spotifyTrackID
            let control = presentation(for: track)
            Button {
                guard let track, musicManager.spotifyTrackID == track else { return }
                if control.retry {
                    retry &+= 1
                } else {
                    library.toggle(track)
                }
            } label: {
                Image(systemName: control.retry ? "arrow.clockwise" : control.saved ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(control.saved ? Color.accentColor : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(IslandControlButtonStyle())
            .disabled(!control.enabled || library.busy)
            .help(control.label)
            .accessibilityLabel(control.label)
            .task(id: [clientID, track ?? "", String(retry)]) {
                if let track { await library.check(track) }
            }
        }
    }

    private func presentation(for track: String?) -> (label: String, saved: Bool, retry: Bool, enabled: Bool) {
        guard let track else { return ("Waiting for a Spotify track ID. Resume playback or skip.", false, false, false) }
        switch library.status {
        case let .saved(id, saved) where id == track:
            return (saved ? "Remove from Liked Songs" : "Add to Liked Songs", saved, false, true)
        case let .failed(id, message) where id == track:
            return (message + " Click to retry.", false, true, true)
        default:
            return ("Checking Spotify library…", false, false, false)
        }
    }
}
