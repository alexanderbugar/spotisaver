using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SpotiSaver.App.Interop;
using SpotiSaver.App.ViewModels;
using SpotiSaver.Core.Models;

namespace SpotiSaver.App.Views;

public sealed partial class OverviewPage : Page
{
    private readonly AppViewModel _model;

    public OverviewPage()
    {
        _model = App.Model;
        InitializeComponent();
        Loaded += (_, _) =>
        {
            _model.PropertyChanged += OnModelChanged;
            Refresh();
        };
        Unloaded += (_, _) => _model.PropertyChanged -= OnModelChanged;
    }

    private void OnModelChanged(object? sender, PropertyChangedEventArgs e) => Refresh();

    private void Refresh()
    {
        switch (_model.InstallState)
        {
            case ScreenSaverInstallState.InstalledSystemWide:
                InstallStatusText.Text = "Installed (System32)";
                InstallCard.Description = "Installed in C:\\Windows\\System32\\SpotiSaver.scr and active in Windows Screen Saver Settings.";
                InstallButton.Content = "Reinstall";
                break;
            case ScreenSaverInstallState.InstalledPerUser:
                InstallStatusText.Text = "Active (Per-User)";
                InstallCard.Description = "Registered for your Windows user account via HKCU\\Control Panel\\Desktop.";
                InstallButton.Content = "Install to System32";
                break;
            case ScreenSaverInstallState.UpdateAvailable:
                InstallStatusText.Text = "Update ready";
                InstallCard.Description = "A newer SpotiSaver.scr build is ready to install.";
                InstallButton.Content = "Update";
                break;
            default:
                InstallStatusText.Text = "Not installed";
                InstallCard.Description = "Install SpotiSaver.scr so it appears in Windows 11 Screen Saver Settings.";
                InstallButton.Content = "Install & Activate";
                break;
        }

        if (_model.IsAuthenticated)
        {
            var user = _model.Profile?.DisplayName ?? _model.Profile?.Id ?? "Spotify user";
            ConnectionCard.Description = $"Signed in as {user}.";
            ConnectionStatusText.Text = "Connected";
            SetupSpotifyButton.Visibility = Visibility.Collapsed;
        }
        else
        {
            ConnectionCard.Description = "Sign in with your Spotify Personal app to sync album covers.";
            ConnectionStatusText.Text = "Not connected";
            SetupSpotifyButton.Visibility = Visibility.Visible;
        }

        SyncCard.Description = _model.Manifest.Items.Count == 0
            ? $"Active source: {_model.Config.SourceMode.Title()}."
            : $"Active source: {_model.Config.SourceMode.Title()}. Cached {_model.CacheFootprint}.";

        SyncRing.IsActive = _model.IsSyncing;
        SyncRing.Visibility = _model.IsSyncing ? Visibility.Visible : Visibility.Collapsed;
        SyncNowButton.IsEnabled = _model.IsAuthenticated && !_model.IsSyncing;
    }

    private void OnInstallClick(object sender, RoutedEventArgs e) =>
        _model.InstallScreenSaver(systemWide: true);

    private void OnOpenWindowsSettingsClick(object sender, RoutedEventArgs e) =>
        ScreenSaverInstaller.OpenWindowsScreenSaverSettings();

    private void OnSetupSpotifyClick(object sender, RoutedEventArgs e) =>
        App.MainSettingsWindow?.NavigateToTag("spotify");

    private async void OnSyncNowClick(object sender, RoutedEventArgs e) =>
        await _model.SyncArtworkAsync();
}
