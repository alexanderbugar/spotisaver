using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using SpotiSaver.App.ViewModels;
using SpotiSaver.Core.Models;

namespace SpotiSaver.App.Views;

public sealed partial class AppearancePage : Page
{
    private readonly AppViewModel _model;
    private bool _syncing;

    public AppearancePage()
    {
        _model = App.Model;
        InitializeComponent();
        Loaded += (_, _) => SyncFromModel();
    }

    private void SyncFromModel()
    {
        _syncing = true;
        try
        {
            var cfg = _model.Config;

            TileStyleCombo.SelectedIndex = cfg.TileStyle == TileVisualStyle.Squircle ? 0 : 1;
            RowsSlider.Value = cfg.Rows;
            RowsValueText.Text = cfg.Rows.ToString();

            GapSlider.Value = cfg.TileGap;
            GapValueText.Text = $"{Math.Round(cfg.TileGap):0} px";

            var pct = Math.Round(cfg.CornerRadiusRatio * 100.0);
            CornerSlider.Value = pct;
            CornerValueText.Text = $"{pct:0}%";

            BorderToggle.IsOn = cfg.ShowSubtleBorder;

            var squircleVis = cfg.TileStyle == TileVisualStyle.Squircle ? Visibility.Visible : Visibility.Collapsed;
            TileGapCard.Visibility = squircleVis;
            CornerRadiusCard.Visibility = squircleVis;
            BorderCard.Visibility = squircleVis;

            BackdropCombo.SelectedIndex = cfg.BackgroundStyle switch
            {
                MosaicBackgroundStyle.Obsidian => 0,
                MosaicBackgroundStyle.PureBlack => 1,
                MosaicBackgroundStyle.WarmCharcoal => 2,
                _ => 0
            };

            MotionStyleCombo.SelectedIndex = cfg.MotionStyle switch
            {
                TileMotionStyle.SpringFlip => 0,
                TileMotionStyle.SpringScale => 1,
                TileMotionStyle.Crossfade => 2,
                _ => 0
            };

            IntervalSlider.Value = cfg.SwapInterval;
            IntervalValueText.Text = $"{cfg.SwapInterval:0.0} s";

            SpringEnergySlider.Value = cfg.SpringEnergy;
            SpringEnergyValueText.Text = $"{cfg.SpringEnergy:0.00}×";
        }
        finally
        {
            _syncing = false;
        }
    }

    private void OnTileStyleChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var style = TileStyleCombo.SelectedIndex == 0 ? TileVisualStyle.Squircle : TileVisualStyle.EdgeToEdge;
        _model.UpdateConfig(c => c with { TileStyle = style });
        SyncFromModel();
    }

    private void OnRowsChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        var rows = (int)Math.Round(e.NewValue);
        RowsValueText.Text = rows.ToString();
        _model.UpdateConfig(c => c with { Rows = rows });
    }

    private void OnGapChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        GapValueText.Text = $"{Math.Round(e.NewValue):0} px";
        _model.UpdateConfig(c => c with { TileGap = e.NewValue });
    }

    private void OnCornerChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        CornerValueText.Text = $"{Math.Round(e.NewValue):0}%";
        _model.UpdateConfig(c => c with { CornerRadiusRatio = e.NewValue / 100.0 });
    }

    private void OnBorderToggled(object sender, RoutedEventArgs e)
    {
        if (_syncing) return;
        _model.UpdateConfig(c => c with { ShowSubtleBorder = BorderToggle.IsOn });
    }

    private void OnBackdropChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var style = BackdropCombo.SelectedIndex switch
        {
            1 => MosaicBackgroundStyle.PureBlack,
            2 => MosaicBackgroundStyle.WarmCharcoal,
            _ => MosaicBackgroundStyle.Obsidian
        };
        _model.UpdateConfig(c => c with { BackgroundStyle = style });
    }

    private void OnMotionStyleChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncing) return;
        var style = MotionStyleCombo.SelectedIndex switch
        {
            1 => TileMotionStyle.SpringScale,
            2 => TileMotionStyle.Crossfade,
            _ => TileMotionStyle.SpringFlip
        };
        _model.UpdateConfig(c => c with { MotionStyle = style });
    }

    private void OnIntervalChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        IntervalValueText.Text = $"{e.NewValue:0.0} s";
        _model.UpdateConfig(c => c with { SwapInterval = e.NewValue });
    }

    private void OnSpringEnergyChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_syncing) return;
        SpringEnergyValueText.Text = $"{e.NewValue:0.00}×";
        _model.UpdateConfig(c => c with { SpringEnergy = e.NewValue });
    }

    private void OnResetDefaultsClick(object sender, RoutedEventArgs e)
    {
        _model.ResetAppearanceDefaults();
        SyncFromModel();
    }
}
