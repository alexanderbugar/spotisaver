using System.ComponentModel;
using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SpotiSaver.App.ViewModels;
using SpotiSaver.Core.Models;
using Windows.ApplicationModel.DataTransfer;

namespace SpotiSaver.App.Views;

public sealed partial class SpotifyPage : Page
{
    private readonly AppViewModel _model;
    private bool _syncing;

    public SpotifyPage()
    {
        _model = App.Model;
        InitializeComponent();
        RedirectUriText.Text = SpotiSaverConfig.DefaultRedirectUri;

        Loaded += (_, _) =>
        {
            _model.PropertyChanged += OnModelChanged;
            SyncFromModel();
        };
        Unloaded += (_, _) => _model.PropertyChanged -= OnModelChanged;
    }

    private void OnModelChanged(object? sender, PropertyChangedEventArgs e) => SyncFromModel();

    private void SyncFromModel()
    {
        _syncing = true;
        try
        {
            if (ClientIdBox.Text != _model.Config.SpotifyClientId)
                ClientIdBox.Text = _model.Config.SpotifyClientId;

            if (_model.IsSigningIn)
            {
                AccountCard.Description = "Finish authorizing in your browser.";
                AccountStatusText.Text = "Authorizing...";
                CancelSignInButton.Visibility = Visibility.Visible;
                SignOutButton.Visibility = Visibility.Collapsed;
                SignInButton.Visibility = Visibility.Collapsed;
            }
            else if (_model.IsAuthenticated)
            {
                var name = _model.Profile?.DisplayName ?? _model.Profile?.Id;
                var tier = !string.IsNullOrEmpty(_model.Profile?.Product) ? $" ({char.ToUpperInvariant(_model.Profile.Product[0]) + _model.Profile.Product[1..]})" : "";
                AccountCard.Description = name is not null
                    ? $"Signed in as {name}{tier}."
                    : "Signed in with Windows DPAPI-protected tokens.";
                AccountStatusText.Text = _model.QuotaExceeded ? "Quota paused" : "Connected";
                CancelSignInButton.Visibility = Visibility.Collapsed;
                SignOutButton.Visibility = Visibility.Visible;
                SignInButton.Visibility = Visibility.Collapsed;
            }
            else
            {
                AccountCard.Description = "Sign in using Authorization Code with PKCE.";
                AccountStatusText.Text = "Signed out";
                CancelSignInButton.Visibility = Visibility.Collapsed;
                SignOutButton.Visibility = Visibility.Collapsed;
                SignInButton.Visibility = Visibility.Visible;
                SignInButton.IsEnabled = !string.IsNullOrWhiteSpace(_model.Config.SpotifyClientId);
            }
        }
        finally
        {
            _syncing = false;
        }
    }

    private void OnClientIdChanged(object sender, TextChangedEventArgs e)
    {
        if (_syncing) return;
        _model.UpdateConfig(c => c with { SpotifyClientId = ClientIdBox.Text });
        SignInButton.IsEnabled = !string.IsNullOrWhiteSpace(ClientIdBox.Text);
    }

    private async void OnCopyRedirectClick(object sender, RoutedEventArgs e)
    {
        var pkg = new DataPackage();
        pkg.SetText(SpotiSaverConfig.DefaultRedirectUri);
        Clipboard.SetContent(pkg);

        CopyRedirectButton.Content = "Copied";
        await Task.Delay(1600);
        CopyRedirectButton.Content = "Copy";
    }

    private async void OnSignInClick(object sender, RoutedEventArgs e) =>
        await _model.SignInWithSpotifyAsync();

    private void OnCancelSignInClick(object sender, RoutedEventArgs e) =>
        _model.CancelSignIn();

    private void OnSignOutClick(object sender, RoutedEventArgs e) =>
        _model.SignOutSpotify();

    private void OnOpenDashboardClick(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo
        {
            FileName = "https://developer.spotify.com/dashboard",
            UseShellExecute = true
        });
    }
}
