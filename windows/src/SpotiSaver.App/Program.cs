using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using SpotiSaver.Core.Services;

namespace SpotiSaver.App;

public enum AppLaunchMode
{
    Settings,
    ScreenSaver
}

public static class Program
{
    public static AppLaunchMode LaunchMode { get; private set; } = AppLaunchMode.Settings;

    [DllImport("Microsoft.ui.xaml.dll")]
    private static extern void XamlCheckProcessRequirements();

    [STAThread]
    public static int Main(string[] args)
    {
        // 1. Headless Task Scheduler refresh: run and exit immediately with ZERO WinUI/GPU startup.
        if (HasFlag(args, "--sync"))
        {
            var force = HasFlag(args, "--force");
            return BackgroundSyncScheduler.RunHeadlessSyncAsync(force).GetAwaiter().GetResult();
        }

        // 2. Parse Windows screensaver flags (/s, /c, /p) as well as friendly CLI flags.
        LaunchMode = ResolveLaunchMode(args, out var shouldExitImmediately);
        if (shouldExitImmediately)
            return 0;

        // 3. Boot WinUI 3 / Windows App SDK cleanly.
        XamlCheckProcessRequirements();
        WinRT.ComWrappersSupport.InitializeComWrappers();

        Application.Start(_ =>
        {
            var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(context);
            _ = new App();
        });

        return 0;
    }

    private static AppLaunchMode ResolveLaunchMode(string[] args, out bool exitImmediately)
    {
        exitImmediately = false;
        if (args.Length == 0)
            return AppLaunchMode.Settings;

        var first = args[0].Trim().ToLowerInvariant();
        if (first is "--screensaver" or "/s" or "-s")
            return AppLaunchMode.ScreenSaver;

        if (first is "--settings" || first.StartsWith("/c", StringComparison.Ordinal) || first.StartsWith("-c", StringComparison.Ordinal))
            return AppLaunchMode.Settings;

        // /p <HWND> is handled natively by SpotiSaver.scr (Win32 GDI+ stub). If SpotiSaver.exe is
        // ever invoked directly with /p, exit cleanly so we never spawn a broken top-level window.
        if (first.StartsWith("/p", StringComparison.Ordinal) || first.StartsWith("-p", StringComparison.Ordinal))
        {
            exitImmediately = true;
            return AppLaunchMode.Settings;
        }

        return AppLaunchMode.Settings;
    }

    private static bool HasFlag(string[] args, string flag) =>
        args.Any(a => string.Equals(a, flag, StringComparison.OrdinalIgnoreCase));
}
