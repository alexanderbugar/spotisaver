using System.Text.Json.Serialization;

namespace SpotiSaver.Core.Models;

public sealed record SpotifyTokens
{
    [JsonPropertyName("accessToken")]
    public required string AccessToken { get; init; }

    [JsonPropertyName("refreshToken")]
    public string? RefreshToken { get; init; }

    [JsonPropertyName("expiresAt")]
    public DateTimeOffset ExpiresAt { get; init; }

    [JsonPropertyName("scope")]
    public string Scope { get; init; } = string.Empty;

    [JsonPropertyName("clientID")]
    public required string ClientId { get; init; }

    [JsonIgnore]
    public bool IsExpired => DateTimeOffset.UtcNow.AddSeconds(60) >= ExpiresAt;
}

public sealed record SpotifyProfile
{
    [JsonPropertyName("id")]
    public string Id { get; init; } = string.Empty;

    [JsonPropertyName("display_name")]
    public string? DisplayName { get; init; }

    [JsonPropertyName("product")]
    public string? Product { get; init; }
}

public sealed record SpotifyImage
{
    [JsonPropertyName("url")]
    public string Url { get; init; } = string.Empty;

    [JsonPropertyName("width")]
    public int? Width { get; init; }

    [JsonPropertyName("height")]
    public int? Height { get; init; }
}

public sealed record SpotifyArtistSimple
{
    [JsonPropertyName("id")]
    public string? Id { get; init; }

    [JsonPropertyName("name")]
    public string Name { get; init; } = string.Empty;
}

public sealed record SpotifyAlbumSimple
{
    [JsonPropertyName("id")]
    public string Id { get; init; } = string.Empty;

    [JsonPropertyName("name")]
    public string Name { get; init; } = string.Empty;

    [JsonPropertyName("images")]
    public List<SpotifyImage> Images { get; init; } = [];

    [JsonPropertyName("artists")]
    public List<SpotifyArtistSimple> Artists { get; init; } = [];

    [JsonIgnore]
    public string? PreferredArtworkUrl
    {
        get
        {
            var ideal = Images.FirstOrDefault(i => (i.Width ?? 0) >= 500 && (i.Width ?? 0) <= 800);
            if (ideal is not null && !string.IsNullOrWhiteSpace(ideal.Url))
                return ideal.Url;

            return Images
                .OrderByDescending(i => i.Width ?? 0)
                .FirstOrDefault(i => !string.IsNullOrWhiteSpace(i.Url))
                ?.Url;
        }
    }

    [JsonIgnore]
    public string PrimaryArtist => string.Join(", ", Artists.Select(a => a.Name));
}

public sealed record SpotifyTrackObject
{
    [JsonPropertyName("id")]
    public string Id { get; init; } = string.Empty;

    [JsonPropertyName("name")]
    public string Name { get; init; } = string.Empty;

    [JsonPropertyName("album")]
    public SpotifyAlbumSimple Album { get; init; } = new();

    [JsonPropertyName("artists")]
    public List<SpotifyArtistSimple> Artists { get; init; } = [];
}
