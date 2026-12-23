import Foundation
import SpotiSaverCore

enum SpotifyAPIError: LocalizedError {
    case notAuthenticated
    case badRequest(String)
    case unauthorized
    case forbidden(String)
    case notFound(String)
    case quotaExceeded
    case rateLimited(retryAfter: Int)
    case serverError(Int, String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return "Sign in to Spotify before syncing."
        case .badRequest(let msg):
            return "Couldn’t complete Spotify request: \(msg)"
        case .unauthorized:
            return "Your Spotify session expired. Sign in again to reconnect."
        case .forbidden(let detail):
            return "Spotify declined the request (403). Make sure your account is on the app’s User Management allowlist, the app owner has Spotify Premium, and required permissions were granted.\(detail.isEmpty ? "" : " (\(detail))")"
        case .notFound(let msg):
            return "Couldn’t find the requested Spotify resource: \(msg)"
        case .quotaExceeded:
            return "Spotify Personal app quota exceeded (429 QUOTA_EXCEEDED). SpotiSaver paused requests automatically so your account stays within limits. Try again later."
        case .rateLimited(let seconds):
            return "Spotify rate-limited requests (429). Wait about \(seconds)s and try again."
        case .serverError(let code, let msg):
            return "Spotify returned a temporary server error (\(code))\(msg.isEmpty ? "" : ": \(msg)"). Try again shortly."
        case .decodingFailed(let detail):
            return "Couldn’t read Spotify’s response (\(detail))."
        }
    }
}

struct SpotifyProfile: Codable, Equatable, Sendable {
    let id: String
    let displayName: String?
    let product: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case product
    }
}

struct SpotifyImage: Codable, Equatable, Sendable {
    let url: String
    let width: Int?
    let height: Int?
}

struct SpotifyArtistSimple: Codable, Equatable, Sendable {
    let id: String?
    let name: String
}

struct SpotifyAlbumSimple: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let images: [SpotifyImage]
    let artists: [SpotifyArtistSimple]

    var preferredArtworkURL: String? {
        // Prefer 640px cover; fall back to largest available.
        if let ideal = images.first(where: { ($0.width ?? 0) >= 500 && ($0.width ?? 0) <= 800 }) {
            return ideal.url
        }
        return images.sorted { ($0.width ?? 0) > ($1.width ?? 0) }.first?.url
    }

    var primaryArtist: String {
        artists.map(\.name).joined(separator: ", ")
    }
}

struct SpotifyTrackObject: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let album: SpotifyAlbumSimple
    let artists: [SpotifyArtistSimple]
}

/// Strictly implements only endpoints confirmed in Spotify's Personal tier OpenAPI specification
/// (`open-api-schema-personal.yaml`), with quota-safe 429 handling and automatic PKCE token refresh.
@MainActor
final class SpotifyClient {
    private let auth: SpotifyPKCEAuth
    private let allowKeychainUI: Bool
    private(set) var quotaExceededTripped = false

    init(auth: SpotifyPKCEAuth, allowKeychainUI: Bool = true) {
        self.auth = auth
        self.allowKeychainUI = allowKeychainUI
    }

    func resetQuotaTrip() {
        quotaExceededTripped = false
    }

    // MARK: - Personal Tier Verified Endpoints

    /// `GET /v1/me`
    func fetchCurrentUserProfile() async throws -> SpotifyProfile {
        try await get(path: "/v1/me", query: [])
    }

    /// `GET /v1/me/top/tracks`
    func fetchTopTracks(timeRange: SpotifyTimeRange, maxItems: Int) async throws -> [SpotifyTrackObject] {
        struct Page: Decodable {
            let items: [SpotifyTrackObject]
            let next: String?
            let total: Int
        }
        var results: [SpotifyTrackObject] = []
        var offset = 0
        let cap = min(max(maxItems, 1), 100) // Spotify's top tracks caps around 50–99 items

        while results.count < cap {
            let limit = min(50, cap - results.count)
            let page: Page = try await get(path: "/v1/me/top/tracks", query: [
                URLQueryItem(name: "time_range", value: timeRange.rawValue),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ])
            results.append(contentsOf: page.items)
            if page.items.count < limit || page.next == nil { break }
            offset += page.items.count
        }
        return results
    }

    /// `GET /v1/me/albums`
    func fetchSavedAlbums(maxItems: Int) async throws -> [SpotifyAlbumSimple] {
        struct SavedAlbum: Decodable { let album: SpotifyAlbumSimple }
        struct Page: Decodable {
            let items: [SavedAlbum]
            let next: String?
            let total: Int
        }
        var results: [SpotifyAlbumSimple] = []
        var offset = 0
        let cap = min(max(maxItems, 1), 300)

        while results.count < cap {
            let limit = min(50, cap - results.count)
            let page: Page = try await get(path: "/v1/me/albums", query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ])
            results.append(contentsOf: page.items.map(\.album))
            if page.items.count < limit || page.next == nil { break }
            offset += page.items.count
        }
        return results
    }

    /// `GET /v1/me/tracks`
    func fetchLikedTracks(maxItems: Int) async throws -> [SpotifyTrackObject] {
        struct SavedTrack: Decodable { let track: SpotifyTrackObject }
        struct Page: Decodable {
            let items: [SavedTrack]
            let next: String?
            let total: Int
        }
        var results: [SpotifyTrackObject] = []
        var offset = 0
        let cap = min(max(maxItems, 1), 300)

        while results.count < cap {
            let limit = min(50, cap - results.count)
            let page: Page = try await get(path: "/v1/me/tracks", query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ])
            results.append(contentsOf: page.items.map(\.track))
            if page.items.count < limit || page.next == nil { break }
            offset += page.items.count
        }
        return results
    }

    /// `GET /v1/tracks?ids=...` (batch up to 50 IDs per request — verified in Personal OpenAPI spec)
    func fetchTracks(ids: [String]) async throws -> [SpotifyTrackObject] {
        struct ManyTracks: Decodable {
            let tracks: [SpotifyTrackObject?]
        }
        let uniqueIDs = Array(NSOrderedSet(array: ids).compactMap { $0 as? String })
        var collected: [SpotifyTrackObject] = []
        var index = 0
        while index < uniqueIDs.count {
            let end = min(index + 50, uniqueIDs.count)
            let batch = uniqueIDs[index..<end]
            let response: ManyTracks = try await get(path: "/v1/tracks", query: [
                URLQueryItem(name: "ids", value: batch.joined(separator: ","))
            ])
            collected.append(contentsOf: response.tracks.compactMap { $0 })
            index = end
        }
        return collected
    }

    // MARK: - Core HTTP Pipeline

    private func validTokens() async throws -> SpotifyTokens {
        guard let stored = KeychainTokenStore.load(allowUI: allowKeychainUI) else {
            throw SpotifyAPIError.notAuthenticated
        }
        if stored.isExpired {
            return try await auth.refresh(tokens: stored)
        }
        return stored
    }

    private func get<T: Decodable>(path: String, query: [URLQueryItem]) async throws -> T {
        if quotaExceededTripped {
            throw SpotifyAPIError.quotaExceeded
        }

        var tokens = try await validTokens()
        var refreshedOnce = false
        var rateLimitRetries = 0

        while true {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.spotify.com"
            components.path = path
            if !query.isEmpty { components.queryItems = query }

            var request = URLRequest(url: components.url!)
            request.httpMethod = "GET"
            request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SpotifyAPIError.serverError(0, "no HTTP response")
            }

            switch http.statusCode {
            case 200...299:
                do {
                    return try JSONDecoder().decode(T.self, from: data)
                } catch {
                    throw SpotifyAPIError.decodingFailed(error.localizedDescription)
                }

            case 400:
                throw SpotifyAPIError.badRequest(Self.parseErrorMessage(data).message)

            case 401:
                if !refreshedOnce {
                    refreshedOnce = true
                    do {
                        tokens = try await auth.refresh(tokens: tokens)
                        continue
                    } catch {
                        throw SpotifyAPIError.unauthorized
                    }
                }
                throw SpotifyAPIError.unauthorized

            case 403:
                throw SpotifyAPIError.forbidden(Self.parseErrorMessage(data).message)

            case 404:
                throw SpotifyAPIError.notFound(Self.parseErrorMessage(data).message)

            case 429:
                let parsed = Self.parseErrorMessage(data)
                if parsed.reason?.uppercased() == "QUOTA_EXCEEDED" {
                    quotaExceededTripped = true
                    throw SpotifyAPIError.quotaExceeded
                }
                let retryAfter = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 3
                if rateLimitRetries < 2 && retryAfter <= 15 {
                    rateLimitRetries += 1
                    try await Task.sleep(for: .seconds(max(1, retryAfter)))
                    continue
                }
                throw SpotifyAPIError.rateLimited(retryAfter: retryAfter)

            default:
                throw SpotifyAPIError.serverError(http.statusCode, Self.parseErrorMessage(data).message)
            }
        }
    }

    private static func parseErrorMessage(_ data: Data) -> (message: String, reason: String?) {
        struct Envelope: Decodable {
            struct Body: Decodable {
                let status: Int?
                let message: String?
                let reason: String?
            }
            let error: Body?
        }
        if let decoded = try? JSONDecoder().decode(Envelope.self, from: data), let err = decoded.error {
            return (err.message ?? "", err.reason)
        }
        return ("", nil)
    }
}
