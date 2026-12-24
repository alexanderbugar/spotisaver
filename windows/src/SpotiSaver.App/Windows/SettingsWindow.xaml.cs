using System.ComponentModel;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using SpotiSaver.App.ViewModels;
using SpotiSaver.App.Views;
using Windows.Graphics;
using WinRT.Interop;

namespace SpotiSaver.App.Windows;

public sealed partial class SettingsWindow : Window
{
    private readonly AppViewModel _model;
    private bool _syncingSelection;

    private static readonly Dictionary<string, Type> PageMap = new(StringComparer.OrdinalIgnoreCase)
    {
        ["overview"] = typeof(OverviewPage),
        ["appearance"] = typeof(AppearancePage),
        ["source"] = typeof(MusicSourcePage),
        ["history"] = typeof(HistoryImportPage),
        ["spotify"] = typeof(SpotifyPage),
        ["about"] = typeof(AboutPage)
    };

    public SettingsWindow(AppViewModel model)
    {
        _model = model;
        InitializeComponent();

        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);

        ConfigureWindowSize();

        _model.PropertyChanged += OnModelPropertyChanged;
        Activated += OnWindowActivated;
        Closed += OnWindowClosed;

        NavigateToTag("overview");
        SyncErrorBar();
    }

    public IntPtr Hwnd => WindowNative.GetWindowHandle(this);

    public void NavigateToTag(string tag)
    {
        if (!PageMap.TryGetValue(tag, out var pageType))
            return;

        if (ContentFrame.CurrentSourcePageType != pageType)
            ContentFrame.Navigate(pageType);

        SelectMenuItemByTag(tag);
    }

    private void ConfigureWindowSize()
    {
        var windowId = Win32Interop.GetWindowIdFromWindow(Hwnd);
        var appWindow = AppWindow.GetFromWindowId(windowId);
        appWindow.Resize(new SizeInt32(980, 720));

        if (DisplayArea.GetFromWindowId(windowId, DisplayAreaFallback.Primary) is { } display)
        {
            var work = display.WorkArea;
            var x = work.X + (work.Width - 980) / 2;
            var y = work.Y + (work.Height - 720) / 2;
            appWindow.Move(new PointInt32(Math.Max(work.X, x), Math.Max(work.Y, y)));
        }
    }

    private void OnWindowActivated(object sender, WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState != WindowActivationState.Deactivated)
            _model.RefreshInstallState();
    }

    private void OnWindowClosed(object sender, WindowEventArgs args)
    {
        _model.PropertyChanged -= OnModelPropertyChanged;
        _model.DismissFullScreenPreview();
        _model.FlushConfigSave();
    }

    private void OnModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppViewModel.ErrorMessage))
            SyncErrorBar();
    }

    private void SyncErrorBar()
    {
        var err = _model.ErrorMessage;
        if (!string.IsNullOrWhiteSpace(err))
        {
            GlobalErrorBar.Title = "Attention";
            GlobalErrorBar.Message = err;
            GlobalErrorBar.IsOpen = true;
        }
        else
        {
            GlobalErrorBar.IsOpen = false;
        }
    }

    private void OnErrorBarClosed(InfoBar sender, InfoBarClosedEventArgs args)
    {
        if (_model.ErrorMessage is not null)
            _model.ErrorMessage = null;
    }

    private void OnPreviewClick(object sender, RoutedEventArgs e) =>
        _model.LaunchFullScreenPreview();

    private void OnNavigationSelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (_syncingSelection) return;
        if (args.SelectedItemContainer is NavigationViewItem item && item.Tag is string tag)
            NavigateToTag(tag);
    }

    private void OnNavigationBackRequested(NavigationView sender, NavigationViewBackRequestedEventArgs args)
    {
        if (ContentFrame.CanGoBack)
            ContentFrame.GoBack();
    }

    private void OnFrameNavigated(object sender, NavigationEventArgs e)
    {
        NavView.IsBackEnabled = ContentFrame.CanGoBack;
        var match = PageMap.FirstOrDefault(kv => kv.Value == e.SourcePageType);
        if (!string.IsNullOrEmpty(match.Key))
            SelectMenuItemByTag(match.Key);
    }

    private void SelectMenuItemByTag(string tag)
    {
        _syncingSelection = true;
        try
        {
            foreach (var obj in NavView.MenuItems)
            {
                if (obj is NavigationViewItem item && string.Equals(item.Tag as string, tag, StringComparison.OrdinalIgnoreCase))
                {
                    NavView.SelectedItem = item;
                    break;
                }
            }
        }
        finally
        {
            _syncingSelection = false;
        }
    }

    private void OnSearchTextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput)
            return;

        var results = SettingsCatalog.Search(sender.Text);
        sender.ItemsSource = results;
    }

    private void OnSearchSuggestionChosen(AutoSuggestBox sender, AutoSuggestBoxSuggestionChosenEventArgs args)
    {
        if (args.SelectedItem is SettingsSearchEntry entry)
        {
            NavigateToTag(entry.PageTag);
            sender.Text = string.Empty;
        }
    }

    private void OnSearchQuerySubmitted(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        if (args.ChosenSuggestion is SettingsSearchEntry chosen)
        {
            NavigateToTag(chosen.PageTag);
            sender.Text = string.Empty;
            return;
        }

        var first = SettingsCatalog.Search(args.QueryText).FirstOrDefault();
        if (first is not null)
        {
            NavigateToTag(first.PageTag);
            sender.Text = string.Empty;
        }
    }
}
