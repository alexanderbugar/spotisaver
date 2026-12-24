using System.Text.Json;
using System.Text.Json.Serialization;
using SpotiSaver.Core.Models;

namespace SpotiSaver.Core.Services;

/// <summary>
/// Parses Spotify Extended Streaming History JSON files completely on-device.
/// </summary>
public static class StreamingHistoryImporter
{
    private sealed class ExtendedStreamEntry
    {
        [JsonPropertyName("ts")]
        public string? Ts { get; set; }

        [JsonPropertyName("ms_played")]
        public long? MsPlayed { get; set; }

        [JsonPropertyName("master_metadata_track_name")]
        public string? TrackName { get; set; }

        [JsonPropertyName("master_metadata_album_artist_name")]
        public string? ArtistName { get; set; }

        [JsonPropertyName("master_metadata_album_album_name")]
        public string? AlbumName { get; set; }

        [JsonPropertyName("spotify_track_uri")]
        public string? SpotifyTrackUri { get; set; }
    }

    private sealed class BasicStreamEntry
    {
        [JsonPropertyName("endTime")]
        public string? EndTime { get; set; }

        [JsonPropertyName("artistName")]
        public string? ArtistName { get; set; }

        [JsonPropertyName("trackName")]
        public string? TrackName { get; set; }

        [JsonPropertyName("msPlayed")]
        public long? MsPlayed { get; set; }
    }

    private sealed class TrackAccum
    {
        public required string TrackName;
        public required string ArtistName;
        public required string AlbumName;
        public int PlayCount;
        public long MsPlayed;
    }

    private sealed class AlbumAccum
    {
        public required string AlbumName;
        public required string ArtistName;
        public int PlayCount;
        public long MsPlayed;
        public required string TopTrackId;
        public long TopTrackMs;
    }

    public static Task<HistoryIndex> ImportPathsAsync(
        IEnumerable<string> paths,
        int minimumPlaySeconds,
        bool persist = true,
        CancellationToken ct = default)
    {
        var jsonFiles = ExpandJsonFiles(paths);
        if (jsonFiles.Count == 0)
            throw new InvalidOperationException("Couldn't find any Spotify streaming history JSON files in your selection.");

        long minMs = Math.Max(0, minimumPlaySeconds) * 1000L;

        return Task.Run(() =>
        {
            var totalParsed = 0;
            var qualifying = 0;
            var basicCount = 0;
            string? earliest = null;
            string? latest = null;

            var tracksById = new Dictionary<string, TrackAccum>(StringComparer.Ordinal);
            var albumsByKey = new Dictionary<string, AlbumAccum>(StringComparer.Ordinal);

            foreach (var file in jsonFiles)
            {
                ct.ThrowIfCancellationRequested();
                byte[] bytes;
                try
                {
                    bytes = File.ReadAllBytes(file);
                }
                catch
                {
                    continue;
                }

                List<ExtendedStreamEntry>? extended = null;
                try
                {
                    extended = JsonSerializer.Deserialize<List<ExtendedStreamEntry>>(bytes);
                }
                catch
                {
                    // Try basic format below.
                }

                if (extended is not null && extended.Any(e => e.SpotifyTrackUri is not null || e.MsPlayed is not null))
                {
                    totalParsed += extended.Count;
                    foreach (var item in extended)
                    {
                        var uri = item.SpotifyTrackUri;
                        if (string.IsNullOrEmpty(uri) || !uri.StartsWith("spotify:track:", StringComparison.Ordinal))
                            continue;

                        if (item.MsPlayed is not long ms || ms < minMs)
                            continue;

                        var trackId = uri["spotify:track:".Length..];
                        if (string.IsNullOrEmpty(trackId))
                            continue;

                        qualifying++;
                        if (!string.IsNullOrEmpty(item.Ts))
                        {
                            if (earliest is null || string.CompareOrdinal(item.Ts, earliest) < 0) earliest = item.Ts;
                            if (latest is null || string.CompareOrdinal(item.Ts, latest) > 0) latest = item.Ts;
                        }

                        var tName = string.IsNullOrEmpty(item.TrackName) ? "Unknown Track" : item.TrackName;
                        var aName = string.IsNullOrEmpty(item.ArtistName) ? "Unknown Artist" : item.ArtistName;
                        var albName = string.IsNullOrEmpty(item.AlbumName) ? tName : item.AlbumName;

                        if (tracksById.TryGetValue(trackId, out var existingTrack))
                        {
                            existingTrack.PlayCount++;
                            existingTrack.MsPlayed += ms;
                        }
                        else
                        {
                            existingTrack = new TrackAccum
                            {
                                TrackName = tName,
                                ArtistName = aName,
                                AlbumName = albName,
                                PlayCount = 1,
                                MsPlayed = ms
                            };
                            tracksById[trackId] = existingTrack;
                        }

                        var albumKey = $"{albName.ToLowerInvariant()}||{aName.ToLowerInvariant()}";
                        if (albumsByKey.TryGetValue(albumKey, out var existingAlbum))
                        {
                            existingAlbum.PlayCount++;
                            existingAlbum.MsPlayed += ms;
                            if (existingTrack.MsPlayed > existingAlbum.TopTrackMs)
                            {
                                existingAlbum.TopTrackMs = existingTrack.MsPlayed;
                                existingAlbum.TopTrackId = trackId;
                            }
                        }
                        else
                        {
                            albumsByKey[albumKey] = new AlbumAccum
                            {
                                AlbumName = albName,
                                ArtistName = aName,
                                PlayCount = 1,
                                MsPlayed = ms,
                                TopTrackId = trackId,
                                TopTrackMs = ms
                            };
                        }
                    }

                    continue;
                }

                try
                {
                    var basic = JsonSerializer.Deserialize<List<BasicStreamEntry>>(bytes);
                    if (basic is not null && basic.Any(b => b.TrackName is not null && b.MsPlayed is not null))
                        basicCount += basic.Count;
                }
                catch
                {
                    // Ignore unrelated JSON file.
                }
            }

            if (qualifying == 0)
            {
                if (basicCount > 0)
                {
                    throw new InvalidOperationException(
                        $"Found {basicCount} entries in Spotify's basic Account Data format, which doesn't include track IDs. Request \"Extended streaming history\" from Spotify Privacy Settings for exact album artwork matching.");
                }

                throw new InvalidOperationException(
                    "Couldn't find any qualifying Spotify music streams in those files. Check the minimum play duration or select your Streaming_History_Audio_*.json files.");
            }

            var topTracks = tracksById
                .Select(kv => new HistoryIndex.TrackEntry
                {
                    TrackId = kv.Key,
                    TrackName = kv.Value.TrackName,
                    ArtistName = kv.Value.ArtistName,
                    AlbumName = kv.Value.AlbumName,
                    PlayCount = kv.Value.PlayCount,
                    MsPlayed = kv.Value.MsPlayed
                })
                .OrderByDescending(t => t.MsPlayed)
                .Take(500)
                .ToList();

            var topAlbums = albumsByKey
                .Select(kv => new HistoryIndex.AlbumGroup
                {
                    Key = kv.Key,
                    AlbumName = kv.Value.AlbumName,
                    ArtistName = kv.Value.ArtistName,
                    RepresentativeTrackId = kv.Value.TopTrackId,
                    PlayCount = kv.Value.PlayCount,
                    MsPlayed = kv.Value.MsPlayed
                })
                .OrderByDescending(a => a.MsPlayed)
                .Take(500)
                .ToList();

            var index = new HistoryIndex
            {
                ImportedAt = DateTimeOffset.UtcNow,
                FileCount = jsonFiles.Count,
                TotalStreamsParsed = totalParsed,
                QualifyingStreams = qualifying,
                EarliestTimestamp = earliest,
                LatestTimestamp = latest,
                TopTracks = topTracks,
                TopAlbums = topAlbums
            };

            if (persist)
                index.Save();

            return index;
        }, ct);
    }

    private static List<string> ExpandJsonFiles(IEnumerable<string> paths)
    {
        var results = new List<string>();
        foreach (var path in paths)
        {
            if (Directory.Exists(path))
            {
                try
                {
                    results.AddRange(Directory.EnumerateFiles(path, "*.json", SearchOption.AllDirectories));
                }
                catch
                {
                    // Skip unreadable directories.
                }
            }
            else if (File.Exists(path) && Path.GetExtension(path).Equals(".json", StringComparison.OrdinalIgnoreCase))
            {
                results.Add(path);
            }
        }
        return results;
    }
}
