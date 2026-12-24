using System.Runtime.InteropServices;

namespace SpotiSaver.App.Interop;

internal static class NativeMethods
{
    [StructLayout(LayoutKind.Sequential)]
    public struct POINT
    {
        public int X;
        public int Y;
    }

    [Flags]
    public enum EXECUTION_STATE : uint
    {
        ES_AWAYMODE_REQUIRED = 0x00000040,
        ES_CONTINUOUS = 0x80000000,
        ES_DISPLAY_REQUIRED = 0x00000002,
        ES_SYSTEM_REQUIRED = 0x00000001
    }

    public const uint SPI_SETSCREENSAVEACTIVE = 0x0011;
    public const uint SPI_SETSCREENSAVETIMEOUT = 0x000F;
    public const uint SPIF_UPDATEINIFILE = 0x01;
    public const uint SPIF_SENDCHANGE = 0x02;

    [DllImport("user32.dll")]
    public static extern int ShowCursor(bool bShow);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern EXECUTION_STATE SetThreadExecutionState(EXECUTION_STATE esFlags);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);

    public static void HideCursor()
    {
        int guard = 0;
        while (ShowCursor(false) >= 0 && guard++ < 16) { }
    }

    public static void RestoreCursor()
    {
        int guard = 0;
        while (ShowCursor(true) < 0 && guard++ < 16) { }
    }

    public static void PreventDisplaySleep() =>
        SetThreadExecutionState(EXECUTION_STATE.ES_CONTINUOUS | EXECUTION_STATE.ES_DISPLAY_REQUIRED);

    public static void AllowDisplaySleep() =>
        SetThreadExecutionState(EXECUTION_STATE.ES_CONTINUOUS);
}
