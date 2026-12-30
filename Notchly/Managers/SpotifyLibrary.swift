import AppKit
import AuthenticationServices
import Combine
import Security

@MainActor
final class SpotifyLibrary: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SpotifyLibrary()
    private static let clientKey = "spotifyLibraryClientID"
    private let access = SpotifyAccess()
    private var browser: ASWebAuthenticationSession?
    private weak var presentingWindow: NSWindow?
    private var mutation: Task<Void, Never>?

    @Published private(set) var clientID = UserDefaults.standard.string(forKey: clientKey)
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var status: Status = .loading

    enum Status {
        case loading
        case saved(String, Bool)
        case failed(String, String)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        presentingWindow ?? NSApp.keyWindow ?? ASPresentationAnchor()
    }

    func connect(clientID: String) {
        guard !busy, self.clientID == nil else { return }
        message = nil
        do {
            let flow = try SpotifyLibraryAPI.Authorization(clientID: clientID)
            let browser = ASWebAuthenticationSession(url: flow.url, callback: .customScheme(SpotifyLibraryAPI.scheme)) {
                [weak self] url, _ in
                Task { @MainActor in
                    guard let self else { return }
                    defer {
                        self.browser = nil
                        self.busy = false
                    }
                    guard let url else {
                        self.message = "Spotify sign-in was cancelled or failed."
                        return
                    }
                    do {
                        try await self.access.signIn(flow.exchange(callback: url), clientID: clientID)
                        UserDefaults.standard.set(clientID, forKey: Self.clientKey)
                        self.clientID = clientID
                    } catch {
                        self.message = error.localizedDescription
                    }
                }
            }
            presentingWindow = NSApp.keyWindow
            browser.presentationContextProvider = self
            self.browser = browser
            busy = true
            guard browser.start() else {
                self.browser = nil
                busy = false
                throw SpotifyLibraryAPI.Failure.configuration
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func disconnect() {
        guard let clientID, !busy else { return }
        busy = true
        message = nil
        mutation?.cancel()
        UserDefaults.standard.removeObject(forKey: Self.clientKey)
        self.clientID = nil
        status = .loading
        Task {
            defer { busy = false }
            do {
                try await access.signOut(clientID)
            } catch {
                message = "Disconnected. Could not remove the Spotify refresh token from Keychain."
            }
        }
    }

    func check(_ track: String) async {
        guard let clientID, !busy else { return }
        status = .loading
        // Avoid querying Spotify for every track during a rapid skip.
        try? await Task.sleep(for: .milliseconds(260))
        await mutation?.value
        guard !Task.isCancelled, self.clientID == clientID, !busy else { return }
        await update(.check, track: track, clientID: clientID)
    }

    func toggle(_ track: String) {
        guard let clientID, !busy, mutation == nil, case let .saved(id, saved) = status, id == track else { return }
        status = .loading
        // Complete the exact tapped track even if the player closes or the track changes.
        mutation = Task {
            defer { mutation = nil }
            await update(saved ? .remove : .save, track: track, clientID: clientID)
        }
    }

    private func update(_ action: SpotifyLibraryAPI.Action, track: String, clientID: String) async {
        do {
            let saved = try await access.perform(action, track: track, clientID: clientID)
            guard !Task.isCancelled, self.clientID == clientID else { return }
            status = .saved(track, saved)
        } catch {
            guard !Task.isCancelled, self.clientID == clientID else { return }
            status = .failed(track, error.localizedDescription)
        }
    }
}

/// Keep only the refresh token in Keychain. All Keychain I/O runs off the UI actor.
private actor SpotifyAccess {
    private typealias API = SpotifyLibraryAPI
    private var token: (clientID: String, value: String, expiry: Date)?
    private var refreshing: Task<Void, Error>?
    private var retryAfter = Date.distantPast
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()

    func signIn(_ request: URLRequest, clientID: String) async throws {
        let data = try await send(request)
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(API.Token.self, from: data)
        guard !result.accessToken.isEmpty else { throw API.Failure.authorization }
        if let refresh = result.refreshToken, !refresh.isEmpty {
            let query = keychain(clientID)
            let attributes = [kSecValueData as String: Data(refresh.utf8)]
            var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw API.Failure.keychain }
        } else if refreshing == nil {
            throw API.Failure.authorization
        }
        token = (clientID, result.accessToken, Date().addingTimeInterval(Double(result.expiresIn) - 60))
    }

    func signOut(_ clientID: String) throws {
        refreshing?.cancel()
        refreshing = nil
        token = nil
        retryAfter = .distantPast
        let result = SecItemDelete(keychain(clientID) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw API.Failure.keychain }
    }

    private func keychain(_ clientID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "xyz.notchly.spotify.refresh",
         kSecAttrAccount as String: clientID]
    }

    private func refresh(_ clientID: String) async throws {
        if let refreshing { return try await refreshing.value }
        var query = keychain(clientID)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { throw API.Failure.authorization }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { throw API.Failure.keychain }
        let request = try API.refresh(clientID: clientID, refreshToken: value)
        let task = Task { try await self.signIn(request, clientID: clientID) }
        refreshing = task
        defer { refreshing = nil }
        try await task.value
    }

    func perform(_ action: SpotifyLibraryAPI.Action, track: String, clientID: String) async throws -> Bool {
        if token?.clientID != clientID || (token?.expiry ?? .distantPast) <= Date() {
            try await refresh(clientID)
        }
        try Task.checkCancellation()
        guard let token, token.clientID == clientID else { throw API.Failure.authorization }
        let request = try action.request(trackID: track, bearer: token.value)
        let data = try await send(request)
        return try action.saved(response: data)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        guard retryAfter <= Date() else { throw API.Failure.rateLimit }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw API.Failure.request }
        switch http.statusCode {
        case 200: return data
        case 429:
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 30
            retryAfter = Date().addingTimeInterval(seconds)
            throw API.Failure.rateLimit
        case 400, 401, 403:
            token = nil
            throw API.Failure.authorization
        default: throw API.Failure.request
        }
    }

    private nonisolated final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
