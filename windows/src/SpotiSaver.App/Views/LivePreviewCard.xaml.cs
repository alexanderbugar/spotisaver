using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SpotiSaver.App.ViewModels;

namespace SpotiSaver.App.Views;

public sealed partial class LivePreviewCard : UserControl
{
    private AppViewModel? _model;

    public LivePreviewCard()
    {
        InitializeComponent();
        Loaded += OnLoaded;
        Unloaded += OnUnloaded;
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        _model = App.Model;
        if (_model is null) return;

        _model.ConfigOrManifestChanged += OnConfigOrManifestChanged;
        _model.PreviewSwapRequested += OnPreviewSwapRequested;
        _model.PropertyChanged += OnModelPropertyChanged;

        SyncVisuals();
        PreviewCanvas.StartMotion();
    }

    private void OnUnloaded(object sender, RoutedEventArgs e)
    {
        PreviewCanvas.StopMotion();
        if (_model is null) return;

        _model.ConfigOrManifestChanged -= OnConfigOrManifestChanged;
        _model.PreviewSwapRequested -= OnPreviewSwapRequested;
        _model.PropertyChanged -= OnModelPropertyChanged;
    }

    private void OnConfigOrManifestChanged(object? sender, EventArgs e) => SyncVisuals();
    private void OnPreviewSwapRequested(object? sender, EventArgs e) => PreviewCanvas.TriggerSingleSwap();

    private void OnModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppViewModel.StatusMessage))
            StatusText.Text = _model?.StatusMessage ?? string.Empty;
    }

    private void SyncVisuals()
    {
        if (_model is null) return;

        PreviewCanvas.Update(_model.Config, _model.Manifest);
        StatusText.Text = _model.StatusMessage;

        if (_model.Manifest.Items.Count == 0)
        {
            AttributionGlyph.Visibility = Visibility.Collapsed;
            CaptionText.Text = "Studio Preview · Connect Spotify to load your covers";
        }
        else
        {
            AttributionGlyph.Visibility = Visibility.Visible;
            CaptionText.Text = $"{_model.Manifest.Items.Count} covers · {_model.Manifest.SourceDescription}";
        }
    }

    private void OnSwapTileClick(object sender, RoutedEventArgs e) =>
        _model?.TriggerPreviewSwap();

    private void OnFullScreenPreviewClick(object sender, RoutedEventArgs e) =>
        _model?.LaunchFullScreenPreview();
}
