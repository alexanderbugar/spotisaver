using System.Text.Json;
using System.Text.Json.Serialization;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Models;

public sealed record ArtworkRecord
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }

    [JsonPropertyName("albumID")]
    public required string AlbumId { get; init; }

    [JsonPropertyName("albumName")]
    public required string AlbumName { get; init; }

    [JsonPropertyName("artistName")]
    public required string ArtistName { get; init; }

    [JsonPropertyName("trackName")]
    public string? TrackName { get; init; }

    [JsonPropertyName("imageURL")]
    public required string ImageUrl { get; init; }

    [JsonPropertyName("localFilename")]
    public required string LocalFilename { get; init; }

    [JsonPropertyName("source")]
    public MusicSourceMode Source { get; init; }

    [JsonPropertyName("playCount")]
    public int? PlayCount { get; init; }

    [JsonPropertyName("msPlayed")]
    public long? MsPlayed { get; init; }
}

public sealed record ArtworkManifest
{
    [JsonPropertyName("updatedAt")]
    public DateTimeOffset UpdatedAt { get; init; } = DateTimeOffset.UtcNow;

    [JsonPropertyName("sourceDescription")]
    public string SourceDescription { get; init; } = string.Empty;

    [JsonPropertyName("items")]
    public List<ArtworkRecord> Items { get; init; } = [];

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public static ArtworkManifest Load()
    {
        try
        {
            if (!File.Exists(SpotiSaverStorage.ManifestPath))
                return new ArtworkManifest();

            var json = File.ReadAllText(SpotiSaverStorage.ManifestPath);
            return JsonSerializer.Deserialize<ArtworkManifest>(json, JsonOptions) ?? new ArtworkManifest();
        }
        catch
        {
            return new ArtworkManifest();
        }
    }

    public void Save()
    {
        SpotiSaverStorage.EnsureDirectoriesExist();
        var json = JsonSerializer.Serialize(this, JsonOptions);
        SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.ManifestPath, json);
        SpotiSaverStorage.SignalUpdated();
    }
}

/// <summary>
/// Persisted on-device aggregation of imported Spotify Extended Streaming History files.
/// </summary>
public sealed record HistoryIndex
{
    public sealed record TrackEntry
    {
        [JsonPropertyName("trackID")]
        public required string TrackId { get; init; }

        [JsonPropertyName("trackName")]
        public required string TrackName { get; init; }

        [JsonPropertyName("artistName")]
        public required string ArtistName { get; init; }

        [JsonPropertyName("albumName")]
        public required string AlbumName { get; init; }

        [JsonPropertyName("playCount")]
        public int PlayCount { get; init; }

        [JsonPropertyName("msPlayed")]
        public long MsPlayed { get; init; }
    }

    public sealed record AlbumGroup
    {
        [JsonPropertyName("key")]
        public required string Key { get; init; }

        [JsonPropertyName("albumName")]
        public required string AlbumName { get; init; }

        [JsonPropertyName("artistName")]
        public required string ArtistName { get; init; }

        [JsonPropertyName("representativeTrackID")]
        public required string RepresentativeTrackId { get; init; }

        [JsonPropertyName("playCount")]
        public int PlayCount { get; init; }

        [JsonPropertyName("msPlayed")]
        public long MsPlayed { get; init; }
    }

    [JsonPropertyName("importedAt")]
    public DateTimeOffset ImportedAt { get; init; } = DateTimeOffset.UtcNow;

    [JsonPropertyName("fileCount")]
    public int FileCount { get; init; }

    [JsonPropertyName("totalStreamsParsed")]
    public int TotalStreamsParsed { get; init; }

    [JsonPropertyName("qualifyingStreams")]
    public int QualifyingStreams { get; init; }

    [JsonPropertyName("earliestTimestamp")]
    public string? EarliestTimestamp { get; init; }

    [JsonPropertyName("latestTimestamp")]
    public string? LatestTimestamp { get; init; }

    [JsonPropertyName("topTracks")]
    public List<TrackEntry> TopTracks { get; init; } = [];

    [JsonPropertyName("topAlbums")]
    public List<AlbumGroup> TopAlbums { get; init; } = [];

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public static HistoryIndex? Load()
    {
        try
        {
            if (!File.Exists(SpotiSaverStorage.HistoryIndexPath))
                return null;

            var json = File.ReadAllText(SpotiSaverStorage.HistoryIndexPath);
            return JsonSerializer.Deserialize<HistoryIndex>(json, JsonOptions);
        }
        catch
        {
            return null;
        }
    }

    public void Save()
    {
        SpotiSaverStorage.EnsureDirectoriesExist();
        var json = JsonSerializer.Serialize(this, JsonOptions);
        SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.HistoryIndexPath, json);
    }
}
