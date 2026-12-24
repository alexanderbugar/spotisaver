using System.Diagnostics;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using SpotiSaver.App.Interop;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.App.Windows;

/// <summary>
/// Coordinates multi-monitor full-screen ScreenSaverWindows, cursor hiding, display sleep prevention,
/// mouse-jitter threshold dismissal (for real /s screensaver mode), and live disk reload.
/// </summary>
public sealed class ScreenSaverHost
{
    private readonly bool _isPreviewMode;
    private readonly SpotiSaverConfig _initialConfig;
    private readonly ArtworkManifest _initialManifest;
    private readonly DispatcherQueue _dispatcher;
    private readonly List<ScreenSaverWindow> _windows = [];

    private DispatcherTimer? _cursorPollTimer;
    private FileSystemWatcher? _storageWatcher;
    private NativeMethods.POINT _initialCursorPos;
    private long _startedTimestamp;
    private bool _dismissed;

    public event EventHandler? Dismissed;

    public ScreenSaverHost(
        bool isPreviewMode,
        SpotiSaverConfig? initialConfig = null,
        ArtworkManifest? initialManifest = null)
    {
        _isPreviewMode = isPreviewMode;
        _initialConfig = (initialConfig ?? SpotiSaverConfig.Load()).Sanitized();
        _initialManifest = initialManifest ?? ArtworkManifest.Load();
        _dispatcher = DispatcherQueue.GetForCurrentThread();
    }

    public void Start()
    {
        _dismissed = false;
        _startedTimestamp = Stopwatch.GetTimestamp();
        NativeMethods.GetCursorPos(out _initialCursorPos);

        if (_isPreviewMode)
            NativeMethods.PreventDisplaySleep();
        else
            NativeMethods.HideCursor();

        var displays = DisplayArea.FindAll();
        if (displays.Count == 0 && DisplayArea.Primary is { } primary)
            SpawnOnDisplay(primary);
        else
        {
            for (int i = 0; i < displays.Count; i++)
                SpawnOnDisplay(displays[i]);
        }

        if (!_isPreviewMode)
        {
            // Poll cursor position gently so even if a window loses focus, real mouse movement dismisses cleanly.
            _cursorPollTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
            _cursorPollTimer.Tick += OnCursorPollTick;
            _cursorPollTimer.Start();

            WatchStorageForUpdates();
        }
    }

    private void SpawnOnDisplay(DisplayArea display)
    {
        var window = new ScreenSaverWindow(display, _initialConfig, _initialManifest, _isPreviewMode);
        window.DismissRequested += (_, _) => HandleDismissSignal();
        window.ManualSwapRequested += (_, _) =>
        {
            foreach (var w in _windows)
                w.TriggerSwap();
        };
        window.Closed += (_, _) =>
        {
            if (!_dismissed)
                Dismiss();
        };

        _windows.Add(window);
        window.Activate();
        window.StartMotion();
    }

    private void OnCursorPollTick(object? sender, object e)
    {
        if (_dismissed || !PastStartupGracePeriod())
            return;

        if (NativeMethods.GetCursorPos(out var current))
        {
            int dx = Math.Abs(current.X - _initialCursorPos.X);
            int dy = Math.Abs(current.Y - _initialCursorPos.Y);
            if (dx > 10 || dy > 10)
                Dismiss();
        }
    }

    private void HandleDismissSignal()
    {
        if (!_isPreviewMode && !PastStartupGracePeriod())
            return;
        Dismiss();
    }

    private bool PastStartupGracePeriod()
    {
        double elapsedMs = (Stopwatch.GetTimestamp() - _startedTimestamp) * 1000.0 / Stopwatch.Frequency;
        return elapsedMs >= 500.0;
    }

    private void WatchStorageForUpdates()
    {
        try
        {
            SpotiSaverStorage.EnsureDirectoriesExist();
            _storageWatcher = new FileSystemWatcher(SpotiSaverStorage.AppDataDirectory, "*.json")
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.CreationTime,
                EnableRaisingEvents = true
            };
            _storageWatcher.Changed += OnStorageFileChanged;
            _storageWatcher.Created += OnStorageFileChanged;
            _storageWatcher.Renamed += OnStorageFileChanged;
        }
        catch
        {
            // Non-fatal watcher failure.
        }
    }

    private void OnStorageFileChanged(object sender, FileSystemEventArgs e)
    {
        _dispatcher.TryEnqueue(() =>
        {
            if (_dismissed) return;
            var cfg = SpotiSaverConfig.Load();
            var manifest = ArtworkManifest.Load();
            foreach (var w in _windows)
                w.Reload(cfg, manifest);
        });
    }

    public void Dismiss()
    {
        if (_dismissed)
            return;
        _dismissed = true;

        _cursorPollTimer?.Stop();
        _cursorPollTimer = null;

        if (_storageWatcher is not null)
        {
            _storageWatcher.EnableRaisingEvents = false;
            _storageWatcher.Dispose();
            _storageWatcher = null;
        }

        if (_isPreviewMode)
            NativeMethods.AllowDisplaySleep();
        else
            NativeMethods.RestoreCursor();

        var copy = _windows.ToList();
        _windows.Clear();
        foreach (var w in copy)
        {
            w.StopMotion();
            try { w.Close(); } catch { }
        }

        Dismissed?.Invoke(this, EventArgs.Empty);
    }
}
