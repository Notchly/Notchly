import CryptoKit
import Foundation

/// Spotify's PKCE flow uses a public client ID and a fresh verifier, never a client secret.
nonisolated enum SpotifyLibraryAPI {
    static let scheme = "xyz.notchly.spotify"
    static let redirect = scheme + "://callback"

    enum Failure: LocalizedError {
        case configuration, callback, authorization, keychain, rateLimit, request

        var errorDescription: String? {
            switch self {
            case .configuration: "Check your Spotify client ID and redirect URI."
            case .callback: "Spotify sign-in could not be verified. Please try again."
            case .authorization: "Reconnect Spotify in Now Playing settings."
            case .keychain: "Allow Keychain access to store Spotify authorization."
            case .rateLimit: "Spotify is busy. Please try again later."
            case .request: "Spotify could not confirm the library request."
            }
        }
    }

    struct Authorization {
        let clientID: String
        let url: URL
        private let state: String
        private let verifier: String

        init(clientID: String) throws {
            guard clientID.utf8.count == 32, clientID.allSatisfy(\.isHexDigit) else {
                throw Failure.configuration
            }
            self.clientID = clientID
            let random = { Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }) }
            verifier = Self.base64URL(random())
            state = Self.base64URL(random())
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            let parameters = [
                "client_id": clientID, "response_type": "code", "redirect_uri": redirect,
                "scope": "user-library-read user-library-modify", "state": state,
                "code_challenge": challenge, "code_challenge_method": "S256"
            ]
            guard let url = URL(string: "https://accounts.spotify.com/authorize?" + form(parameters)) else {
                throw Failure.configuration
            }
            self.url = url
        }

        func exchange(callback: URL) throws -> URLRequest {
            guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  components.scheme == scheme, components.host == "callback", components.path.isEmpty,
                  components.port == nil, components.user == nil, components.password == nil, components.fragment == nil,
                  let items = components.queryItems, !items.contains(where: { $0.name == "error" }),
                  items.filter({ $0.name == "state" }).map(\.value) == [state] else { throw Failure.callback }
            let codes = items.filter { $0.name == "code" }
            guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else { throw Failure.callback }
            return try tokenRequest([
                "client_id": clientID, "grant_type": "authorization_code", "code": code,
                "redirect_uri": redirect, "code_verifier": verifier
            ])
        }

        private static func base64URL(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
    }

    struct Token: Decodable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: Int

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
        }
    }

    static func refresh(clientID: String, refreshToken: String) throws -> URLRequest {
        try tokenRequest(["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken])
    }

    private static func tokenRequest(_ parameters: [String: String]) throws -> URLRequest {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { throw Failure.configuration }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form(parameters).utf8)
        return request
    }

    private static func form(_ fields: [String: String]) -> String {
        fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&")
    }

    enum Action {
        case check, save, remove

        func request(trackID: String, bearer: String) throws -> URLRequest {
            guard trackID.utf8.count == 22,
                  trackID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw Failure.request }
            let endpoint = "https://api.spotify.com/v1/me/library" + (self == .check ? "/contains" : "")
            guard let url = URL(string: endpoint + "?" + form(["uris": "spotify:track:" + trackID])) else {
                throw Failure.request
            }
            var request = URLRequest(url: url)
            request.httpMethod = switch self {
            case .check: "GET"
            case .save: "PUT"
            case .remove: "DELETE"
            }
            request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
            return request
        }

        func saved(response data: Data) throws -> Bool {
            guard self == .check else { return self == .save }
            guard let flags = try? JSONDecoder().decode([Bool].self, from: data),
                  flags.count == 1, let saved = flags.first else { throw Failure.request }
            return saved
        }
    }
}
