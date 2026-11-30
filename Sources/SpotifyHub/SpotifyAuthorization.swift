import CryptoKit
import Foundation
import Security

enum StandaloneFailure: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct SpotifyAuthorizationRequest {
    static let redirect = "http://127.0.0.1:8765/callback"
    static let scopes = "streaming user-read-email user-read-private user-read-playback-state user-modify-playback-state user-library-read"
    let clientID: String
    let state: String
    let verifier: String

    init(clientID: String) throws {
        self.clientID = clientID
        state = try Self.random()
        verifier = try Self.random()
    }

    var url: URL {
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")!
        parts.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))
        ]
        return parts.url!
    }

    func code(from callback: URLComponents) throws -> String {
        let items = callback.queryItems ?? []
        let states = items.filter { $0.name == "state" }
        guard callback.path == "/callback", states.count == 1, states[0].value == state else {
            throw StandaloneFailure.message("Spotify authorization returned an invalid state.")
        }
        if items.contains(where: { $0.name == "error" }) {
            throw StandaloneFailure.message("Spotify authorization was declined. Choose Authorize Spotify to retry.")
        }
        let codes = items.filter { $0.name == "code" }
        guard codes.count == 1, let code = codes[0].value, !code.isEmpty else {
            throw StandaloneFailure.message("Spotify did not return an authorization code.")
        }
        return code
    }

    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw StandaloneFailure.message("Could not generate a secure authorization challenge.")
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

actor SpotifyTokens {
    private struct Response: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    private let clientID: String
    private let session = URLSession(configuration: .ephemeral)
    private var current: (value: String, expiration: Date)?
    private var refreshing: Task<String, Error>?

    init(clientID: String) { self.clientID = clientID }

    func exchange(code: String, verifier: String) async throws {
        _ = try await request([
            ("grant_type", "authorization_code"), ("code", code),
            ("redirect_uri", SpotifyAuthorizationRequest.redirect), ("code_verifier", verifier)
        ])
    }

    func accessToken(rejecting rejected: String? = nil) async throws -> String {
        if let rejected, current?.value == rejected { current = nil }
        if let current, current.expiration.timeIntervalSinceNow > 60 { return current.value }
        if let refreshing { return try await refreshing.value }
        let task = Task {
            let refresh = try self.savedRefreshToken()
            return try await self.request([("grant_type", "refresh_token"), ("refresh_token", refresh)])
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.spotifyhub.standalone",
         kSecAttrAccount as String: clientID]
    }

    private func savedRefreshToken() throws -> String {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecItemNotFound {
            throw StandaloneFailure.message("Authorize your Spotify Premium account to continue.")
        }
        guard result == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw StandaloneFailure.message("Spotify credentials could not be read from Keychain (\(result)).")
        }
        return value
    }

    private func save(_ token: String) throws {
        let value = [kSecValueData as String: Data(token.utf8)]
        var result = SecItemUpdate(keychainQuery as CFDictionary, value as CFDictionary)
        if result == errSecItemNotFound {
            var item = keychainQuery
            item[kSecValueData as String] = Data(token.utf8)
            result = SecItemAdd(item as CFDictionary, nil)
        }
        guard result == errSecSuccess else {
            throw StandaloneFailure.message("Spotify credentials could not be saved in Keychain (\(result)).")
        }
    }

    private func request(_ fields: [(String, String)]) async throws -> String {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = (fields + [("client_id", clientID)]).map { URLQueryItem(name: $0.0, value: $0.1) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw StandaloneFailure.message("Spotify authorization failed (HTTP \(status)). Check the Client ID and redirect URI or authorize again.")
        }
        let credentials = try JSONDecoder().decode(Response.self, from: data)
        if let refresh = credentials.refresh_token { try save(refresh) }
        current = (credentials.access_token, Date().addingTimeInterval(Double(credentials.expires_in)))
        return credentials.access_token
    }
}
