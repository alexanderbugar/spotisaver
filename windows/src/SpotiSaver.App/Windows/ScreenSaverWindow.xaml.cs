using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using SpotiSaver.Core.Models;
using Windows.System;
using WinRT.Interop;

namespace SpotiSaver.App.Windows;

/// <summary>
/// Borderless, solid-backdrop full-screen WinUI 3 window hosting one monitor's MosaicCanvas.
/// Deliberately avoids Mica/Acrylic so DWM transitions on WinSta0\Screen-saver stay rock-solid.
/// </summary>
public sealed partial class ScreenSaverWindow : Window
{
    private readonly bool _isPreviewMode;

    public event EventHandler? DismissRequested;
    public event EventHandler? ManualSwapRequested;

    public ScreenSaverWindow(
        DisplayArea targetDisplay,
        SpotiSaverConfig config,
        ArtworkManifest manifest,
        bool isPreviewMode)
    {
        _isPreviewMode = isPreviewMode;
        InitializeComponent();

        ConfigureFullScreenOnDisplay(targetDisplay);

        Canvas.IsPreviewSurface = false;
        Canvas.Update(config, manifest);
        EmptyHintBanner.Visibility = manifest.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        Activated += (_, _) => RootGrid.Focus(FocusState.Programmatic);
    }

    public void StartMotion() => Canvas.StartMotion();
    public void StopMotion() => Canvas.StopMotion();
    public void TriggerSwap() => Canvas.TriggerSingleSwap();

    public void Reload(SpotiSaverConfig config, ArtworkManifest manifest)
    {
        Canvas.Update(config, manifest);
        EmptyHintBanner.Visibility = manifest.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ConfigureFullScreenOnDisplay(DisplayArea display)
    {
        var hwnd = WindowNative.GetWindowHandle(this);
        var windowId = Win32Interop.GetWindowIdFromWindow(hwnd);
        var appWindow = AppWindow.GetFromWindowId(windowId);

        appWindow.IsShownInSwitchers = false;

        // Move to target monitor's bounds BEFORE switching to borderless fullscreen so WinUI targets that display.
        appWindow.MoveAndResize(display.OuterBounds);
        appWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
    }

    private void OnRootPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        DismissRequested?.Invoke(this, EventArgs.Empty);
    }

    private void OnRootPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        // Real screensaver mouse-move dismissal uses a 10px jitter threshold in ScreenSaverHost.
    }

    private void OnRootKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (_isPreviewMode)
        {
            if (e.Key == VirtualKey.Escape)
            {
                DismissRequested?.Invoke(this, EventArgs.Empty);
                e.Handled = true;
            }
            else if (e.Key == VirtualKey.Space)
            {
                ManualSwapRequested?.Invoke(this, EventArgs.Empty);
                e.Handled = true;
            }
            return;
        }

        // Real screensaver mode: any key exits immediately.
        DismissRequested?.Invoke(this, EventArgs.Empty);
        e.Handled = true;
    }
}
