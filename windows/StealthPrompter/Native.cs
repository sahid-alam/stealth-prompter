using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace StealthPrompter;

/// <summary>Win32 P/Invoke. Constants verified against learn.microsoft.com (see windows/README.md).</summary>
internal static class Native
{
    public const int WM_HOTKEY = 0x0312;
    public const uint MOD_ALT = 0x0001, MOD_CONTROL = 0x0002, MOD_NOREPEAT = 0x4000;

    const int GWL_EXSTYLE = -20;
    const int WS_EX_TRANSPARENT = 0x00000020, WS_EX_LAYERED = 0x00080000;
    const uint WDA_NONE = 0x0, WDA_MONITOR = 0x1, WDA_EXCLUDEFROMCAPTURE = 0x11;

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    /// <summary>Human-readable result of the last capture-exclusion attempt on the prompter window.</summary>
    public static string PrompterCaptureStatus = "Not applied yet.";

    /// <summary>True when WDA_EXCLUDEFROMCAPTURE is supported (Windows 10 version 2004 = build 19041).</summary>
    static bool SupportsExclude => Environment.OSVersion.Version.Build >= 19041;

    /// <summary>Excludes (or restores) a window from screen capture. Returns a status line for the UI.</summary>
    public static string SetCaptureHidden(Window w, bool hide)
    {
        var h = new WindowInteropHelper(w).Handle;
        if (h == IntPtr.Zero) return "Window not created yet.";
        if (!hide)
        {
            SetWindowDisplayAffinity(h, WDA_NONE);
            return "Visible to screen capture (hiding is off).";
        }
        if (SupportsExclude && SetWindowDisplayAffinity(h, WDA_EXCLUDEFROMCAPTURE))
            return "Hidden from screen capture (WDA_EXCLUDEFROMCAPTURE). Do a 5-second test recording with your recorder.";
        int err = Marshal.GetLastWin32Error();
        if (SetWindowDisplayAffinity(h, WDA_MONITOR))
            return "Partly hidden: this Windows version (before 10 2004) only supports WDA_MONITOR, so recorders see a black box where the prompter is.";
        return $"Could not hide from capture (Win32 error {err}, then {Marshal.GetLastWin32Error()}). The prompter WILL be visible in recordings.";
    }

    /// <summary>Click-through: mouse events fall through to the windows below.</summary>
    public static void SetClickThrough(Window w, bool on)
    {
        var h = new WindowInteropHelper(w).Handle;
        if (h == IntPtr.Zero) return;
        int ex = GetWindowLong(h, GWL_EXSTYLE);
        ex = on ? ex | WS_EX_TRANSPARENT | WS_EX_LAYERED : ex & ~WS_EX_TRANSPARENT;
        SetWindowLong(h, GWL_EXSTYLE, ex);
    }

    /// <summary>Filled in by App after registering global hotkeys.</summary>
    public static string HotkeyReport = "";
}
