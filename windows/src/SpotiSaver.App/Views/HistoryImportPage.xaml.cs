using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using SpotiSaver.App.ViewModels;
using SpotiSaver.Core.Models;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace SpotiSaver.App.Views;

public sealed partial class HistoryImportPage : Page
{
    private readonly AppViewModel _model;
    private bool _syncing;

    public HistoryImportPage()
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

            ChooseFilesButton.IsEnabled = !_model.IsImporting;
            ChooseFolderButton.IsEnabled = !_model.IsImporting;
            ImportRing.IsActive = _model.IsImporting;
            ImportRing.Visibility = _model.IsImporting ? Visibility.Visible : Visibility.Collapsed;

            GroupingCombo.SelectedIndex = cfg.HistoryGrouping == HistoryGrouping.Albums ? 0 : 1;
            RankingCombo.SelectedIndex = cfg.HistoryRanking == HistoryRankingMetric.ListeningTime ? 0 : 1;

            MinPlaySlider.Value = cfg.MinimumPlaySeconds;
            MinPlayValueText.Text = $"{cfg.MinimumPlaySeconds} s";

            if (_model.HistoryIndex is { } idx)
            {
                SummaryPanel.Visibility = Visibility.Visible;
                StreamsCard.Description = $"From {idx.FileCount} file{(idx.FileCount == 1 ? "" : "s")} imported {idx.ImportedAt.LocalDateTime:g}.";
                StreamsCountText.Text = $"{idx.QualifyingStreams:N0} listens";
                CatalogCountText.Text = $"{idx.TopAlbums.Count} albums · {idx.TopTracks.Count} songs";

                if (!string.IsNullOrEmpty(idx.EarliestTimestamp) && !string.IsNullOrEmpty(idx.LatestTimestamp))
                {
                    DateSpanCard.Visibility = Visibility.Visible;
                    var start = idx.EarliestTimestamp.Length >= 10 ? idx.EarliestTimestamp[..10] : idx.EarliestTimestamp;
                    var end = idx.LatestTimestamp.Length >= 10 ? idx.LatestTimestamp[..10] : idx.LatestTimestamp;
                    DateSpanText.Text = $"{start} to {end}";
                }
                else
                {
                    DateSpanCard.Visibility = Visibility.Collapsed;
                }
            }
            else
            {
                SummaryPanel.Visibility = Visibility.Collapsed;
            }
        }
        finally
        {
            _syncing = false;
        }
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        if (e.DataView.Contains(StandardDataFormats.StorageItems))
            e.AcceptedOperation = DataPackageOperation.Copy;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems))
            return;

        var items = await e.DataView.GetStorageItemsAsync();
        var paths = items.Select(i => i.Path).Where(p => !string.IsNullOrEmpty(p)).ToList();
        if (paths.Count > 0)
            await _model.ImportHistoryPathsAsync(paths);
    }

    private async void OnChooseFilesClick(object sender, RoutedEventArgs e)
    {
        if (App.MainSettingsWindow is null) return;
        var picker = new FileOpenPicker();
        picker.FileTypeFilter.Add(".json");
        InitializeWithWindow.Initialize(picker, App.MainSettingsWindow.Hwnd);

        var files = await picker.PickMultipleFilesAsync();
        if (files is { Count: > 0 })
            await _model.ImportHistoryPathsAsync(files.Select(f => f.Path));
    }

    private async void OnChooseFolderClick(object sender, RoutedEventArgs e)
    {
        if (App.MainSettingsWindow is null) return;
        var picker = new FolderPicker();
        picker.FileTypeFilter.Add("*");
        InitializeWithWindow.Initialize(picker, App.MainSettingsWindow.Hwnd);

        var folder = await picker.PickSingleFolderAsync();
        if (folder is not null)
            await _model.ImportHistoryPathsAsync([folder.Path]);
    }

    private void OnGroupingChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var grouping = GroupingCombo.SelectedIndex == 0 ? HistoryGrouping.Albums : HistoryGrouping.Tracks;
        _model.UpdateConfig(c => c with { HistoryGrouping = grouping });
    }

    private void OnRankingChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var ranking = RankingCombo.SelectedIndex == 0 ? HistoryRankingMetric.ListeningTime : HistoryRankingMetric.PlayCount;
        _model.UpdateConfig(c => c with { HistoryRanking = ranking });
    }

    private void OnMinPlayChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        var secs = (int)Math.Round(e.NewValue);
        MinPlayValueText.Text = $"{secs} s";
        _model.UpdateConfig(c => c with { MinimumPlaySeconds = secs });
    }
}
