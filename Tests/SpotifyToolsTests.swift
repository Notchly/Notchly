import Foundation

enum SpotifyToolsTests {
    static func run() async throws {
        try authorization()
        try library()
        print("Spotify login request and library action checks passed.")
    }

    private static func authorization() throws {
        typealias API = SpotifyLibraryAPI
        let client = String(repeating: "b", count: 32)
        let auth = try API.Authorization(clientID: client)
        let next = try API.Authorization(clientID: client)
        precondition(auth.url != next.url)
        precondition((try? API.Authorization(clientID: "")) == nil)
        let query = URLComponents(url: auth.url, resolvingAgainstBaseURL: false)!.queryItems!
        let state = query.first { $0.name == "state" }!.value!
        precondition(query.first { $0.name == "scope" }?.value == "user-library-read user-library-modify")
        precondition(query.first { $0.name == "code_challenge_method" }?.value == "S256")
        precondition(query.first { $0.name == "code_challenge" }?.value?.utf8.count == 43)
        precondition(!auth.url.absoluteString.contains("code_verifier"))

        let url = URL(string: API.redirect + "?state=\(state)&code=unit%2Btest%26code")!
        let request = try auth.exchange(callback: url)
        precondition(request.httpMethod == "POST")
        precondition(request.url?.absoluteString == "https://accounts.spotify.com/api/token")
        let fields = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(fields.contains("code=unit%2Btest%26code") && fields.contains("code_verifier="))
        precondition(!fields.contains("client_secret"))
        precondition((try? next.exchange(callback: url)) == nil)
        for bad in [
            "wrong://callback?state=\(state)&code=a",
            API.redirect + "?state=\(state)&error=denied&code=a",
            API.redirect + "?state=\(state)&code=a&code=b",
            API.redirect + "?state=\(state)&code=a&state=\(state)",
            API.redirect + "?code=a"
        ] {
            precondition((try? auth.exchange(callback: URL(string: bad)!)) == nil)
        }
        let refresh = try API.refresh(clientID: client, refreshToken: "a&b")
        let body = String(decoding: refresh.httpBody!, as: UTF8.self)
        precondition(body.contains("refresh_token=a%26b") && body.contains("client_id=\(client)"))
        let token = try JSONDecoder().decode(API.Token.self, from: Data(#"{"access_token":"a","expires_in":3600}"#.utf8))
        precondition(token.refreshToken == nil && token.accessToken == "a")
    }

    private static func library() throws {
        typealias Action = SpotifyLibraryAPI.Action
        let track = String(repeating: "b", count: 22)
        for (action, method) in [(Action.check, "GET"), (.save, "PUT"), (.remove, "DELETE")] {
            let request = try action.request(trackID: track, bearer: "test")
            precondition(request.httpMethod == method)
            precondition(request.url?.host == "api.spotify.com")
            precondition(request.url?.path == (action == .check ? "/v1/me/library/contains" : "/v1/me/library"))
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
            precondition(request.url?.query?.removingPercentEncoding == "uris=spotify:track:" + track)
            precondition((try? action.request(trackID: track + "&extra", bearer: "test")) == nil)
        }
        precondition((try? Action.check.saved(response: Data("[true]".utf8))) == true)
        precondition((try? Action.check.saved(response: Data("[false]".utf8))) == false)
        precondition((try? Action.check.saved(response: Data("[]".utf8))) == nil)
        precondition((try? Action.check.saved(response: Data("[true,false]".utf8))) == nil)
    }
}
