import AppKit
import CryptoKit
import Foundation
import Network
import SpotiSaverCore

enum SpotifyAuthError: LocalizedError {
    case missingClientID
    case listenerFailed(String)
    case cancelled
    case stateMismatch
    case authorizationDenied(String)
    case tokenExchangeFailed(String)
    case refreshFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Couldn’t start Spotify sign-in. Enter your Spotify Client ID first."
        case .listenerFailed(let detail):
            return "Couldn’t open the local callback listener (\(detail))."
        case .cancelled:
            return "Spotify sign-in was cancelled."
        case .stateMismatch:
            return "Couldn’t verify the Spotify sign-in response. Try signing in again."
        case .authorizationDenied(let reason):
            return "Couldn’t sign in to Spotify (\(reason))."
        case .tokenExchangeFailed(let detail):
            return "Couldn’t complete Spotify sign-in: \(detail)"
        case .refreshFailed(let detail):
            return "Couldn’t refresh your Spotify session: \(detail) Sign in again to reconnect."
        }
    }
}

/// Handles OAuth 2.0 Authorization Code with PKCE over an explicit IPv4 loopback callback
/// (`http://127.0.0.1:43821/callback`), requiring no Client Secret.
@MainActor
final class SpotifyPKCEAuth {
    static let requiredScopes = "user-top-read user-library-read"

    private var activeListener: NWListener?
    private var activeContinuation: CheckedContinuation<(code: String, state: String), Error>?

    func cancel() {
        activeListener?.cancel()
        activeListener = nil
        if let continuation = activeContinuation {
            activeContinuation = nil
            continuation.resume(throwing: SpotifyAuthError.cancelled)
        }
    }

    func authorize(clientID: String) async throws -> SpotifyTokens {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw SpotifyAuthError.missingClientID }

        cancel()

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = Self.generateState()

        let (listener, port) = try await startLoopbackListener()
        activeListener = listener

        let redirectURI = "http://127.0.0.1:\(port)/callback"

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: Self.requiredScopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "show_dialog", value: "true")
        ]

        guard let authURL = components.url else {
            cancel()
            throw SpotifyAuthError.tokenExchangeFailed("invalid authorization URL")
        }

        let callbackResult: (code: String, state: String) = try await withCheckedThrowingContinuation { continuation in
            self.activeContinuation = continuation
            NSWorkspace.shared.open(authURL)
        }

        activeListener?.cancel()
        activeListener = nil

        guard callbackResult.state == state else {
            throw SpotifyAuthError.stateMismatch
        }

        let tokens = try await exchangeCode(
            code: callbackResult.code,
            verifier: verifier,
            redirectURI: redirectURI,
            clientID: trimmedID
        )
        try KeychainTokenStore.save(tokens)
        return tokens
    }

    func refresh(tokens: SpotifyTokens) async throws -> SpotifyTokens {
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else {
            KeychainTokenStore.clear()
            throw SpotifyAuthError.refreshFailed("missing refresh token.")
        }

        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: tokens.clientID)
        ]
        request.httpBody = bodyComponents.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyAuthError.refreshFailed("unexpected network response.")
        }

        guard (200...299).contains(http.statusCode) else {
            let detail = Self.extractAuthError(from: data) ?? "HTTP \(http.statusCode)."
            if http.statusCode == 400 || http.statusCode == 401 {
                KeychainTokenStore.clear()
            }
            throw SpotifyAuthError.refreshFailed(detail)
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        let updated = SpotifyTokens(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken ?? refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expiresIn)),
            scope: decoded.scope ?? tokens.scope,
            clientID: tokens.clientID
        )
        try KeychainTokenStore.save(updated)
        return updated
    }

    private func exchangeCode(code: String, verifier: String, redirectURI: String, clientID: String) async throws -> SpotifyTokens {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = bodyComponents.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SpotifyAuthError.tokenExchangeFailed("unexpected network response.")
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = Self.extractAuthError(from: data) ?? "HTTP \(http.statusCode)."
            throw SpotifyAuthError.tokenExchangeFailed(detail)
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        return SpotifyTokens(
            accessToken: decoded.accessToken,
            refreshToken: decoded.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(decoded.expiresIn)),
            scope: decoded.scope ?? Self.requiredScopes,
            clientID: clientID
        )
    }

    func startLoopbackListener(preferredPort: UInt16 = SpotiSaverConfig.defaultRedirectPort) async throws -> (NWListener, UInt16) {
        // Try the registered port first, then fall back to an ephemeral loopback port (allowed by PKCE).
        let candidates: [NWEndpoint.Port] = [NWEndpoint.Port(rawValue: preferredPort), .any].compactMap { $0 }
        var lastError: Error?

        for candidatePort in candidates {
            do {
                let result = try await bindLoopbackListener(port: candidatePort)
                return result
            } catch {
                lastError = error
            }
        }
        throw SpotifyAuthError.listenerFailed(lastError?.localizedDescription ?? "could not bind 127.0.0.1")
    }

    private func bindLoopbackListener(port: NWEndpoint.Port) async throws -> (NWListener, UInt16) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: port
        )

        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            throw SpotifyAuthError.listenerFailed(error.localizedDescription)
        }

        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                self?.handleLoopbackConnection(connection)
            }
        }

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            @MainActor final class BindState {
                var continuation: CheckedContinuation<UInt16, Error>?
                init(_ continuation: CheckedContinuation<UInt16, Error>) {
                    self.continuation = continuation
                }
            }
            let box = BindState(continuation)
            listener.stateUpdateHandler = { state in
                MainActor.assumeIsolated {
                    guard let cont = box.continuation else { return }
                    switch state {
                    case .ready:
                        box.continuation = nil
                        if let actualPort = listener.port?.rawValue, actualPort > 0 {
                            cont.resume(returning: actualPort)
                        } else {
                            listener.cancel()
                            cont.resume(throwing: SpotifyAuthError.listenerFailed("listener became ready with port 0"))
                        }
                    case .failed(let err):
                        box.continuation = nil
                        listener.cancel()
                        cont.resume(throwing: SpotifyAuthError.listenerFailed(err.localizedDescription))
                    case .cancelled:
                        box.continuation = nil
                        cont.resume(throwing: SpotifyAuthError.cancelled)
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
        }

        listener.stateUpdateHandler = nil
        return (listener, boundPort)
    }

    private func handleLoopbackConnection(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            Task { @MainActor in
                guard let self else {
                    connection.cancel()
                    return
                }
                guard let data, let requestText = String(data: data, encoding: .utf8),
                      let requestLine = requestText.split(separator: "\r\n").first else {
                    self.sendHTTPResponse(connection: connection, status: "400 Bad Request", title: "Invalid Request", detail: "Return to SpotiSaver and try again.")
                    return
                }

                let parts = requestLine.split(separator: " ")
                guard parts.count >= 2 else {
                    self.sendHTTPResponse(connection: connection, status: "400 Bad Request", title: "Invalid Request", detail: "Return to SpotiSaver and try again.")
                    return
                }

                let rawTarget = String(parts[1])
                guard let urlComponents = URLComponents(string: "http://127.0.0.1\(rawTarget)"),
                      urlComponents.path == "/callback" else {
                    self.sendHTTPResponse(connection: connection, status: "404 Not Found", title: "Not Found", detail: "Return to SpotiSaver.")
                    return
                }

                let queryItems = urlComponents.queryItems ?? []
                if let errorValue = queryItems.first(where: { $0.name == "error" })?.value {
                    self.sendHTTPResponse(
                        connection: connection,
                        status: "200 OK",
                        title: "Sign-in cancelled",
                        detail: "Spotify returned “\(errorValue)”. You can close this tab and return to SpotiSaver."
                    )
                    if let continuation = self.activeContinuation {
                        self.activeContinuation = nil
                        continuation.resume(throwing: SpotifyAuthError.authorizationDenied(errorValue))
                    }
                    return
                }

                if let code = queryItems.first(where: { $0.name == "code" })?.value,
                   let state = queryItems.first(where: { $0.name == "state" })?.value {
                    self.sendHTTPResponse(
                        connection: connection,
                        status: "200 OK",
                        title: "Connected to SpotiSaver",
                        detail: "You can close this tab and return to SpotiSaver."
                    )
                    if let continuation = self.activeContinuation {
                        self.activeContinuation = nil
                        continuation.resume(returning: (code: code, state: state))
                    }
                } else {
                    self.sendHTTPResponse(
                        connection: connection,
                        status: "400 Bad Request",
                        title: "Missing code",
                        detail: "Spotify didn’t return an authorization code. Try again from SpotiSaver."
                    )
                }
            }
        }
    }

    private func sendHTTPResponse(connection: NWConnection, status: String, title: String, detail: String) {
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(title)</title>
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #0c0c0f; color: #f5f5f7;
                 display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; }
          .card { background: #18181d; border: 1px solid rgba(255,255,255,0.1); border-radius: 16px;
                  padding: 28px 32px; max-width: 420px; text-align: center; box-shadow: 0 20px 50px rgba(0,0,0,0.45); }
          h1 { font-size: 18px; font-weight: 600; margin: 0 0 8px; }
          p { font-size: 14px; color: rgba(255,255,255,0.72); margin: 0; line-height: 1.45; }
        </style>
        </head>
        <body><div class="card"><h1>\(title)</h1><p>\(detail)</p></div></body>
        </html>
        """
        let bodyData = Data(html.utf8)
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(response.utf8)
        payload.append(bodyData)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    private static func generateState() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private static func extractAuthError(from data: Data) -> String? {
        struct OAuthErrorBody: Decodable {
            let error: String?
            let errorDescription: String?
            enum CodingKeys: String, CodingKey {
                case error
                case errorDescription = "error_description"
            }
        }
        guard let parsed = try? JSONDecoder().decode(OAuthErrorBody.self, from: data) else { return nil }
        return parsed.errorDescription ?? parsed.error
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let tokenType: String
        let scope: String?
        let expiresIn: Int
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case tokenType = "token_type"
            case scope
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
