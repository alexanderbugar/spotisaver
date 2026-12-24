using Microsoft.UI.Xaml;
using SpotiSaver.App.Interop;
using SpotiSaver.App.ViewModels;
using SpotiSaver.App.Windows;

namespace SpotiSaver.App;

public partial class App : Application
{
    public static AppViewModel Model { get; private set; } = null!;
    public static SettingsWindow? MainSettingsWindow { get; private set; }
    private ScreenSaverHost? _screenSaverHost;

    public App()
    {
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // Persist current exe path so SpotiSaver.scr in System32 always finds SpotiSaver.exe.
        ScreenSaverInstaller.RecordExecutableLocation();

        if (Program.LaunchMode == AppLaunchMode.ScreenSaver)
        {
            _screenSaverHost = new ScreenSaverHost(isPreviewMode: false);
            _screenSaverHost.Dismissed += (_, _) => Exit();
            _screenSaverHost.Start();
            return;
        }

        Model = new AppViewModel();
        MainSettingsWindow = new SettingsWindow(Model);
        MainSettingsWindow.Activate();
    }
}
