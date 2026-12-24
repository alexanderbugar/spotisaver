using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Services;

/// <summary>
/// Resolves album metadata according to the chosen source mode, caches only strictly necessary
/// cover images locally for the screensaver, and keeps Spotify Personal tier quota usage gentle.
/// </summary>
public sealed class ArtworkSyncService
{
    private readonly SpotifyClient _client;
    private readonly HttpClient _http;

    public ArtworkSyncService(SpotifyClient client, HttpClient? httpClient = null)
    {
        _client = client;
        _http = httpClient ?? new HttpClient();
    }

    private sealed record CachedTrackArtwork(
        [property: JsonPropertyName("albumID")] string AlbumId,
        [property: JsonPropertyName("albumName")] string AlbumName,
        [property: JsonPropertyName("artistName")] string ArtistName,
        [property: JsonPropertyName("imageURL")] string ImageUrl);

    public async Task<ArtworkManifest> SyncAsync(
        SpotiSaverConfig config,
        HistoryIndex? historyIndex,
        Action<string> onProgress,
        CancellationToken ct = default)
    {
        SpotiSaverStorage.EnsureDirectoriesExist();

        var candidates = new List<ArtworkRecord>();
        var seenAlbumIds = new HashSet<string>(StringComparer.Ordinal);

        void AppendUnique(ArtworkRecord record)
        {
            if (candidates.Count >= config.MaxAlbums || !seenAlbumIds.Add(record.AlbumId))
                return;
            candidates.Add(record);
        }

        string sourceSummary;

        switch (config.SourceMode)
        {
            case MusicSourceMode.TopSongs:
            {
                onProgress($"Fetching your Top Songs ({config.TopSongsTimeRange.Title()})...");
                var tracks = await _client.FetchTopTracksAsync(config.TopSongsTimeRange, config.MaxAlbums, ct);
                foreach (var track in tracks)
                {
                    var imageUrl = track.Album.PreferredArtworkUrl;
                    if (string.IsNullOrEmpty(imageUrl)) continue;
                    AppendUnique(new ArtworkRecord
                    {
                        Id = $"top-{track.Album.Id}",
                        AlbumId = track.Album.Id,
                        AlbumName = track.Album.Name,
                        ArtistName = track.Album.PrimaryArtist,
                        TrackName = track.Name,
                        ImageUrl = imageUrl,
                        LocalFilename = FilenameForAlbumId(track.Album.Id),
                        Source = MusicSourceMode.TopSongs
                    });
                }
                sourceSummary = $"Top Songs · {config.TopSongsTimeRange.Title()}";
                break;
            }

            case MusicSourceMode.AllTimeHistory:
            {
                var historyRecords = await ResolveHistoryRecordsAsync(config, historyIndex, config.MaxAlbums, onProgress, ct);
                foreach (var rec in historyRecords) AppendUnique(rec);
                sourceSummary = $"All-Time History · {config.HistoryGrouping.Title()}";
                break;
            }

            case MusicSourceMode.SavedAlbums:
            {
                onProgress("Fetching your Saved Albums...");
                var albums = await _client.FetchSavedAlbumsAsync(config.MaxAlbums, ct);
                foreach (var album in albums)
                {
                    var imageUrl = album.PreferredArtworkUrl;
                    if (string.IsNullOrEmpty(imageUrl)) continue;
                    AppendUnique(new ArtworkRecord
                    {
                        Id = $"album-{album.Id}",
                        AlbumId = album.Id,
                        AlbumName = album.Name,
                        ArtistName = album.PrimaryArtist,
                        ImageUrl = imageUrl,
                        LocalFilename = FilenameForAlbumId(album.Id),
                        Source = MusicSourceMode.SavedAlbums
                    });
                }
                sourceSummary = "Saved Albums";
                break;
            }

            case MusicSourceMode.LikedSongs:
            {
                onProgress("Fetching your Liked Songs...");
                var tracks = await _client.FetchLikedTracksAsync(Math.Min(300, config.MaxAlbums * 2), ct);
                foreach (var track in tracks)
                {
                    var imageUrl = track.Album.PreferredArtworkUrl;
                    if (string.IsNullOrEmpty(imageUrl)) continue;
                    AppendUnique(new ArtworkRecord
                    {
                        Id = $"liked-{track.Album.Id}",
                        AlbumId = track.Album.Id,
                        AlbumName = track.Album.Name,
                        ArtistName = track.Album.PrimaryArtist,
                        TrackName = track.Name,
                        ImageUrl = imageUrl,
                        LocalFilename = FilenameForAlbumId(track.Album.Id),
                        Source = MusicSourceMode.LikedSongs
                    });
                }
                sourceSummary = "Liked Songs";
                break;
            }

            case MusicSourceMode.Combined:
            default:
            {
                var parts = new List<string>();
                if (config.IncludeHistoryInMix && historyIndex is not null)
                {
                    var historyRecords = await ResolveHistoryRecordsAsync(config, historyIndex, config.MaxAlbums, onProgress, ct);
                    foreach (var rec in historyRecords) AppendUnique(rec);
                    if (historyRecords.Count > 0) parts.Add("All-Time");
                }

                if (config.IncludeTopSongsInMix)
                {
                    onProgress("Fetching Top Songs for Combined Mix...");
                    var tracks = await _client.FetchTopTracksAsync(config.TopSongsTimeRange, 50, ct);
                    foreach (var track in tracks)
                    {
                        var imageUrl = track.Album.PreferredArtworkUrl;
                        if (string.IsNullOrEmpty(imageUrl)) continue;
                        AppendUnique(new ArtworkRecord
                        {
                            Id = $"top-{track.Album.Id}",
                            AlbumId = track.Album.Id,
                            AlbumName = track.Album.Name,
                            ArtistName = track.Album.PrimaryArtist,
                            TrackName = track.Name,
                            ImageUrl = imageUrl,
                            LocalFilename = FilenameForAlbumId(track.Album.Id),
                            Source = MusicSourceMode.TopSongs
                        });
                    }
                    parts.Add("Top Songs");
                }

                if (config.IncludeSavedAlbumsInMix && candidates.Count < config.MaxAlbums)
                {
                    onProgress("Fetching Saved Albums for Combined Mix...");
                    var albums = await _client.FetchSavedAlbumsAsync(config.MaxAlbums, ct);
                    foreach (var album in albums)
                    {
                        var imageUrl = album.PreferredArtworkUrl;
                        if (string.IsNullOrEmpty(imageUrl)) continue;
                        AppendUnique(new ArtworkRecord
                        {
                            Id = $"album-{album.Id}",
                            AlbumId = album.Id,
                            AlbumName = album.Name,
                            ArtistName = album.PrimaryArtist,
                            ImageUrl = imageUrl,
                            LocalFilename = FilenameForAlbumId(album.Id),
                            Source = MusicSourceMode.SavedAlbums
                        });
                    }
                    parts.Add("Albums");
                }

                if (config.IncludeLikedSongsInMix && candidates.Count < config.MaxAlbums)
                {
                    onProgress("Fetching Liked Songs for Combined Mix...");
                    var tracks = await _client.FetchLikedTracksAsync(150, ct);
                    foreach (var track in tracks)
                    {
                        var imageUrl = track.Album.PreferredArtworkUrl;
                        if (string.IsNullOrEmpty(imageUrl)) continue;
                        AppendUnique(new ArtworkRecord
                        {
                            Id = $"liked-{track.Album.Id}",
                            AlbumId = track.Album.Id,
                            AlbumName = track.Album.Name,
                            ArtistName = track.Album.PrimaryArtist,
                            TrackName = track.Name,
                            ImageUrl = imageUrl,
                            LocalFilename = FilenameForAlbumId(track.Album.Id),
                            Source = MusicSourceMode.LikedSongs
                        });
                    }
                    parts.Add("Liked");
                }

                sourceSummary = parts.Count == 0 ? "Combined Mix" : string.Join(" + ", parts);
                break;
            }
        }

        var downloadedRecords = await CacheImagesAsync(candidates, onProgress, ct);
        PruneUnusedCacheFiles(downloadedRecords.Select(r => r.LocalFilename).ToHashSet(StringComparer.OrdinalIgnoreCase));

        var manifest = new ArtworkManifest
        {
            UpdatedAt = DateTimeOffset.UtcNow,
            SourceDescription = sourceSummary,
            Items = downloadedRecords
        };
        manifest.Save();
        return manifest;
    }

    private async Task<List<ArtworkRecord>> ResolveHistoryRecordsAsync(
        SpotiSaverConfig config,
        HistoryIndex? historyIndex,
        int limit,
        Action<string> onProgress,
        CancellationToken ct)
    {
        if (historyIndex is null)
            throw new InvalidOperationException("Import your Spotify Extended Streaming History JSON files first.");

        var metadataCache = LoadTrackMetadataCache();

        var orderedTargets = config.HistoryGrouping == HistoryGrouping.Albums
            ? (config.HistoryRanking == HistoryRankingMetric.ListeningTime
                ? historyIndex.TopAlbums.OrderByDescending(a => a.MsPlayed)
                : historyIndex.TopAlbums.OrderByDescending(a => a.PlayCount))
                .Take(limit)
                .Select(a => (
                    TrackId: a.RepresentativeTrackId,
                    TrackName: (string?)null,
                    FallbackAlbum: a.AlbumName,
                    FallbackArtist: a.ArtistName,
                    a.PlayCount,
                    a.MsPlayed))
                .ToList()
            : (config.HistoryRanking == HistoryRankingMetric.ListeningTime
                ? historyIndex.TopTracks.OrderByDescending(t => t.MsPlayed)
                : historyIndex.TopTracks.OrderByDescending(t => t.PlayCount))
                .Take(limit)
                .Select(t => (
                    t.TrackId,
                    TrackName: (string?)t.TrackName,
                    FallbackAlbum: t.AlbumName,
                    FallbackArtist: t.ArtistName,
                    t.PlayCount,
                    t.MsPlayed))
                .ToList();

        var uncachedIds = orderedTargets
            .Select(t => t.TrackId)
            .Where(id => !metadataCache.ContainsKey(id))
            .Distinct(StringComparer.Ordinal)
            .ToList();

        if (uncachedIds.Count > 0)
        {
            onProgress($"Resolving artwork for {uncachedIds.Count} All-Time entries...");
            var resolvedTracks = await _client.FetchTracksAsync(uncachedIds, ct);
            foreach (var track in resolvedTracks)
            {
                var url = track.Album.PreferredArtworkUrl;
                if (!string.IsNullOrEmpty(url))
                {
                    metadataCache[track.Id] = new CachedTrackArtwork(
                        track.Album.Id,
                        track.Album.Name,
                        track.Album.PrimaryArtist,
                        url);
                }
            }
            SaveTrackMetadataCache(metadataCache);
        }

        var records = new List<ArtworkRecord>();
        var seenAlbums = new HashSet<string>(StringComparer.Ordinal);

        foreach (var item in orderedTargets)
        {
            if (!metadataCache.TryGetValue(item.TrackId, out var cached))
                continue;
            if (!seenAlbums.Add(cached.AlbumId))
                continue;

            records.Add(new ArtworkRecord
            {
                Id = $"hist-{cached.AlbumId}",
                AlbumId = cached.AlbumId,
                AlbumName = string.IsNullOrEmpty(cached.AlbumName) ? item.FallbackAlbum : cached.AlbumName,
                ArtistName = string.IsNullOrEmpty(cached.ArtistName) ? item.FallbackArtist : cached.ArtistName,
                TrackName = item.TrackName,
                ImageUrl = cached.ImageUrl,
                LocalFilename = FilenameForAlbumId(cached.AlbumId),
                Source = MusicSourceMode.AllTimeHistory,
                PlayCount = item.PlayCount,
                MsPlayed = item.MsPlayed
            });
        }

        return records;
    }

    private async Task<List<ArtworkRecord>> CacheImagesAsync(
        List<ArtworkRecord> records,
        Action<string> onProgress,
        CancellationToken ct)
    {
        var missing = records
            .Where(r => !File.Exists(SpotiSaverStorage.ArtworkFilePath(r.LocalFilename)))
            .ToList();

        if (missing.Count == 0)
            return records;

        onProgress($"Caching {missing.Count} album covers...");
        var failed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var failedLock = new object();
        var completed = 0;

        using var semaphore = new SemaphoreSlim(4);
        var tasks = missing.Select(async record =>
        {
            await semaphore.WaitAsync(ct);
            try
            {
                var ok = false;
                try
                {
                    using var response = await _http.GetAsync(record.ImageUrl, ct);
                    if (response.IsSuccessStatusCode)
                    {
                        var bytes = await response.Content.ReadAsByteArrayAsync(ct);
                        if (bytes.Length > 0)
                        {
                            SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.ArtworkFilePath(record.LocalFilename), bytes);
                            ok = true;
                        }
                    }
                }
                catch
                {
                    ok = false;
                }

                if (!ok)
                {
                    lock (failedLock) failed.Add(record.LocalFilename);
                }

                var done = Interlocked.Increment(ref completed);
                if (done % 10 == 0 || done == missing.Count)
                    onProgress($"Caching album covers ({done} of {missing.Count})...");
            }
            finally
            {
                semaphore.Release();
            }
        });

        await Task.WhenAll(tasks);
        return records.Where(r => !failed.Contains(r.LocalFilename)).ToList();
    }

    private static void PruneUnusedCacheFiles(HashSet<string> keepSet)
    {
        try
        {
            if (!Directory.Exists(SpotiSaverStorage.ArtworkCacheDirectory))
                return;

            foreach (var path in Directory.EnumerateFiles(SpotiSaverStorage.ArtworkCacheDirectory))
            {
                var name = Path.GetFileName(path);
                if (!keepSet.Contains(name))
                {
                    try { File.Delete(path); } catch { }
                }
            }
        }
        catch
        {
            // Non-fatal cleanup.
        }
    }

    private static Dictionary<string, CachedTrackArtwork> LoadTrackMetadataCache()
    {
        try
        {
            if (!File.Exists(SpotiSaverStorage.TrackMetadataCachePath))
                return new(StringComparer.Ordinal);

            var json = File.ReadAllText(SpotiSaverStorage.TrackMetadataCachePath);
            return JsonSerializer.Deserialize<Dictionary<string, CachedTrackArtwork>>(json)
                ?? new(StringComparer.Ordinal);
        }
        catch
        {
            return new(StringComparer.Ordinal);
        }
    }

    private static void SaveTrackMetadataCache(Dictionary<string, CachedTrackArtwork> cache)
    {
        try
        {
            var json = JsonSerializer.Serialize(cache);
            SpotiSaverStorage.WriteAtomic(SpotiSaverStorage.TrackMetadataCachePath, json);
        }
        catch
        {
            // Non-fatal cache write failure.
        }
    }

    public static string FilenameForAlbumId(string albumId)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(albumId));
        var sb = new StringBuilder(28);
        for (var i = 0; i < 12; i++)
            sb.Append(hash[i].ToString("x2"));
        sb.Append(".jpg");
        return sb.ToString();
    }

    public static string CacheFootprintDescription()
    {
        try
        {
            if (!Directory.Exists(SpotiSaverStorage.ArtworkCacheDirectory))
                return "Empty";

            var files = new DirectoryInfo(SpotiSaverStorage.ArtworkCacheDirectory).GetFiles();
            if (files.Length == 0)
                return "Empty";

            long totalBytes = files.Sum(f => f.Length);
            return $"{files.Length} covers ({FormatBytes(totalBytes)})";
        }
        catch
        {
            return "Empty";
        }
    }

    public static void ClearCache()
    {
        try
        {
            if (Directory.Exists(SpotiSaverStorage.ArtworkCacheDirectory))
                Directory.Delete(SpotiSaverStorage.ArtworkCacheDirectory, recursive: true);
            if (File.Exists(SpotiSaverStorage.ManifestPath))
                File.Delete(SpotiSaverStorage.ManifestPath);
            if (File.Exists(SpotiSaverStorage.TrackMetadataCachePath))
                File.Delete(SpotiSaverStorage.TrackMetadataCachePath);

            SpotiSaverStorage.EnsureDirectoriesExist();
            SpotiSaverStorage.SignalUpdated();
        }
        catch
        {
            // Best-effort clear.
        }
    }

    private static string FormatBytes(long bytes)
    {
        string[] units = ["B", "KB", "MB", "GB"];
        double value = bytes;
        var unit = 0;
        while (value >= 1024 && unit < units.Length - 1)
        {
            value /= 1024;
            unit++;
        }
        return unit == 0 ? $"{bytes} B" : $"{value:0.#} {units[unit]}";
    }
}
