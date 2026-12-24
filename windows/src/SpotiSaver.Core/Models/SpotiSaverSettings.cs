using System.Text.Json;
using System.Text.Json.Serialization;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Models;

public sealed class SnakeCaseEnumConverter<TEnum> : JsonStringEnumConverter<TEnum>
    where TEnum : struct, Enum
{
    public SnakeCaseEnumConverter() : base(JsonNamingPolicy.SnakeCaseLower) { }
}

[JsonConverter(typeof(SnakeCaseEnumConverter<MusicSourceMode>))]
public enum MusicSourceMode
{
    TopSongs,
    AllTimeHistory,
    SavedAlbums,
    LikedSongs,
    Combined
}

[JsonConverter(typeof(SnakeCaseEnumConverter<SpotifyTimeRange>))]
public enum SpotifyTimeRange
{
    ShortTerm,
    MediumTerm,
    LongTerm
}

[JsonConverter(typeof(SnakeCaseEnumConverter<HistoryRankingMetric>))]
public enum HistoryRankingMetric
{
    ListeningTime,
    PlayCount
}

[JsonConverter(typeof(SnakeCaseEnumConverter<HistoryGrouping>))]
public enum HistoryGrouping
{
    Albums,
    Tracks
}

[JsonConverter(typeof(SnakeCaseEnumConverter<TileVisualStyle>))]
public enum TileVisualStyle
{
    Squircle,
    EdgeToEdge
}

[JsonConverter(typeof(SnakeCaseEnumConverter<TileMotionStyle>))]
public enum TileMotionStyle
{
    SpringFlip,
    SpringScale,
    Crossfade
}

[JsonConverter(typeof(SnakeCaseEnumConverter<MosaicBackgroundStyle>))]
public enum MosaicBackgroundStyle
{
    Obsidian,
    PureBlack,
    WarmCharcoal
}

[JsonConverter(typeof(SnakeCaseEnumConverter<BackgroundRefreshSchedule>))]
public enum BackgroundRefreshSchedule
{
    Off,
    Daily,
    Weekly
}

public static class SettingsEnumExtensions
{
    public static string ToApiValue(this SpotifyTimeRange range) => range switch
    {
        SpotifyTimeRange.ShortTerm => "short_term",
        SpotifyTimeRange.MediumTerm => "medium_term",
        SpotifyTimeRange.LongTerm => "long_term",
        _ => "medium_term"
    };

    public static string Title(this SpotifyTimeRange range) => range switch
    {
        SpotifyTimeRange.ShortTerm => "Last 4 Weeks",
        SpotifyTimeRange.MediumTerm => "Last 6 Months",
        SpotifyTimeRange.LongTerm => "Past Year",
        _ => "Last 6 Months"
    };

    public static string Title(this MusicSourceMode mode) => mode switch
    {
        MusicSourceMode.TopSongs => "Top Songs",
        MusicSourceMode.AllTimeHistory => "All-Time History",
        MusicSourceMode.SavedAlbums => "Saved Albums",
        MusicSourceMode.LikedSongs => "Liked Songs",
        MusicSourceMode.Combined => "Combined Mix",
        _ => "Top Songs"
    };

    public static string Detail(this MusicSourceMode mode) => mode switch
    {
        MusicSourceMode.TopSongs => "Artwork from your most played Spotify tracks.",
        MusicSourceMode.AllTimeHistory => "True lifetime top albums and tracks from your Spotify history JSON files.",
        MusicSourceMode.SavedAlbums => "Only albums saved in your Spotify library.",
        MusicSourceMode.LikedSongs => "Unique album covers across your Liked Songs.",
        MusicSourceMode.Combined => "Blend your imported history with live Spotify top tracks, albums, and liked songs.",
        _ => ""
    };

    public static string Title(this HistoryGrouping grouping) => grouping switch
    {
        HistoryGrouping.Albums => "Top Albums",
        HistoryGrouping.Tracks => "Top Songs",
        _ => "Top Albums"
    };

    public static string Title(this TileVisualStyle style) => style switch
    {
        TileVisualStyle.Squircle => "Squircles",
        TileVisualStyle.EdgeToEdge => "Edge to Edge",
        _ => "Squircles"
    };

    public static string Title(this TileMotionStyle style) => style switch
    {
        TileMotionStyle.SpringFlip => "Spring Flip",
        TileMotionStyle.SpringScale => "Spring Pop",
        TileMotionStyle.Crossfade => "Crossfade",
        _ => "Spring Flip"
    };

    public static string Title(this MosaicBackgroundStyle style) => style switch
    {
        MosaicBackgroundStyle.Obsidian => "Obsidian",
        MosaicBackgroundStyle.PureBlack => "Pure Black",
        MosaicBackgroundStyle.WarmCharcoal => "Studio Dark",
        _ => "Obsidian"
    };

    public static int? IntervalSeconds(this BackgroundRefreshSchedule schedule) => schedule switch
    {
        BackgroundRefreshSchedule.Off => null,
        BackgroundRefreshSchedule.Daily => 86_400,
        BackgroundRefreshSchedule.Weekly => 604_800,
        _ => null
    };
}

/// <summary>
/// Persisted configuration shared between SpotiSaver settings, full-screen saver, and headless sync.
/// Windows 11 edition: intentionally omits macOS notch veil and lock-screen clock veil/shadow.
/// </summary>
public sealed record SpotiSaverConfig
{
    public const int DefaultRedirectPort = 43821;
    public static string DefaultRedirectUri => $"http://127.0.0.1:{DefaultRedirectPort}/callback";

    // Source configuration
    [JsonPropertyName("sourceMode")]
    public MusicSourceMode SourceMode { get; init; } = MusicSourceMode.TopSongs;

    [JsonPropertyName("topSongsTimeRange")]
    public SpotifyTimeRange TopSongsTimeRange { get; init; } = SpotifyTimeRange.MediumTerm;

    [JsonPropertyName("includeTopSongsInMix")]
    public bool IncludeTopSongsInMix { get; init; } = true;

    [JsonPropertyName("includeHistoryInMix")]
    public bool IncludeHistoryInMix { get; init; } = true;

    [JsonPropertyName("includeSavedAlbumsInMix")]
    public bool IncludeSavedAlbumsInMix { get; init; } = true;

    [JsonPropertyName("includeLikedSongsInMix")]
    public bool IncludeLikedSongsInMix { get; init; } = false;

    [JsonPropertyName("historyRanking")]
    public HistoryRankingMetric HistoryRanking { get; init; } = HistoryRankingMetric.ListeningTime;

    [JsonPropertyName("historyGrouping")]
    public HistoryGrouping HistoryGrouping { get; init; } = HistoryGrouping.Albums;

    [JsonPropertyName("minimumPlaySeconds")]
    public int MinimumPlaySeconds { get; init; } = 30;

    [JsonPropertyName("maxAlbums")]
    public int MaxAlbums { get; init; } = 120;

    // Appearance & motion
    [JsonPropertyName("tileStyle")]
    public TileVisualStyle TileStyle { get; init; } = TileVisualStyle.Squircle;

    [JsonPropertyName("rows")]
    public int Rows { get; init; } = 4;

    [JsonPropertyName("tileGap")]
    public double TileGap { get; init; } = 14.0;

    [JsonPropertyName("cornerRadiusRatio")]
    public double CornerRadiusRatio { get; init; } = 0.16;

    [JsonPropertyName("motionStyle")]
    public TileMotionStyle MotionStyle { get; init; } = TileMotionStyle.SpringFlip;

    [JsonPropertyName("swapInterval")]
    public double SwapInterval { get; init; } = 4.2;

    [JsonPropertyName("springEnergy")]
    public double SpringEnergy { get; init; } = 1.0;

    [JsonPropertyName("backgroundStyle")]
    public MosaicBackgroundStyle BackgroundStyle { get; init; } = MosaicBackgroundStyle.Obsidian;

    [JsonPropertyName("showSubtleBorder")]
    public bool ShowSubtleBorder { get; init; } = true;

    // Spotify Personal app configuration (Client ID is public for PKCE; never store a Client Secret)
    [JsonPropertyName("spotifyClientID")]
    public string SpotifyClientId { get; init; } = string.Empty;

    [JsonPropertyName("backgroundRefresh")]
    public BackgroundRefreshSchedule BackgroundRefresh { get; init; } = BackgroundRefreshSchedule.Off;

    public SpotiSaverConfig Sanitized() => this with
    {
        Rows = Math.Clamp(Rows, 2, 8),
        TileGap = Math.Clamp(TileGap, 0.0, 32.0),
        CornerRadiusRatio = Math.Clamp(CornerRadiusRatio, 0.0, 0.30),
        SwapInterval = Math.Clamp(SwapInterval, 1.5, 15.0),
        SpringEnergy = Math.Clamp(SpringEnergy, 0.5, 1.6),
        MaxAlbums = Math.Clamp(MaxAlbums, 24, 300),
        MinimumPlaySeconds = Math.Clamp(MinimumPlaySeconds, 0, 120),
        SpotifyClientId = (SpotifyClientId ?? string.Empty).Trim()
    };

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public static SpotiSaverConfig Load()
    {
        try
        {
            if (!File.Exists(SpotiSaverStorage.SettingsPath))
                return new SpotiSaverConfig();

            var json = File.ReadAllText(SpotiSaverStorage.SettingsPath);
            var parsed = JsonSerializer.Deserialize<SpotiSaverConfig>(json, JsonOptions);
            return (parsed ?? new SpotiSaverConfig()).Sanitized();
        }
        catch
        {
            return new SpotiSaverConfig();
        }
    }

    public void Save()
    {
        SpotiSaverStorage.EnsureDirectoriesExist();
        var json = JsonSerializer.Serialize(Sanitized(), JsonOptions);
        SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.SettingsPath, json);
        SpotiSaverStorage.SignalUpdated();
    }
}
