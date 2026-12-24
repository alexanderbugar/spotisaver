using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SpotiSaver.App.ViewModels;

namespace SpotiSaver.App.Views;

public sealed partial class AboutPage : Page
{
    private readonly AppViewModel _model;

    public AboutPage()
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
        CacheCard.Description = $"Currently storing {_model.CacheFootprint} under %LocalAppData%\\SpotiSaver for offline playback.";
        ClearCacheButton.IsEnabled = _model.Manifest.Items.Count > 0;
    }

    private async void OnClearCacheClick(object sender, RoutedEventArgs e)
    {
        var dialog = new ContentDialog
        {
            Title = "Clear cached artwork?",
            Content = "Locally cached album covers will be removed. Your Spotify sign-in and imported history index won't change.",
            PrimaryButtonText = "Clear Cache",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot
        };

        var result = await dialog.ShowAsync();
        if (result == ContentDialogResult.Primary)
            _model.ClearArtworkCache();
    }
}
