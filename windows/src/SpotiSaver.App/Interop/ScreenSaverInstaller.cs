using System.Diagnostics;
using Microsoft.Win32;

namespace SpotiSaver.App.Interop;

public enum ScreenSaverInstallState
{
    NotInstalled,
    InstalledPerUser,
    InstalledSystemWide,
    UpdateAvailable
}

/// <summary>
/// Manages installing and registering SpotiSaver as the active Windows 11 screen saver.
/// Supports both zero-UAC per-user registration (HKCU\Control Panel\Desktop\SCRNSAVE.EXE) and
/// System32 installation of the lightweight SpotiSaver.scr stub so it appears in Windows Screen Saver Settings.
/// </summary>
public static class ScreenSaverInstaller
{
    private const string DesktopKeyPath = @"Control Panel\Desktop";
    private const string AppRegKeyPath = @"Software\SpotiSaver";

    public static string CurrentExecutablePath =>
        Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "SpotiSaver.exe");

    public static string? BundledScrStubPath
    {
        get
        {
            var candidate = Path.Combine(AppContext.BaseDirectory, "SpotiSaver.scr");
            return File.Exists(candidate) ? candidate : null;
        }
    }

    public static string System32ScrPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "SpotiSaver.scr");

    public static void RecordExecutableLocation()
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(AppRegKeyPath);
            key.SetValue("AppExePath", CurrentExecutablePath, RegistryValueKind.String);
        }
        catch
        {
            // Non-fatal registry write failure.
        }
    }

    public static ScreenSaverInstallState GetCurrentState()
    {
        try
        {
            var bundled = BundledScrStubPath;
            var sysScr = System32ScrPath;

            if (File.Exists(sysScr))
            {
                if (bundled is not null &&
                    File.GetLastWriteTimeUtc(bundled) > File.GetLastWriteTimeUtc(sysScr).AddSeconds(2))
                {
                    return ScreenSaverInstallState.UpdateAvailable;
                }
                return ScreenSaverInstallState.InstalledSystemWide;
            }

            using var key = Registry.CurrentUser.OpenSubKey(DesktopKeyPath);
            var activeScr = key?.GetValue("SCRNSAVE.EXE") as string;
            if (!string.IsNullOrWhiteSpace(activeScr) &&
                File.Exists(activeScr) &&
                Path.GetFileName(activeScr).Equals("SpotiSaver.scr", StringComparison.OrdinalIgnoreCase))
            {
                return ScreenSaverInstallState.InstalledPerUser;
            }
        }
        catch
        {
            // Ignore registry access exceptions.
        }

        return ScreenSaverInstallState.NotInstalled;
    }

    /// <summary>
    /// Installs SpotiSaver.scr into C:\Windows\System32 (via UAC prompt if needed) so it appears
    /// in the native Windows 11 Screen Saver Settings dropdown, and sets it as the active saver.
    /// Falls back cleanly to zero-UAC per-user registration if requested or if no elevation is available.
    /// </summary>
    public static void InstallAndActivate(bool installSystemWide = true)
    {
        RecordExecutableLocation();
        var sourceScr = BundledScrStubPath;

        if (sourceScr is null)
        {
            throw new FileNotFoundException(
                "Couldn't find SpotiSaver.scr next to SpotiSaver.exe. Run scripts\\build.ps1 first.");
        }

        string targetScrPath = sourceScr;

        if (installSystemWide)
        {
            try
            {
                File.Copy(sourceScr, System32ScrPath, overwrite: true);
                targetScrPath = System32ScrPath;
            }
            catch (UnauthorizedAccessException)
            {
                // Prompt once via UAC to copy the ~40 KB stub into System32.
                CopyElevated(sourceScr, System32ScrPath);
                if (File.Exists(System32ScrPath))
                    targetScrPath = System32ScrPath;
            }
        }

        ActivateInCurrentUserRegistry(targetScrPath);
    }

    public static void ActivateInCurrentUserRegistry(string scrPath)
    {
        using var key = Registry.CurrentUser.CreateSubKey(DesktopKeyPath);
        key.SetValue("SCRNSAVE.EXE", scrPath, RegistryValueKind.String);
        key.SetValue("ScreenSaveActive", "1", RegistryValueKind.String);

        var existingTimeout = key.GetValue("ScreenSaveTimeOut") as string;
        if (string.IsNullOrWhiteSpace(existingTimeout) || !int.TryParse(existingTimeout, out var sec) || sec < 60)
        {
            key.SetValue("ScreenSaveTimeOut", "300", RegistryValueKind.String);
            NativeMethods.SystemParametersInfo(
                NativeMethods.SPI_SETSCREENSAVETIMEOUT,
                300,
                IntPtr.Zero,
                NativeMethods.SPIF_UPDATEINIFILE | NativeMethods.SPIF_SENDCHANGE);
        }

        NativeMethods.SystemParametersInfo(
            NativeMethods.SPI_SETSCREENSAVEACTIVE,
            1,
            IntPtr.Zero,
            NativeMethods.SPIF_UPDATEINIFILE | NativeMethods.SPIF_SENDCHANGE);
    }

    public static void OpenWindowsScreenSaverSettings()
    {
        Process.Start(new ProcessStartInfo
        {
            FileName = "control.exe",
            Arguments = "desk.cpl,,@screensaver",
            UseShellExecute = true
        });
    }

    private static void CopyElevated(string sourcePath, string destinationPath)
    {
        var psi = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            Arguments = $"-NoProfile -WindowStyle Hidden -Command \"Copy-Item -LiteralPath '{sourcePath.Replace("'", "''")}' -Destination '{destinationPath.Replace("'", "''")}' -Force\"",
            UseShellExecute = true,
            Verb = "runas"
        };

        using var proc = Process.Start(psi);
        proc?.WaitForExit(15_000);
        if (proc is null || proc.ExitCode != 0)
            throw new InvalidOperationException("Administrator permission is required to install SpotiSaver.scr into System32.");
    }
}
