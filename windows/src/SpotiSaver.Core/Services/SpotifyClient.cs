using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Web;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Services;

public enum SpotifyApiErrorKind
{
    NotAuthenticated,
    BadRequest,
    Unauthorized,
    Forbidden,
    NotFound,
    QuotaExceeded,
    RateLimited,
    ServerError,
    DecodingFailed
}

public sealed class SpotifyApiException : Exception
{
    public SpotifyApiErrorKind Kind { get; }

    public SpotifyApiException(SpotifyApiErrorKind kind, string message) : base(message)
    {
        Kind = kind;
    }
}

/// <summary>
/// Strictly implements only endpoints confirmed in Spotify's Personal tier OpenAPI specification
/// (open-api-schema-personal.yaml), with quota-safe 429 handling and automatic PKCE token refresh.
/// </summary>
public sealed class SpotifyClient
{
    private readonly SpotifyPKCEAuth _auth;
    private readonly HttpClient _http;

    public bool QuotaExceededTripped { get; private set; }

    public SpotifyClient(SpotifyPKCEAuth auth, HttpClient? httpClient = null)
    {
        _auth = auth;
        _http = httpClient ?? new HttpClient();
    }

    public void ResetQuotaTrip() => QuotaExceededTripped = false;

    /// <summary>GET /v1/me</summary>
    public Task<SpotifyProfile> FetchCurrentUserProfileAsync(CancellationToken ct = default) =>
        GetAsync<SpotifyProfile>("/v1/me", null, ct);

    /// <summary>GET /v1/me/top/tracks</summary>
    public async Task<List<SpotifyTrackObject>> FetchTopTracksAsync(
        SpotifyTimeRange timeRange,
        int maxItems,
        CancellationToken ct = default)
    {
        var results = new List<SpotifyTrackObject>();
        var offset = 0;
        var cap = Math.Clamp(maxItems, 1, 100);

        while (results.Count < cap)
        {
            var limit = Math.Min(50, cap - results.Count);
            var page = await GetAsync<PageResponse<SpotifyTrackObject>>("/v1/me/top/tracks", new Dictionary<string, string>
            {
                ["time_range"] = timeRange.ToApiValue(),
                ["limit"] = limit.ToString(),
                ["offset"] = offset.ToString()
            }, ct);

            results.AddRange(page.Items);
            if (page.Items.Count < limit || string.IsNullOrEmpty(page.Next))
                break;
            offset += page.Items.Count;
        }

        return results;
    }

    /// <summary>GET /v1/me/albums</summary>
    public async Task<List<SpotifyAlbumSimple>> FetchSavedAlbumsAsync(int maxItems, CancellationToken ct = default)
    {
        var results = new List<SpotifyAlbumSimple>();
        var offset = 0;
        var cap = Math.Clamp(maxItems, 1, 300);

        while (results.Count < cap)
        {
            var limit = Math.Min(50, cap - results.Count);
            var page = await GetAsync<PageResponse<SavedAlbumWrapper>>("/v1/me/albums", new Dictionary<string, string>
            {
                ["limit"] = limit.ToString(),
                ["offset"] = offset.ToString()
            }, ct);

            results.AddRange(page.Items.Where(i => i.Album is not null).Select(i => i.Album!));
            if (page.Items.Count < limit || string.IsNullOrEmpty(page.Next))
                break;
            offset += page.Items.Count;
        }

        return results;
    }

    /// <summary>GET /v1/me/tracks</summary>
    public async Task<List<SpotifyTrackObject>> FetchLikedTracksAsync(int maxItems, CancellationToken ct = default)
    {
        var results = new List<SpotifyTrackObject>();
        var offset = 0;
        var cap = Math.Clamp(maxItems, 1, 300);

        while (results.Count < cap)
        {
            var limit = Math.Min(50, cap - results.Count);
            var page = await GetAsync<PageResponse<SavedTrackWrapper>>("/v1/me/tracks", new Dictionary<string, string>
            {
                ["limit"] = limit.ToString(),
                ["offset"] = offset.ToString()
            }, ct);

            results.AddRange(page.Items.Where(i => i.Track is not null).Select(i => i.Track!));
            if (page.Items.Count < limit || string.IsNullOrEmpty(page.Next))
                break;
            offset += page.Items.Count;
        }

        return results;
    }

    /// <summary>GET /v1/tracks?ids=... (batch up to 50 IDs per request)</summary>
    public async Task<List<SpotifyTrackObject>> FetchTracksAsync(IEnumerable<string> ids, CancellationToken ct = default)
    {
        var uniqueIds = ids.Where(id => !string.IsNullOrWhiteSpace(id)).Distinct(StringComparer.Ordinal).ToList();
        var collected = new List<SpotifyTrackObject>();

        for (var i = 0; i < uniqueIds.Count; i += 50)
        {
            var batch = uniqueIds.Skip(i).Take(50);
            var response = await GetAsync<ManyTracksResponse>("/v1/tracks", new Dictionary<string, string>
            {
                ["ids"] = string.Join(",", batch)
            }, ct);

            foreach (var track in response.Tracks)
            {
                if (track is not null)
                    collected.Add(track);
            }
        }

        return collected;
    }

    private async Task<SpotifyTokens> GetValidTokensAsync(CancellationToken ct)
    {
        var stored = TokenStore.Load()
            ?? throw new SpotifyApiException(SpotifyApiErrorKind.NotAuthenticated, "Sign in to Spotify before syncing.");

        if (stored.IsExpired)
            return await _auth.RefreshAsync(stored, ct);

        return stored;
    }

    private async Task<T> GetAsync<T>(string path, Dictionary<string, string>? query, CancellationToken ct)
    {
        if (QuotaExceededTripped)
        {
            throw new SpotifyApiException(
                SpotifyApiErrorKind.QuotaExceeded,
                "Spotify Personal app quota exceeded (429 QUOTA_EXCEEDED). SpotiSaver paused requests automatically so your account stays within limits. Try again later.");
        }

        var tokens = await GetValidTokensAsync(ct);
        var refreshedOnce = false;
        var rateLimitRetries = 0;

        while (true)
        {
            var uriBuilder = new UriBuilder("https", "api.spotify.com") { Path = path };
            if (query is { Count: > 0 })
            {
                var q = HttpUtility.ParseQueryString(string.Empty);
                foreach (var kv in query)
                    q[kv.Key] = kv.Value;
                uriBuilder.Query = q.ToString();
            }

            using var request = new HttpRequestMessage(HttpMethod.Get, uriBuilder.Uri);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", tokens.AccessToken);
            request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));

            using var response = await _http.SendAsync(request, ct);
            var body = await response.Content.ReadAsStringAsync(ct);
            var statusCode = (int)response.StatusCode;

            if (statusCode is >= 200 and <= 299)
            {
                try
                {
                    var decoded = JsonSerializer.Deserialize<T>(body);
                    if (decoded is null)
                        throw new SpotifyApiException(SpotifyApiErrorKind.DecodingFailed, "Couldn't read Spotify's response (empty JSON).");
                    return decoded;
                }
                catch (SpotifyApiException)
                {
                    throw;
                }
                catch (Exception ex)
                {
                    throw new SpotifyApiException(SpotifyApiErrorKind.DecodingFailed, $"Couldn't read Spotify's response ({ex.Message}).");
                }
            }

            var (msg, reason) = ParseErrorMessage(body);

            switch (response.StatusCode)
            {
                case HttpStatusCode.BadRequest:
                    throw new SpotifyApiException(SpotifyApiErrorKind.BadRequest, $"Couldn't complete Spotify request: {msg}");

                case HttpStatusCode.Unauthorized:
                    if (!refreshedOnce)
                    {
                        refreshedOnce = true;
                        try
                        {
                            tokens = await _auth.RefreshAsync(tokens, ct);
                            continue;
                        }
                        catch
                        {
                            throw new SpotifyApiException(SpotifyApiErrorKind.Unauthorized, "Your Spotify session expired. Sign in again to reconnect.");
                        }
                    }
                    throw new SpotifyApiException(SpotifyApiErrorKind.Unauthorized, "Your Spotify session expired. Sign in again to reconnect.");

                case HttpStatusCode.Forbidden:
                    var detailSuffix = string.IsNullOrEmpty(msg) ? "" : $" ({msg})";
                    throw new SpotifyApiException(
                        SpotifyApiErrorKind.Forbidden,
                        $"Spotify declined the request (403). Make sure your account is on the app's User Management allowlist, the app owner has Spotify Premium, and required permissions were granted.{detailSuffix}");

                case HttpStatusCode.NotFound:
                    throw new SpotifyApiException(SpotifyApiErrorKind.NotFound, $"Couldn't find the requested Spotify resource: {msg}");

                case HttpStatusCode.TooManyRequests:
                    if (string.Equals(reason, "QUOTA_EXCEEDED", StringComparison.OrdinalIgnoreCase))
                    {
                        QuotaExceededTripped = true;
                        throw new SpotifyApiException(
                            SpotifyApiErrorKind.QuotaExceeded,
                            "Spotify Personal app quota exceeded (429 QUOTA_EXCEEDED). SpotiSaver paused requests automatically so your account stays within limits. Try again later.");
                    }

                    var retryAfter = 3;
                    if (response.Headers.RetryAfter?.Delta is { } delta)
                        retryAfter = Math.Max(1, (int)Math.Ceiling(delta.TotalSeconds));

                    if (rateLimitRetries < 2 && retryAfter <= 15)
                    {
                        rateLimitRetries++;
                        await Task.Delay(TimeSpan.FromSeconds(retryAfter), ct);
                        continue;
                    }

                    throw new SpotifyApiException(
                        SpotifyApiErrorKind.RateLimited,
                        $"Spotify rate-limited requests (429). Wait about {retryAfter}s and try again.");

                default:
                    var suffix = string.IsNullOrEmpty(msg) ? "" : $": {msg}";
                    throw new SpotifyApiException(
                        SpotifyApiErrorKind.ServerError,
                        $"Spotify returned a temporary server error ({statusCode}){suffix}. Try again shortly.");
            }
        }
    }

    private static (string Message, string? Reason) ParseErrorMessage(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.TryGetProperty("error", out var err) && err.ValueKind == JsonValueKind.Object)
            {
                var message = err.TryGetProperty("message", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() ?? "" : "";
                var reason = err.TryGetProperty("reason", out var r) && r.ValueKind == JsonValueKind.String ? r.GetString() : null;
                return (message, reason);
            }
        }
        catch
        {
            // Ignore malformed JSON.
        }
        return ("", null);
    }

    private sealed class PageResponse<TItem>
    {
        [JsonPropertyName("items")]
        public List<TItem> Items { get; set; } = [];

        [JsonPropertyName("next")]
        public string? Next { get; set; }

        [JsonPropertyName("total")]
        public int Total { get; set; }
    }

    private sealed class SavedAlbumWrapper
    {
        [JsonPropertyName("album")]
        public SpotifyAlbumSimple? Album { get; set; }
    }

    private sealed class SavedTrackWrapper
    {
        [JsonPropertyName("track")]
        public SpotifyTrackObject? Track { get; set; }
    }

    private sealed class ManyTracksResponse
    {
        [JsonPropertyName("tracks")]
        public List<SpotifyTrackObject?> Tracks { get; set; } = [];
    }
}
