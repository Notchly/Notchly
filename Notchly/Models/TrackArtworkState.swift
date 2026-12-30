/// Now Playing may send the next title before it replaces the previous image.
struct TrackArtworkState {
    private var previous: String?
    private var candidate: String?
    private var hasSpotifyCover = false
    private(set) var expiry: ContinuousClock.Instant?

    mutating func beginTrack(
        sharesAlbum: Bool, keepingArtwork: Bool = false, now: ContinuousClock.Instant = .now
    ) {
        previous = sharesAlbum ? nil : (candidate ?? previous)
        candidate = nil
        hasSpotifyCover = false
        // A burst of skips must not keep the same old cover on screen indefinitely.
        expiry = keepingArtwork ? (expiry ?? now + .milliseconds(1800)) : nil
    }

    mutating func endTransition() {
        expiry = nil
    }

    mutating func acceptSpotifyCover() {
        hasSpotifyCover = true
    }

    mutating func shouldDecode(_ encoded: String, confirmed: Bool) -> Bool {
        guard !hasSpotifyCover, !encoded.isEmpty, encoded != candidate else { return false }
        // Songs can legitimately share artwork. Accept a repeat after a fresh, matching query.
        guard confirmed || encoded != previous else { return false }
        candidate = encoded
        return true
    }
}
