import AppKit

@MainActor
private func artworkPNG(_ width: Int, _ height: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

@MainActor
func testMusicArtwork() {
    let wide = artworkPNG(3200, 1600).base64EncodedString()
    precondition(ArtworkImageProcessor.prepare(base64: wide, requireSquare: true) == nil)
    let large = ArtworkImageProcessor.prepare(base64: wide)!
    precondition(large.wallpaperImage.width == 1600 && large.wallpaperImage.height == 800)
    precondition(large.displayImage.width == 96 && large.displayImage.height == 48)
    guard let color = large.averageColor else { preconditionFailure("Missing waveform color") }
    precondition(color.red > 0.9 && color.green < 0.1 && color.blue < 0.1)

    let portrait = artworkPNG(32, 64).base64EncodedString()
    precondition(ArtworkImageProcessor.prepare(base64: portrait, requireSquare: true) == nil)
    let small = ArtworkImageProcessor.prepare(base64: portrait)!
    precondition(small.wallpaperImage.width == 32 && small.wallpaperImage.height == 64)
    precondition(small.displayImage === small.wallpaperImage)
    precondition(ArtworkImageProcessor.prepare(base64: "%") == nil)
    precondition(ArtworkImageProcessor.prepare(base64: "bm90IGFuIGltYWdl") == nil)
    print("Music artwork decoding, scaling and color checks passed.")
}

@MainActor
func testArtworkOnSkip() {
    var state = TrackArtworkState()
    precondition(state.shouldDecode("A", confirmed: false))
    precondition(!state.shouldDecode("A", confirmed: false))

    // The title changes one snapshot before the new cover, then gets a higher quality image.
    state.beginTrack(sharesAlbum: false)
    precondition(!state.shouldDecode("A", confirmed: false))
    precondition(state.shouldDecode("B", confirmed: false))
    precondition(state.shouldDecode("B-large", confirmed: false))
    precondition(!state.shouldDecode("A", confirmed: false))
    precondition(!state.shouldDecode("B-large", confirmed: false))

    // A skip with no artwork must not lose track of the last known stale image.
    state.beginTrack(sharesAlbum: false)
    precondition(!state.shouldDecode("", confirmed: false))
    state.beginTrack(sharesAlbum: false)
    precondition(!state.shouldDecode("B-large", confirmed: false))
    precondition(state.shouldDecode("B-large", confirmed: true))
    state.beginTrack(sharesAlbum: true)
    precondition(state.shouldDecode("B-large", confirmed: false))

    // An invalid frame must not throttle a corrected cover. Verified Spotify artwork wins.
    state.beginTrack(sharesAlbum: false)
    precondition(state.shouldDecode("frame", confirmed: false))
    precondition(!state.shouldDecode("frame", confirmed: false))
    precondition(state.shouldDecode("square", confirmed: false))
    state.acceptSpotifyCover()
    precondition(!state.shouldDecode("late", confirmed: false))
    precondition(!state.shouldDecode("late", confirmed: true))
    state.beginTrack(sharesAlbum: false)
    precondition(state.shouldDecode("next", confirmed: false))

    // Missing, repeated or undecodable data must not clear the visible cover or extend its deadline.
    let start = ContinuousClock.now
    state.beginTrack(sharesAlbum: false, keepingArtwork: true, now: start)
    precondition(!state.shouldDecode("", confirmed: false))
    precondition(!state.shouldDecode("next", confirmed: false))
    precondition(state.shouldDecode("invalid", confirmed: false))
    precondition(state.expiry == start + .milliseconds(1800))
    state.beginTrack(sharesAlbum: false, keepingArtwork: true, now: start + .seconds(1))
    precondition(state.expiry == start + .milliseconds(1800))
    precondition(state.shouldDecode("corrected", confirmed: true))
    state.endTransition()
    precondition(state.expiry == nil)
    state.beginTrack(sharesAlbum: false, keepingArtwork: true, now: start + .seconds(2))
    precondition(state.expiry == start + .milliseconds(3800))
    state.beginTrack(sharesAlbum: false, keepingArtwork: false)
    precondition(state.expiry == nil)
    print("Artwork replacement, priority and bounded retention across skips passed.")
}

@MainActor
func testSpotifyArtwork() async throws {
    typealias Track = SpotifyArtwork.Track
    let cover = ArtworkImageProcessor.prepare(data: artworkPNG(256, 256), requireSquare: true)!
    precondition(cover.displayImage.width == 96 && cover.wallpaperImage.height == 256)
    let first = Track(title: "First", artist: "Example", album: "Record")
    let skipped = Track(title: "Skipped", artist: "Example", album: "Record")
    let last = Track(title: "Last", artist: "Example", album: "Record")
    let missing = Track(title: "Missing", artist: "Example", album: "Record")
    let id = String(repeating: "A", count: 22)
    func event(_ track: Track, _ id: String) -> Notification {
        Notification(name: .init("SyntheticPlayback"), userInfo: [
            "Track ID": "spotify:track:\(id)", "Name": track.title, "Artist": track.artist, "Album": track.album
        ])
    }

    precondition(first.matches(.init(title: " FIRST ", artist: "example", album: "")))
    precondition(!first.matches(.init(title: "First", artist: "Different", album: "Record")))
    precondition(!first.matches(.init(title: "First", artist: "Example", album: "Remastered")))
    for uri in ["spotify:episode:\(id)", "spotify:track:short", "spotify:track:\(id.dropLast())/"] {
        precondition(SpotifyArtwork.Playback(["Name": "First", "Artist": "Example", "Track ID": uri]) == nil)
    }
    precondition(SpotifyCoverLoader.coverURL("https://i.scdn.co/image/abc") != nil)
    for url in ["http://i.scdn.co/image/abc", "https://i.scdn.co.example.org/image/abc",
                "https://user@i.scdn.co/image/abc", "https://i.scdn.co/video/abc"] {
        precondition(SpotifyCoverLoader.coverURL(url) == nil)
    }

    let defaults = UserDefaults.standard
    let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
    defaults.setVolatileDomain(["showMusic": true, "enableSpotifyAppleScriptControl": false],
                               forName: UserDefaults.argumentDomain)
    let settings = SettingsManager()
    var requests: [SpotifyArtwork.Request] = []
    var delivered: [Track] = []
    var cancelled = false
    let artwork = SpotifyArtwork(load: { request in
        requests.append(request)
        if request.track == skipped {
            try? await Task.sleep(for: .seconds(30))
            cancelled = Task.isCancelled
            // Still return an image to exercise rejection of late responses.
        }
        return request.track == missing ? nil : cover
    })
    var trackID: String?
    artwork.onTrackID = { trackID = $0 }
    artwork.start(settings: settings) { track, _ in delivered.append(track) }
    DistributedNotificationCenter.default().removeObserver(artwork)
    defer { artwork.stop() }

    func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Artwork request timed out", line: line)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // Notification first, including duplicates before and after completion.
    artwork.playbackChanged(event(first, id))
    precondition(!artwork.isResolving)
    artwork.select(first)
    artwork.playbackChanged(event(first, id))
    try await waitUntil { !artwork.isResolving }
    artwork.playbackChanged(event(first, id))
    precondition(!artwork.isResolving && delivered == [first])
    precondition(trackID == id)
    precondition(requests == [.init(track: first, direct: false, id: id)])

    // Metadata first. Ignore a stale notification, then switch during an active load.
    artwork.select(skipped)
    precondition(trackID == nil)
    artwork.playbackChanged(event(first, id))
    precondition(!artwork.isResolving)
    artwork.playbackChanged(event(skipped, String(repeating: "B", count: 22)))
    precondition(trackID == String(repeating: "B", count: 22))
    try await waitUntil { requests.count == 2 }
    artwork.playbackChanged(event(last, String(repeating: "C", count: 22)))
    artwork.select(last)
    try await waitUntil { cancelled && !artwork.isResolving }
    precondition(delivered == [first, last])

    let failure = event(missing, String(repeating: "D", count: 22))
    artwork.select(missing)
    artwork.playbackChanged(failure)
    try await waitUntil { !artwork.isResolving }
    artwork.playbackChanged(failure)
    precondition(!artwork.isResolving && delivered == [first, last])
    precondition(requests.map(\.track) == [first, skipped, last, missing])
    // A repeat should use the existing verified cover synchronously.
    artwork.playbackChanged(event(first, id))
    artwork.select(first)
    precondition(!artwork.isResolving && trackID == id)
    precondition(requests.count == 4 && delivered == [first, last, first])
    artwork.playbackChanged(event(last, String(repeating: "C", count: 22)))
    precondition(trackID == nil)
    defaults.setVolatileDomain(["showMusic": true, "enableSpotifyAppleScriptControl": true],
                               forName: UserDefaults.argumentDomain)
    let directSettings = SettingsManager()
    var startupRequest: SpotifyArtwork.Request?
    let direct = SpotifyArtwork(resolve: { _ in (nil, id) }, load: { request in
        startupRequest = request
        return nil
    })
    direct.onTrackID = { trackID = $0 }
    direct.start(settings: directSettings) { _, _ in preconditionFailure("Missing artwork") }
    DistributedNotificationCenter.default().removeObserver(direct)
    direct.select(first)
    try await waitUntil { !direct.isResolving }
    precondition(startupRequest?.id == id && trackID == id)
    direct.stop()
    precondition(trackID == nil)
    print("Spotify artwork validation, delivery order, deduplication, cancellation and failure checks passed.")
}
