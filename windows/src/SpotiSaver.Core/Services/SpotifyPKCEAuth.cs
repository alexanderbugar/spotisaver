using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Web;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Services;

public sealed class SpotifyAuthException : Exception
{
    public bool IsCancelled { get; }

    public SpotifyAuthException(string message, bool isCancelled = false) : base(message)
    {
        IsCancelled = isCancelled;
    }
}

/// <summary>
/// Handles OAuth 2.0 Authorization Code with PKCE over an explicit IPv4 loopback listener
/// (http://127.0.0.1:43821/callback, with ephemeral port fallback), requiring no Client Secret.
/// </summary>
public sealed class SpotifyPKCEAuth
{
    public const string RequiredScopes = "user-top-read user-library-read";

    private readonly HttpClient _http;
    private CancellationTokenSource? _activeCts;

    public SpotifyPKCEAuth(HttpClient? httpClient = null)
    {
        _http = httpClient ?? new HttpClient();
    }

    public void Cancel()
    {
        try
        {
            _activeCts?.Cancel();
        }
        catch
        {
            // Ignore cancellation race.
        }
    }

    public async Task<SpotifyTokens> AuthorizeAsync(string clientId, CancellationToken externalToken = default)
    {
        var trimmedId = (clientId ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(trimmedId))
            throw new SpotifyAuthException("Couldn't start Spotify sign-in. Enter your Spotify Client ID first.");

        Cancel();
        using var linkedCts = CancellationTokenSource.CreateLinkedTokenSource(externalToken);
        _activeCts = linkedCts;
        var ct = linkedCts.Token;

        var verifier = GenerateRandomBase64Url(64);
        var challenge = ComputeCodeChallenge(verifier);
        var state = GenerateRandomBase64Url(24);

        var (listener, port) = StartLoopbackListener(SpotiSaverConfig.DefaultRedirectPort);
        try
        {
            var redirectUri = $"http://127.0.0.1:{port}/callback";
            var query = HttpUtility.ParseQueryString(string.Empty);
            query["client_id"] = trimmedId;
            query["response_type"] = "code";
            query["redirect_uri"] = redirectUri;
            query["scope"] = RequiredScopes;
            query["state"] = state;
            query["code_challenge_method"] = "S256";
            query["code_challenge"] = challenge;
            query["show_dialog"] = "true";

            var authUrl = $"https://accounts.spotify.com/authorize?{query}";

            Process.Start(new ProcessStartInfo
            {
                FileName = authUrl,
                UseShellExecute = true
            });

            var (code, returnedState) = await WaitForCallbackAsync(listener, ct);
            if (!string.Equals(returnedState, state, StringComparison.Ordinal))
                throw new SpotifyAuthException("Couldn't verify the Spotify sign-in response. Try signing in again.");

            var tokens = await ExchangeCodeAsync(code, verifier, redirectUri, trimmedId, ct);
            TokenStore.Save(tokens);
            return tokens;
        }
        catch (OperationCanceledException)
        {
            throw new SpotifyAuthException("Spotify sign-in was cancelled.", isCancelled: true);
        }
        finally
        {
            listener.Stop();
            if (ReferenceEquals(_activeCts, linkedCts))
                _activeCts = null;
        }
    }

    public async Task<SpotifyTokens> RefreshAsync(SpotifyTokens tokens, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(tokens.RefreshToken))
        {
            TokenStore.Clear();
            throw new SpotifyAuthException("Couldn't refresh your Spotify session: missing refresh token. Sign in again to reconnect.");
        }

        using var content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token",
            ["refresh_token"] = tokens.RefreshToken,
            ["client_id"] = tokens.ClientId
        });

        using var response = await _http.PostAsync("https://accounts.spotify.com/api/token", content, ct);
        var body = await response.Content.ReadAsStringAsync(ct);

        if (!response.IsSuccessStatusCode)
        {
            var detail = ExtractAuthError(body) ?? $"HTTP {(int)response.StatusCode}.";
            if (response.StatusCode is HttpStatusCode.BadRequest or HttpStatusCode.Unauthorized)
                TokenStore.Clear();

            throw new SpotifyAuthException($"Couldn't refresh your Spotify session: {detail} Sign in again to reconnect.");
        }

        var decoded = JsonSerializer.Deserialize<TokenResponse>(body)
            ?? throw new SpotifyAuthException("Couldn't parse Spotify token refresh response.");

        var updated = new SpotifyTokens
        {
            AccessToken = decoded.AccessToken,
            RefreshToken = decoded.RefreshToken ?? tokens.RefreshToken,
            ExpiresAt = DateTimeOffset.UtcNow.AddSeconds(decoded.ExpiresIn),
            Scope = decoded.Scope ?? tokens.Scope,
            ClientId = tokens.ClientId
        };
        TokenStore.Save(updated);
        return updated;
    }

    private async Task<SpotifyTokens> ExchangeCodeAsync(
        string code,
        string verifier,
        string redirectUri,
        string clientId,
        CancellationToken ct)
    {
        using var content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["client_id"] = clientId,
            ["grant_type"] = "authorization_code",
            ["code"] = code,
            ["redirect_uri"] = redirectUri,
            ["code_verifier"] = verifier
        });

        using var response = await _http.PostAsync("https://accounts.spotify.com/api/token", content, ct);
        var body = await response.Content.ReadAsStringAsync(ct);

        if (!response.IsSuccessStatusCode)
        {
            var detail = ExtractAuthError(body) ?? $"HTTP {(int)response.StatusCode}.";
            throw new SpotifyAuthException($"Couldn't complete Spotify sign-in: {detail}");
        }

        var decoded = JsonSerializer.Deserialize<TokenResponse>(body)
            ?? throw new SpotifyAuthException("Couldn't parse Spotify token response.");

        return new SpotifyTokens
        {
            AccessToken = decoded.AccessToken,
            RefreshToken = decoded.RefreshToken,
            ExpiresAt = DateTimeOffset.UtcNow.AddSeconds(decoded.ExpiresIn),
            Scope = decoded.Scope ?? RequiredScopes,
            ClientId = clientId
        };
    }

    private static (TcpListener Listener, int Port) StartLoopbackListener(int preferredPort)
    {
        int[] ports = [preferredPort, 0];
        Exception? lastError = null;

        foreach (var candidate in ports)
        {
            try
            {
                var listener = new TcpListener(IPAddress.Loopback, candidate);
                listener.Start();
                var boundPort = ((IPEndPoint)listener.LocalEndpoint).Port;
                return (listener, boundPort);
            }
            catch (Exception ex)
            {
                lastError = ex;
            }
        }

        throw new SpotifyAuthException($"Couldn't open the local callback listener ({lastError?.Message ?? "127.0.0.1 bind failed"}).");
    }

    private static async Task<(string Code, string State)> WaitForCallbackAsync(TcpListener listener, CancellationToken ct)
    {
        while (true)
        {
            using var client = await listener.AcceptTcpClientAsync(ct);
            using var stream = client.GetStream();

            var buffer = new byte[16384];
            var bytesRead = await stream.ReadAsync(buffer, ct);
            if (bytesRead <= 0)
                continue;

            var requestText = Encoding.UTF8.GetString(buffer, 0, bytesRead);
            var firstLine = requestText.Split("\r\n", 2, StringSplitOptions.None)[0];
            var parts = firstLine.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length < 2)
            {
                await SendHttpResponseAsync(stream, "400 Bad Request", "Invalid Request", "Return to SpotiSaver and try again.", ct);
                continue;
            }

            if (!Uri.TryCreate($"http://127.0.0.1{parts[1]}", UriKind.Absolute, out var uri) ||
                !string.Equals(uri.AbsolutePath, "/callback", StringComparison.Ordinal))
            {
                await SendHttpResponseAsync(stream, "404 Not Found", "Not Found", "Return to SpotiSaver.", ct);
                continue;
            }

            var query = HttpUtility.ParseQueryString(uri.Query);
            var error = query["error"];
            if (!string.IsNullOrEmpty(error))
            {
                await SendHttpResponseAsync(
                    stream,
                    "200 OK",
                    "Sign-in cancelled",
                    $"Spotify returned \"{WebUtility.HtmlEncode(error)}\". You can close this tab and return to SpotiSaver.",
                    ct);
                throw new SpotifyAuthException($"Couldn't sign in to Spotify ({error}).");
            }

            var code = query["code"];
            var state = query["state"];
            if (!string.IsNullOrEmpty(code) && !string.IsNullOrEmpty(state))
            {
                await SendHttpResponseAsync(
                    stream,
                    "200 OK",
                    "Connected to SpotiSaver",
                    "You can close this tab and return to SpotiSaver.",
                    ct);
                return (code, state);
            }

            await SendHttpResponseAsync(
                stream,
                "400 Bad Request",
                "Missing code",
                "Spotify didn't return an authorization code. Try again from SpotiSaver.",
                ct);
        }
    }

    private static async Task SendHttpResponseAsync(
        NetworkStream stream,
        string status,
        string title,
        string detail,
        CancellationToken ct)
    {
        var html = $$"""
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>{{title}}</title>
        <style>
          body { font-family: "Segoe UI Variable", "Segoe UI", sans-serif; background: #0c0c0f; color: #f5f5f7;
                 display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; }
          .card { background: #18181d; border: 1px solid rgba(255,255,255,0.1); border-radius: 12px;
                  padding: 28px 32px; max-width: 420px; text-align: center; box-shadow: 0 20px 50px rgba(0,0,0,0.45); }
          h1 { font-size: 18px; font-weight: 600; margin: 0 0 8px; }
          p { font-size: 14px; color: rgba(255,255,255,0.72); margin: 0; line-height: 1.45; }
        </style>
        </head>
        <body><div class="card"><h1>{{title}}</h1><p>{{detail}}</p></div></body>
        </html>
        """;

        var bodyBytes = Encoding.UTF8.GetBytes(html);
        var header = $"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {bodyBytes.Length}\r\nConnection: close\r\n\r\n";
        var headerBytes = Encoding.UTF8.GetBytes(header);

        await stream.WriteAsync(headerBytes, ct);
        await stream.WriteAsync(bodyBytes, ct);
        await stream.FlushAsync(ct);
    }

    private static string GenerateRandomBase64Url(int byteCount)
    {
        var bytes = RandomNumberGenerator.GetBytes(byteCount);
        return Base64UrlEncode(bytes);
    }

    private static string ComputeCodeChallenge(string verifier)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(verifier));
        return Base64UrlEncode(hash);
    }

    private static string Base64UrlEncode(byte[] bytes) =>
        Convert.ToBase64String(bytes)
            .Replace('+', '-')
            .Replace('/', '_')
            .TrimEnd('=');

    private static string? ExtractAuthError(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.TryGetProperty("error_description", out var desc) && desc.ValueKind == JsonValueKind.String)
                return desc.GetString();
            if (doc.RootElement.TryGetProperty("error", out var err) && err.ValueKind == JsonValueKind.String)
                return err.GetString();
        }
        catch
        {
            // Ignore non-JSON error payloads.
        }
        return null;
    }

    private sealed class TokenResponse
    {
        [JsonPropertyName("access_token")]
        public string AccessToken { get; set; } = string.Empty;

        [JsonPropertyName("token_type")]
        public string TokenType { get; set; } = string.Empty;

        [JsonPropertyName("scope")]
        public string? Scope { get; set; }

        [JsonPropertyName("expires_in")]
        public int ExpiresIn { get; set; }

        [JsonPropertyName("refresh_token")]
        public string? RefreshToken { get; set; }
    }
}
