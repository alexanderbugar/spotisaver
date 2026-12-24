using System.Diagnostics;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.Core.Services;

/// <summary>
/// Manages a zero-idle-RAM Windows Scheduled Task (current user, no elevation required) that runs
/// `SpotiSaver.exe --sync` daily or weekly and exits immediately after refreshing artwork.
/// </summary>
public static class BackgroundSyncScheduler
{
    public const string TaskName = "SpotiSaverBackgroundSync";

    public static void Apply(BackgroundRefreshSchedule schedule, string executablePath)
    {
        DeleteTaskIfExists();

        if (schedule == BackgroundRefreshSchedule.Off)
            return;

        if (string.IsNullOrWhiteSpace(executablePath) || !File.Exists(executablePath))
            throw new InvalidOperationException("Couldn't locate SpotiSaver.exe to register background refresh.");

        var freq = schedule == BackgroundRefreshSchedule.Daily ? "DAILY" : "WEEKLY";
        var taskRun = $"\\\"{executablePath}\\\" --sync";
        var args = $"/Create /F /TN \"{TaskName}\" /SC {freq} /ST 04:00 /TR \"{taskRun}\" /RL LIMITED";

        var (exitCode, stderr) = RunSchtasks(args);
        if (exitCode != 0)
        {
            var detail = string.IsNullOrWhiteSpace(stderr) ? $"exit {exitCode}" : stderr.Trim();
            throw new InvalidOperationException($"Couldn't register the Windows Task Scheduler job ({detail}).");
        }
    }

    public static void DeleteTaskIfExists()
    {
        _ = RunSchtasks($"/Delete /F /TN \"{TaskName}\"");
    }

    private static (int ExitCode, string StdErr) RunSchtasks(string arguments)
    {
        try
        {
            using var proc = new Process
            {
                StartInfo = new ProcessStartInfo
                {
                    FileName = "schtasks.exe",
                    Arguments = arguments,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                }
            };
            proc.Start();
            var stderr = proc.StandardError.ReadToEnd();
            proc.WaitForExit(10_000);
            return (proc.ExitCode, stderr);
        }
        catch (Exception ex)
        {
            return (-1, ex.Message);
        }
    }

    /// <summary>Runs a single headless sync with no WinUI initialization, then returns process exit code.</summary>
    public static async Task<int> RunHeadlessSyncAsync(bool force)
    {
        var config = SpotiSaverConfig.Load();

        if (!force)
        {
            var interval = config.BackgroundRefresh.IntervalSeconds();
            if (interval is null)
                return 0;

            var existing = ArtworkManifest.Load();
            if (existing.Items.Count > 0)
            {
                var age = (DateTimeOffset.UtcNow - existing.UpdatedAt).TotalSeconds;
                if (age < interval.Value * 0.85)
                    return 0;
            }
        }

        if (TokenStore.Load() is null)
            return 0;

        try
        {
            var auth = new SpotifyPKCEAuth();
            var client = new SpotifyClient(auth);
            var syncService = new ArtworkSyncService(client);
            var history = HistoryIndex.Load();

            await syncService.SyncAsync(config, history, _ => { });
            return 0;
        }
        catch
        {
            return 1;
        }
    }
}
