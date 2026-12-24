using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Dispatching;
using SpotiSaver.App.Interop;
using SpotiSaver.App.Windows;
using SpotiSaver.Core.Models;
using SpotiSaver.Core.Services;
using SpotiSaver.Core.Storage;

namespace SpotiSaver.App.ViewModels;

public sealed class AppViewModel : INotifyPropertyChanged
{
    private readonly SpotifyPKCEAuth _auth = new();
    private readonly SpotifyClient _client;
    private readonly ArtworkSyncService _syncService;
    private readonly DispatcherQueue _dispatcher;

    private SpotiSaverConfig _config;
    private ArtworkManifest _manifest;
    private HistoryIndex? _historyIndex;
    private SpotifyProfile? _profile;
    private bool _isAuthenticated;
    private bool _isSigningIn;
    private bool _isSyncing;
    private bool _isImporting;
    private string _statusMessage = string.Empty;
    private string? _errorMessage;
    private ScreenSaverInstallState _installState;
    private string _cacheFootprint;

    private CancellationTokenSource? _saveDebounceCts;
    private ScreenSaverHost? _previewHost;

    public event PropertyChangedEventHandler? PropertyChanged;
    public event EventHandler? ConfigOrManifestChanged;
    public event EventHandler? PreviewSwapRequested;

    public AppViewModel()
    {
        _dispatcher = DispatcherQueue.GetForCurrentThread();
        _client = new SpotifyClient(_auth);
        _syncService = new ArtworkSyncService(_client);

        _config = SpotiSaverConfig.Load();
        _manifest = ArtworkManifest.Load();
        _historyIndex = HistoryIndex.Load();
        _isAuthenticated = TokenStore.Load() is not null;
        _installState = ScreenSaverInstaller.GetCurrentState();
        _cacheFootprint = ArtworkSyncService.CacheFootprintDescription();

        if (_isAuthenticated)
            _ = RefreshProfileSilentlyAsync();
    }

    public SpotiSaverConfig Config
    {
        get => _config;
        set
        {
            var sanitized = value.Sanitized();
            if (sanitized == _config) return;
            _config = sanitized;
            OnPropertyChanged();
            ConfigOrManifestChanged?.Invoke(this, EventArgs.Empty);
            ScheduleConfigSave();
        }
    }

    public ArtworkManifest Manifest
    {
        get => _manifest;
        private set
        {
            _manifest = value;
            OnPropertyChanged();
            ConfigOrManifestChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    public HistoryIndex? HistoryIndex
    {
        get => _historyIndex;
        private set
        {
            _historyIndex = value;
            OnPropertyChanged();
        }
    }

    public SpotifyProfile? Profile
    {
        get => _profile;
        private set
        {
            _profile = value;
            OnPropertyChanged();
        }
    }

    public bool IsAuthenticated
    {
        get => _isAuthenticated;
        private set { if (_isAuthenticated != value) { _isAuthenticated = value; OnPropertyChanged(); } }
    }

    public bool IsSigningIn
    {
        get => _isSigningIn;
        private set { if (_isSigningIn != value) { _isSigningIn = value; OnPropertyChanged(); } }
    }

    public bool IsSyncing
    {
        get => _isSyncing;
        private set { if (_isSyncing != value) { _isSyncing = value; OnPropertyChanged(); } }
    }

    public bool IsImporting
    {
        get => _isImporting;
        private set { if (_isImporting != value) { _isImporting = value; OnPropertyChanged(); } }
    }

    public string StatusMessage
    {
        get => _statusMessage;
        set { if (_statusMessage != value) { _statusMessage = value; OnPropertyChanged(); } }
    }

    public string? ErrorMessage
    {
        get => _errorMessage;
        set { if (_errorMessage != value) { _errorMessage = value; OnPropertyChanged(); } }
    }

    public ScreenSaverInstallState InstallState
    {
        get => _installState;
        private set { if (_installState != value) { _installState = value; OnPropertyChanged(); } }
    }

    public string CacheFootprint
    {
        get => _cacheFootprint;
        private set { if (_cacheFootprint != value) { _cacheFootprint = value; OnPropertyChanged(); } }
    }

    public bool QuotaExceeded => _client.QuotaExceededTripped;

    public void UpdateConfig(Func<SpotiSaverConfig, SpotiSaverConfig> transform) =>
        Config = transform(Config);

    public void RefreshInstallState()
    {
        InstallState = ScreenSaverInstaller.GetCurrentState();
        CacheFootprint = ArtworkSyncService.CacheFootprintDescription();
    }

    public void FlushConfigSave()
    {
        _saveDebounceCts?.Cancel();
        try { _config.Save(); } catch { }
    }

    private void ScheduleConfigSave()
    {
        _saveDebounceCts?.Cancel();
        var cts = new CancellationTokenSource();
        _saveDebounceCts = cts;
        var snapshot = _config;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(120, cts.Token);
                snapshot.Save();
            }
            catch (OperationCanceledException)
            {
            }
            catch
            {
            }
        });
    }

    public void TriggerPreviewSwap() => PreviewSwapRequested?.Invoke(this, EventArgs.Empty);

    public void LaunchFullScreenPreview()
    {
        FlushConfigSave();
        _previewHost?.Dismiss();
        _previewHost = new ScreenSaverHost(isPreviewMode: true, initialConfig: Config, initialManifest: Manifest);
        _previewHost.Dismissed += (_, _) => _previewHost = null;
        _previewHost.Start();
    }

    public void DismissFullScreenPreview()
    {
        _previewHost?.Dismiss();
        _previewHost = null;
    }

    public async Task SignInWithSpotifyAsync()
    {
        if (IsSigningIn) return;
        FlushConfigSave();
        ErrorMessage = null;
        IsSigningIn = true;
        StatusMessage = "Waiting for Spotify authorization in your browser...";

        try
        {
            await _auth.AuthorizeAsync(Config.SpotifyClientId);
            IsAuthenticated = true;
            _client.ResetQuotaTrip();
            OnPropertyChanged(nameof(QuotaExceeded));

            StatusMessage = "Connected to Spotify. Checking profile...";
            Profile = await _client.FetchCurrentUserProfileAsync();
            StatusMessage = $"Connected as {Profile.DisplayName ?? Profile.Id}.";

            if (Manifest.Items.Count == 0)
                await SyncArtworkAsync();
        }
        catch (SpotifyAuthException ex) when (ex.IsCancelled)
        {
            StatusMessage = string.Empty;
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
            StatusMessage = string.Empty;
        }
        finally
        {
            IsSigningIn = false;
        }
    }

    public void CancelSignIn()
    {
        _auth.Cancel();
        IsSigningIn = false;
        StatusMessage = string.Empty;
    }

    public void SignOutSpotify()
    {
        TokenStore.Clear();
        IsAuthenticated = false;
        Profile = null;
        _client.ResetQuotaTrip();
        OnPropertyChanged(nameof(QuotaExceeded));
        StatusMessage = "Signed out of Spotify.";
        ErrorMessage = null;
    }

    private async Task RefreshProfileSilentlyAsync()
    {
        try
        {
            Profile = await _client.FetchCurrentUserProfileAsync();
            IsAuthenticated = true;
        }
        catch (SpotifyApiException ex) when (ex.Kind == SpotifyApiErrorKind.Unauthorized)
        {
            IsAuthenticated = false;
            Profile = null;
        }
        catch
        {
            // Stay quiet on background startup check.
        }
    }

    public async Task SyncArtworkAsync()
    {
        if (IsSyncing) return;
        FlushConfigSave();
        ErrorMessage = null;
        IsSyncing = true;
        StatusMessage = "Preparing sync...";

        try
        {
            var updated = await _syncService.SyncAsync(
                Config,
                HistoryIndex,
                progress => _dispatcher.TryEnqueue(() => StatusMessage = progress));

            Manifest = updated;
            OnPropertyChanged(nameof(QuotaExceeded));
            StatusMessage = updated.Items.Count == 0
                ? "No album covers were returned for this source."
                : $"Synced {updated.Items.Count} album covers ({updated.SourceDescription}).";
        }
        catch (Exception ex)
        {
            OnPropertyChanged(nameof(QuotaExceeded));
            ErrorMessage = ex.Message;
            StatusMessage = string.Empty;
        }
        finally
        {
            IsSyncing = false;
            CacheFootprint = ArtworkSyncService.CacheFootprintDescription();
        }
    }

    public async Task ImportHistoryPathsAsync(IEnumerable<string> paths)
    {
        var pathList = paths.Where(p => !string.IsNullOrWhiteSpace(p)).ToList();
        if (IsImporting || pathList.Count == 0) return;

        ErrorMessage = null;
        IsImporting = true;
        StatusMessage = "Parsing Spotify Extended Streaming History...";

        try
        {
            var index = await StreamingHistoryImporter.ImportPathsAsync(pathList, Config.MinimumPlaySeconds);
            HistoryIndex = index;
            StatusMessage = $"Imported {index.QualifyingStreams:N0} streams across {index.TopAlbums.Count:N0} top albums.";

            if (IsAuthenticated && (Config.SourceMode is MusicSourceMode.AllTimeHistory or MusicSourceMode.Combined))
                await SyncArtworkAsync();
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
            StatusMessage = string.Empty;
        }
        finally
        {
            IsImporting = false;
        }
    }

    public void InstallScreenSaver(bool systemWide = true)
    {
        ErrorMessage = null;
        try
        {
            FlushConfigSave();
            ScreenSaverInstaller.InstallAndActivate(systemWide);
            InstallState = ScreenSaverInstaller.GetCurrentState();
            StatusMessage = InstallState == ScreenSaverInstallState.InstalledSystemWide
                ? "Installed SpotiSaver.scr to System32 and set as active screen saver."
                : "Registered SpotiSaver as your active per-user Windows screen saver.";
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
        }
    }

    public void ClearArtworkCache()
    {
        ArtworkSyncService.ClearCache();
        Manifest = new ArtworkManifest();
        CacheFootprint = ArtworkSyncService.CacheFootprintDescription();
        StatusMessage = "Cleared cached album covers.";
    }

    public void ResetAppearanceDefaults()
    {
        var defaults = new SpotiSaverConfig();
        Config = Config with
        {
            TileStyle = defaults.TileStyle,
            Rows = defaults.Rows,
            TileGap = defaults.TileGap,
            CornerRadiusRatio = defaults.CornerRadiusRatio,
            MotionStyle = defaults.MotionStyle,
            SwapInterval = defaults.SwapInterval,
            SpringEnergy = defaults.SpringEnergy,
            BackgroundStyle = defaults.BackgroundStyle,
            ShowSubtleBorder = defaults.ShowSubtleBorder
        };
    }

    public void SetBackgroundRefresh(BackgroundRefreshSchedule schedule)
    {
        ErrorMessage = null;
        var previous = Config.BackgroundRefresh;
        Config = Config with { BackgroundRefresh = schedule };
        FlushConfigSave();

        try
        {
            BackgroundSyncScheduler.Apply(schedule, ScreenSaverInstaller.CurrentExecutablePath);
            StatusMessage = schedule switch
            {
                BackgroundRefreshSchedule.Off => "Background refresh disabled.",
                BackgroundRefreshSchedule.Daily => "Scheduled daily headless refresh via Task Scheduler (0 MB idle).",
                BackgroundRefreshSchedule.Weekly => "Scheduled weekly headless refresh via Task Scheduler (0 MB idle).",
                _ => string.Empty
            };
        }
        catch (Exception ex)
        {
            Config = Config with { BackgroundRefresh = previous };
            FlushConfigSave();
            ErrorMessage = ex.Message;
        }
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
