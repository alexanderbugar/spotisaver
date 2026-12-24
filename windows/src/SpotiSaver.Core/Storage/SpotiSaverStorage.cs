using System.Text;

namespace SpotiSaver.Core.Storage;

/// <summary>
/// Resolves per-user on-disk storage under %LocalAppData%\SpotiSaver shared by the WinUI 3 app,
/// screensaver host, native .scr preview stub, and Task Scheduler headless sync.
/// </summary>
public static class SpotiSaverStorage
{
    public const string UpdateEventName = @"Local\SpotiSaver.DidUpdate";

    public static string AppDataDirectory =>
        Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "SpotiSaver");

    public static string SettingsPath => Path.Combine(AppDataDirectory, "settings.json");
    public static string ManifestPath => Path.Combine(AppDataDirectory, "manifest.json");
    public static string HistoryIndexPath => Path.Combine(AppDataDirectory, "history-index.json");
    public static string TrackMetadataCachePath => Path.Combine(AppDataDirectory, "track-metadata-cache.json");
    public static string TokensPath => Path.Combine(AppDataDirectory, "tokens.dpapi");
    public static string ArtworkCacheDirectory => Path.Combine(AppDataDirectory, "ArtworkCache");

    public static void EnsureDirectoriesExist()
    {
        Directory.CreateDirectory(AppDataDirectory);
        Directory.CreateDirectory(ArtworkCacheDirectory);
    }

    public static string ArtworkFilePath(string filename) =>
        Path.Combine(ArtworkCacheDirectory, filename);

    public static void WriteAtomic(string destinationPath, string utf8Text) =>
        WriteAtomic(destinationPath, Encoding.UTF8.GetBytes(utf8Text));

    public static void WriteAtomic(string destinationPath, byte[] bytes)
    {
        var dir = Path.GetDirectoryName(destinationPath);
        if (!string.IsNullOrEmpty(dir))
            Directory.CreateDirectory(dir);

        var tempPath = $"{destinationPath}.{Guid.NewGuid():N}.tmp";
        File.WriteAllBytes(tempPath, bytes);
        File.Move(tempPath, destinationPath, overwrite: true);
    }

    /// <summary>Signals running screensaver / preview instances to reload settings &amp; manifest.</summary>
    public static void SignalUpdated()
    {
        try
        {
            if (EventWaitHandle.TryOpenExisting(UpdateEventName, out var handle))
            {
                using (handle)
                {
                    handle.Set();
                }
            }
        }
        catch
        {
            // No active listener or permissions mismatch; FileSystemWatcher acts as fallback.
        }
    }
}
