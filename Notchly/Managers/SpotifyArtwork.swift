import AppKit
import Combine
import ScriptingBridge

/// Spotify's playback notification and the system Now Playing update can arrive in either order.
@MainActor
final class SpotifyArtwork: NSObject {
    nonisolated struct Track: Equatable, Sendable {
        let title: String
        let artist: String
        let album: String

        func matches(_ other: Track) -> Bool {
            func normalized(_ value: String) -> String {
                value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            let title = normalized(title)
            let artist = normalized(artist)
            let album = normalized(album)
            return !title.isEmpty && title == normalized(other.title)
                && !artist.isEmpty && artist == normalized(other.artist)
                && (album.isEmpty || other.album.isEmpty || album == normalized(other.album))
        }
    }

    nonisolated struct Playback: Sendable {
        let track: Track
        let id: String

        init?(_ info: [AnyHashable: Any]?) {
            guard let title = info?["Name"] as? String,
                  let artist = info?["Artist"] as? String,
                  let uri = info?["Track ID"] as? String,
                  let id = Self.trackID(in: uri) else { return nil }
            self.track = Track(title: title, artist: artist, album: info?["Album"] as? String ?? "")
            self.id = id
        }

        static func trackID(in uri: String) -> String? {
            guard uri.hasPrefix("spotify:track:") else { return nil }
            let id = String(uri.dropFirst("spotify:track:".count))
            guard id.utf8.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                return nil
            }
            return id
        }
    }

    nonisolated struct Request: Equatable, Sendable {
        let track: Track
        let direct: Bool
        var id: String?
        var url: URL?
    }

    // Cache decoded covers by verified Spotify ID only. Return trips should
    // neither flash a video frame nor need another request to the CDN.
    private final class CachedCover {
        let images: PreparedArtworkImages
        init(_ images: PreparedArtworkImages) { self.images = images }
    }
    private let covers = NSCache<NSString, CachedCover>()
    var onTrackID: ((String?) -> Void)?

    typealias DirectMetadata = (url: URL?, id: String?)
    private let resolve: (Track) async -> DirectMetadata?
    private let load: (Request) async -> PreparedArtworkImages?
    private var notificationRevision = 0
    private var onCover: ((Track, PreparedArtworkImages) -> Void)?
    private var settingsObservation: AnyCancellable?
    private var track: Track?
    private var playback: Playback?
    private var enabled = false
    private var direct = false
    private var request: Request?
    private var task: Task<Void, Never>?
    private var retryAfter: ContinuousClock.Instant?

    var isResolving: Bool { task != nil }

    init(
        resolve: @escaping (Track) async -> DirectMetadata? = SpotifyCoverLoader.directMetadata,
        load: @escaping (Request) async -> PreparedArtworkImages? = SpotifyCoverLoader.load
    ) {
        self.resolve = resolve
        self.load = load
        covers.countLimit = 12
        covers.totalCostLimit = 24 * 1024 * 1024
    }

    deinit {
        task?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func start(settings: SettingsManager, onCover: @escaping (Track, PreparedArtworkImages) -> Void) {
        self.onCover = onCover
        settingsObservation = settings.$showMusic.combineLatest(settings.$enableSpotifyAppleScriptControl)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] enabled, direct in
                self?.enabled = enabled
                self?.direct = direct
                self?.refresh()
            }
        // The menu bar app is normally inactive, even while its player is visible.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playbackChanged), name: .init("com.spotify.client.PlaybackStateChanged"),
            object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        settingsObservation = nil
        onCover = nil
        playback = nil
        select(nil)
        onTrackID = nil
        covers.removeAllObjects()
    }

    func select(_ track: Track?) {
        guard self.track != track else { return }
        self.track = track
        refresh()
    }

    @objc func playbackChanged(_ notification: Notification) {
        notificationRevision &+= 1
        playback = Playback(notification.userInfo)
        // A notification for the next track can precede its Now Playing metadata.
        if let track, playback?.track.matches(track) == true {
            refresh()
        } else {
            // Do not allow a heart click on a stale ID mid-skip.
            onTrackID?(nil)
        }
    }

    private var nextRequest: Request? {
        guard enabled, let track, !track.title.isEmpty, !track.artist.isEmpty else { return nil }
        let id = playback?.track.matches(track) == true ? playback?.id : nil
        guard direct || id != nil else { return nil }
        return Request(track: track, direct: direct, id: id)
    }

    private func refresh() {
        let next = nextRequest
        onTrackID?(next?.id)
        if next == request {
            guard let retryAfter, ContinuousClock.now >= retryAfter else { return }
        }
        task?.cancel()
        task = nil
        retryAfter = nil
        request = next
        guard let next else { return }
        if let id = next.id, let cached = covers.object(forKey: id as NSString) {
            onCover?(next.track, cached.images)
            return
        }
        let revision = notificationRevision
        task = Task { [weak self, resolve, load] in
            // Coalesce rapid skips and let both metadata sources catch up.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            var resolved = next
            if next.direct, let metadata = await resolve(next.track) {
                guard !Task.isCancelled, self?.request == next else { return }
                // On startup Spotify may already be playing and never send a
                // notification for this song. A matching direct read can fill the gap.
                if next.id == nil, let id = metadata.id, self?.notificationRevision == revision {
                    resolved.id = id
                    self?.onTrackID?(id)
                }
                if metadata.id == nil || metadata.id == resolved.id {
                    resolved.url = metadata.url
                }
            }
            guard !Task.isCancelled else { return }
            let cover: PreparedArtworkImages?
            if next.id == nil, let id = resolved.id, let cached = self?.covers.object(forKey: id as NSString) {
                cover = cached.images
            } else {
                cover = await load(resolved)
            }
            guard !Task.isCancelled, let self, self.request == next else { return }
            self.task = nil
            if let cover {
                if let id = resolved.id {
                    let image = cover.wallpaperImage
                    self.covers.setObject(CachedCover(cover), forKey: id as NSString,
                                          cost: image.bytesPerRow * image.height)
                }
                self.onCover?(next.track, cover)
            } else {
                // A later playback event can retry a transient failure without polling.
                self.retryAfter = .now + .seconds(10)
            }
        }
    }
}

nonisolated enum SpotifyCoverLoader {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 5
        return URLSession(configuration: configuration)
    }()

    @concurrent
    static func load(_ request: SpotifyArtwork.Request) async -> PreparedArtworkImages? {
        if let url = request.url, let cover = await download(url) {
            return cover
        }
        // Only send the exact Spotify track ID back to Spotify. Never search by title or artist.
        guard !Task.isCancelled, let id = request.id,
              let url = URL(string: "https://open.spotify.com/oembed?url=https%3A%2F%2Fopen.spotify.com%2Ftrack%2F\(id)"),
              let data = await fetch(url, limit: 64 * 1024),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
              let cover = coverURL(metadata.thumbnailURL) else { return nil }
        return await download(cover)
    }

    private struct Metadata: Decodable {
        let thumbnailURL: String
        enum CodingKeys: String, CodingKey {
            case thumbnailURL = "thumbnail_url"
        }
    }

    @concurrent
    static func directMetadata(for track: SpotifyArtwork.Track) async -> (url: URL?, id: String?)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first,
              let spotify = SBApplication(processIdentifier: app.processIdentifier) else { return nil }
        spotify.timeout = 60 // Apple event ticks, one second
        guard spotify.responds(to: NSSelectorFromString("currentTrack")),
              let current = spotify.value(forKey: "currentTrack") as? SBObject,
              ["name", "artist", "album"].allSatisfy({ current.responds(to: NSSelectorFromString($0)) }),
              let title = current.value(forKey: "name") as? String,
              let artist = current.value(forKey: "artist") as? String,
              track.matches(.init(title: title, artist: artist, album: current.value(forKey: "album") as? String ?? "")),
              !Task.isCancelled else { return nil }

        func read(_ keys: [String]) -> String? {
            guard let key = keys.first(where: { current.responds(to: NSSelectorFromString($0)) }) else { return nil }
            return current.value(forKey: key) as? String
        }
        let id = read(["spotifyUrl", "spotifyURL"]).flatMap(SpotifyArtwork.Playback.trackID)
        let url = read(["artworkUrl", "artworkURL", "coverURL"]).flatMap(coverURL)
        guard !Task.isCancelled, current.value(forKey: "name") as? String == title,
              current.value(forKey: "artist") as? String == artist else { return nil }
        return (url, id)
    }

    static func coverURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host == "i.scdn.co",
              url.port == nil, url.user == nil, url.password == nil, url.path.hasPrefix("/image/") else { return nil }
        return url
    }

    private static func download(_ url: URL) async -> PreparedArtworkImages? {
        guard let data = await fetch(url, limit: 4 * 1024 * 1024) else { return nil }
        return ArtworkImageProcessor.prepare(data: data, requireSquare: true)
    }

    private static func fetch(_ url: URL, limit: Int) async -> Data? {
        guard !Task.isCancelled, let (data, response) = try? await session.data(from: url),
              !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
              response.url == url, data.count <= limit else { return nil }
        return data
    }
}
