import AppKit
import Foundation

struct OAuthClientConfig: Codable, Equatable {
    var clientID: String
    var clientSecret: String
}

private struct StoredToken: Codable {
    var refreshToken: String
    var scopes: [String]?
}

private struct TokenResponse: Decodable {
    let access_token: String
    let expires_in: Int
    let refresh_token: String?
    let scope: String?
}

private struct OAuthErrorResponse: Decodable {
    let error: String
    let error_description: String?
}

/// Google sign-in for an installed app: system browser + loopback redirect + PKCE.
/// The refresh token lives in the Keychain; access tokens are kept in memory only.
@MainActor
final class GoogleAuth: ObservableObject {
    static let tasksScope = "https://www.googleapis.com/auth/tasks"
    /// Read-only Tasks access, for the optional MCP sign-in that recovers scheduled times.
    static let tasksReadonlyScope = "https://www.googleapis.com/auth/tasks.readonly"
    /// Read-only list of calendars (names and ids), used to link widget events to Google Calendar.
    static let calendarListScope = "https://www.googleapis.com/auth/calendar.calendarlist.readonly"
    static let scope = [tasksScope, calendarListScope].joined(separator: " ")

    @Published private(set) var clientConfig: OAuthClientConfig?
    @Published private(set) var isSignedIn: Bool
    /// Scopes the user actually granted (Google lets them untick some on the consent screen).
    @Published private(set) var grantedScopes: Set<String>
    var hasCalendarListAccess: Bool { grantedScopes.contains(Self.calendarListScope) }

    /// Keychain accounts and requested scope: the MCP sign-in is a second instance
    /// with its own client, token and read-only scope, fully separate from the main one.
    private let clientKey: String
    private let tokenKey: String
    private let requestedScope: String
    private let legacyGrantedScopes: Set<String>

    private var refreshToken: String?
    private var accessToken: String?
    private var accessTokenExpiry = Date.distantPast
    private var activeServer: LoopbackServer?

    init(clientKey: String = "oauth-client", tokenKey: String = "oauth-token",
         scope: String = GoogleAuth.scope, legacyGrantedScopes: Set<String> = [GoogleAuth.tasksScope]) {
        self.clientKey = clientKey
        self.tokenKey = tokenKey
        requestedScope = scope
        self.legacyGrantedScopes = legacyGrantedScopes
        clientConfig = Keychain.get(OAuthClientConfig.self, for: clientKey)
        let stored = Keychain.get(StoredToken.self, for: tokenKey)
        refreshToken = stored?.refreshToken
        // Tokens from before scopes were recorded only ever had the legacy access.
        grantedScopes = Set(stored?.scopes ?? (stored == nil ? [] : Array(legacyGrantedScopes)))
        isSignedIn = refreshToken != nil
    }

    func saveClientConfig(_ config: OAuthClientConfig) {
        let cleaned = OAuthClientConfig(
            clientID: config.clientID.trimmingCharacters(in: .whitespacesAndNewlines),
            clientSecret: config.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard cleaned != clientConfig else { return }
        signOut() // tokens belong to the previous client
        Keychain.put(cleaned, for: clientKey)
        clientConfig = cleaned
    }

    func signIn() async throws {
        guard let config = clientConfig, !config.clientID.isEmpty, !config.clientSecret.isEmpty else {
            throw BridgeError.missingClientConfig
        }
        activeServer?.cancel()
        let server = try LoopbackServer()
        activeServer = server
        defer { if activeServer === server { activeServer = nil } }

        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)"
        let verifier = PKCE.randomString()
        let state = PKCE.randomString()

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: requestedScope),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
        ]
        NSWorkspace.shared.open(components.url!)

        let timeout = Task {
            try await Task.sleep(for: .seconds(300))
            server.cancel()
        }
        defer { timeout.cancel() }

        let callback = try await server.waitForCallback()
        let items = callback.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        if let error = value("error") { throw BridgeError.oauth(error) }
        guard value("state") == state, let code = value("code") else {
            throw BridgeError.oauth("risposta non valida dal browser")
        }

        let token = try await tokenRequest([
            "code": code,
            "client_id": config.clientID,
            "client_secret": config.clientSecret,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
        guard let newRefreshToken = token.refresh_token else {
            throw BridgeError.oauth("Google non ha restituito un refresh token")
        }
        refreshToken = newRefreshToken
        grantedScopes = Set((token.scope ?? requestedScope).split(separator: " ").map(String.init))
        Keychain.put(StoredToken(refreshToken: newRefreshToken, scopes: Array(grantedScopes)), for: tokenKey)
        store(token)
        isSignedIn = true
        NSApp.activate()
    }

    func signOut() {
        if let token = refreshToken {
            // Best effort: revoke the grant on Google's side too.
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("token=\(token.formURLEncoded)".utf8)
            URLSession.shared.dataTask(with: request).resume()
        }
        refreshToken = nil
        accessToken = nil
        accessTokenExpiry = .distantPast
        grantedScopes = []
        Keychain.put(Optional<StoredToken>.none, for: tokenKey)
        isSignedIn = false
    }

    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let accessToken, Date() < accessTokenExpiry { return accessToken }
        guard let config = clientConfig else { throw BridgeError.missingClientConfig }
        guard let refreshToken else { throw BridgeError.notSignedIn }
        do {
            let token = try await tokenRequest([
                "client_id": config.clientID,
                "client_secret": config.clientSecret,
                "refresh_token": refreshToken,
                "grant_type": "refresh_token",
            ])
            store(token)
            return token.access_token
        } catch BridgeError.oauth(let code) where code.hasPrefix("invalid_grant") {
            signOut()
            throw BridgeError.sessionExpired
        }
    }

    private func store(_ token: TokenResponse) {
        accessToken = token.access_token
        accessTokenExpiry = Date().addingTimeInterval(TimeInterval(token.expires_in - 60))
    }

    private func tokenRequest(_ form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.formURLEncoded)" }.joined(separator: "&").utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if let error = try? JSONDecoder().decode(OAuthErrorResponse.self, from: data) {
                let detail = error.error_description.map { " (\($0))" } ?? ""
                throw BridgeError.oauth(error.error + detail)
            }
            throw BridgeError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }
}
