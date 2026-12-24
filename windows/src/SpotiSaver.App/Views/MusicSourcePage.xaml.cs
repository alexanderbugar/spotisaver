using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using SpotiSaver.App.ViewModels;
using SpotiSaver.Core.Models;

namespace SpotiSaver.App.Views;

public sealed partial class MusicSourcePage : Page
{
    private readonly AppViewModel _model;
    private bool _syncing;

    public MusicSourcePage()
    {
        _model = App.Model;
        InitializeComponent();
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
            var cfg = _model.Config;

            SourceModeCombo.SelectedIndex = cfg.SourceMode switch
            {
                MusicSourceMode.TopSongs => 0,
                MusicSourceMode.AllTimeHistory => 1,
                MusicSourceMode.SavedAlbums => 2,
                MusicSourceMode.LikedSongs => 3,
                MusicSourceMode.Combined => 4,
                _ => 0
            };
            SourceModeCard.Description = cfg.SourceMode.Detail();

            TopRangeCombo.SelectedIndex = cfg.TopSongsTimeRange switch
            {
                SpotifyTimeRange.ShortTerm => 0,
                SpotifyTimeRange.MediumTerm => 1,
                SpotifyTimeRange.LongTerm => 2,
                _ => 1
            };

            bool showTopRange = cfg.SourceMode == MusicSourceMode.TopSongs ||
                                (cfg.SourceMode == MusicSourceMode.Combined && cfg.IncludeTopSongsInMix);
            TopSongsRangeCard.Visibility = showTopRange ? Visibility.Visible : Visibility.Collapsed;

            CombinedPanel.Visibility = cfg.SourceMode == MusicSourceMode.Combined ? Visibility.Visible : Visibility.Collapsed;
            MixHistoryCard.Description = _model.HistoryIndex is null
                ? "Import Spotify history JSON files to include."
                : "Include ranked albums from your imported history.";

            MixHistoryToggle.IsOn = cfg.IncludeHistoryInMix;
            MixTopSongsToggle.IsOn = cfg.IncludeTopSongsInMix;
            MixSavedAlbumsToggle.IsOn = cfg.IncludeSavedAlbumsInMix;
            MixLikedSongsToggle.IsOn = cfg.IncludeLikedSongsInMix;

            MaxAlbumsSlider.Value = cfg.MaxAlbums;
            MaxAlbumsValueText.Text = cfg.MaxAlbums.ToString();

            BackgroundRefreshCombo.SelectedIndex = cfg.BackgroundRefresh switch
            {
                BackgroundRefreshSchedule.Daily => 1,
                BackgroundRefreshSchedule.Weekly => 2,
                _ => 0
            };

            RefreshCard.Description = _model.Manifest.Items.Count == 0
                ? "No covers cached yet."
                : $"Last synced {_model.Manifest.UpdatedAt.LocalDateTime:g} ({_model.Manifest.Items.Count} covers).";

            SyncRing.IsActive = _model.IsSyncing;
            SyncRing.Visibility = _model.IsSyncing ? Visibility.Visible : Visibility.Collapsed;
            SyncNowButton.IsEnabled = _model.IsAuthenticated && !_model.IsSyncing;
        }
        finally
        {
            _syncing = false;
        }
    }

    private void OnSourceModeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var mode = SourceModeCombo.SelectedIndex switch
        {
            1 => MusicSourceMode.AllTimeHistory,
            2 => MusicSourceMode.SavedAlbums,
            3 => MusicSourceMode.LikedSongs,
            4 => MusicSourceMode.Combined,
            _ => MusicSourceMode.TopSongs
        };
        _model.UpdateConfig(c => c with { SourceMode = mode });
        SyncFromModel();
    }

    private void OnTopRangeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var range = TopRangeCombo.SelectedIndex switch
        {
            0 => SpotifyTimeRange.ShortTerm,
            2 => SpotifyTimeRange.LongTerm,
            _ => SpotifyTimeRange.MediumTerm
        };
        _model.UpdateConfig(c => c with { TopSongsTimeRange = range });
    }

    private void OnMixToggleChanged(object sender, RoutedEventArgs e)
    {
        if (_syncing) return;
        _model.UpdateConfig(c => c with
        {
            IncludeHistoryInMix = MixHistoryToggle.IsOn,
            IncludeTopSongsInMix = MixTopSongsToggle.IsOn,
            IncludeSavedAlbumsInMix = MixSavedAlbumsToggle.IsOn,
            IncludeLikedSongsInMix = MixLikedSongsToggle.IsOn
        });
        SyncFromModel();
    }

    private void OnMaxAlbumsChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        var max = (int)Math.Round(e.NewValue);
        MaxAlbumsValueText.Text = max.ToString();
        _model.UpdateConfig(c => c with { MaxAlbums = max });
    }

    private void OnBackgroundRefreshChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var schedule = BackgroundRefreshCombo.SelectedIndex switch
        {
            1 => BackgroundRefreshSchedule.Daily,
            2 => BackgroundRefreshSchedule.Weekly,
            _ => BackgroundRefreshSchedule.Off
        };
        _model.SetBackgroundRefresh(schedule);
    }

    private async void OnSyncNowClick(object sender, RoutedEventArgs e) =>
        await _model.SyncArtworkAsync();
}
