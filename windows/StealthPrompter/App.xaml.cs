using System.Reflection;
using System.Windows;
using System.Windows.Interop;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace StealthPrompter;

public partial class App : Application
{
    /// <summary>Set before shutting down so the prompter window's Closing handler lets it close.</summary>
    public static bool Quitting;

    PrompterModel model = null!;
    PrompterWindow win = null!;
    SettingsWindow? settings;
    Forms.NotifyIcon? tray;
    HwndSource? hwndSource;
    IntPtr hotkeyHwnd;
    readonly Dictionary<int, Action> hotkeys = new();

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        ShutdownMode = ShutdownMode.OnExplicitShutdown;   // closing Settings or hiding the prompter must not quit
        DispatcherUnhandledException += (_, args) =>
        {
            if (model != null) { model.Note = "Unexpected error: " + args.Exception.Message; model.Notify(); }
            args.Handled = true;
        };

        model = new PrompterModel();
        model.OpenSettings = ShowSettings;
        if (e.Args.Length > 0) model.OpenFile(e.Args[0]);

        win = new PrompterWindow(model);
        win.Show();
        RegisterHotKeys();
        BuildTray();
    }

    // MARK: global hotkeys (RegisterHotKey + WM_HOTKEY through an HwndSource hook)

    void RegisterHotKeys()
    {
        hotkeyHwnd = new WindowInteropHelper(win).Handle;
        hwndSource = HwndSource.FromHwnd(hotkeyHwnd);
        hwndSource?.AddHook(WndProc);

        var keys = new (int vk, string name, Action action)[]
        {
            (0x20, "Ctrl+Alt+Space", () => model.Toggle()),
            (0x56, "Ctrl+Alt+V", () => model.ToggleVoice()),
            (0x26, "Ctrl+Alt+Up", () => model.Faster()),
            (0x28, "Ctrl+Alt+Down", () => model.Slower()),
            (0x52, "Ctrl+Alt+R", () => model.Restart()),
            (0x48, "Ctrl+Alt+H", () => ToggleShown()),
            (0x43, "Ctrl+Alt+C", () => ToggleClickThrough()),
        };
        var failed = new List<string>();
        for (int i = 0; i < keys.Length; i++)
        {
            int id = i + 1;
            if (Native.RegisterHotKey(hotkeyHwnd, id, Native.MOD_CONTROL | Native.MOD_ALT | Native.MOD_NOREPEAT, (uint)keys[i].vk))
                hotkeys[id] = keys[i].action;
            else
                failed.Add(keys[i].name);   // taken by another app: carry on without it
        }
        Native.HotkeyReport = failed.Count == 0 ? "" : "Not available (used by another app): " + string.Join(", ", failed);
    }

    IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Native.WM_HOTKEY && hotkeys.TryGetValue(wParam.ToInt32(), out var action))
        {
            action();
            handled = true;
        }
        return IntPtr.Zero;
    }

    // MARK: actions

    void ToggleShown()
    {
        if (win.IsVisible) win.Hide(); else win.Show();
    }

    void ToggleClickThrough()
    {
        model.P.ClickThrough = !model.P.ClickThrough;
        model.Commit();
    }

    void ToggleHidden()
    {
        model.P.HideFromCapture = !model.P.HideFromCapture;
        model.Commit();
    }

    void ShowSettings()
    {
        if (settings == null)
        {
            settings = new SettingsWindow(model);
            settings.Closed += (_, _) => settings = null;
            settings.Show();
        }
        else
        {
            if (settings.WindowState == WindowState.Minimized) settings.WindowState = WindowState.Normal;
            settings.Activate();
        }
    }

    void ShowAbout()
    {
        var v = Assembly.GetExecutingAssembly().GetName().Version;
        MessageBox.Show("Stealth Prompter " + (v?.ToString(3) ?? "") +
                        "\nA floating teleprompter that stays out of your screen recordings.",
                        "About Stealth Prompter", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    void Quit()
    {
        Quitting = true;
        foreach (var id in hotkeys.Keys) Native.UnregisterHotKey(hotkeyHwnd, id);
        if (tray != null) { tray.Visible = false; tray.Dispose(); }
        model.Shutdown();
        Shutdown();
    }

    // MARK: tray icon

    void BuildTray()
    {
        var menu = new Forms.ContextMenuStrip();
        Forms.ToolStripMenuItem Add(string text, Action click)
        {
            var item = new Forms.ToolStripMenuItem(text);
            item.Click += (_, _) => click();
            menu.Items.Add(item);
            return item;
        }

        Add("Play / Pause   Ctrl+Alt+Space", () => model.Toggle());
        var voiceItem = Add("Voice Follow   Ctrl+Alt+V", () => model.ToggleVoice());
        Add("Restart   Ctrl+Alt+R", () => model.Restart());
        Add("Show / Hide Prompter   Ctrl+Alt+H", () => ToggleShown());
        menu.Items.Add(new Forms.ToolStripSeparator());
        var hideItem = Add("Hide from screen recording", () => ToggleHidden());
        var clickItem = Add("Click-through   Ctrl+Alt+C", () => ToggleClickThrough());
        menu.Items.Add(new Forms.ToolStripSeparator());
        Add("Open Script...", () => model.OpenPanel());
        Add("Settings...", () => ShowSettings());
        Add("About", () => ShowAbout());
        menu.Items.Add(new Forms.ToolStripSeparator());
        Add("Quit", () => Quit());

        menu.Opening += (_, _) =>
        {
            voiceItem.Checked = model.Listening;
            hideItem.Checked = model.P.HideFromCapture;
            clickItem.Checked = model.P.ClickThrough;
        };

        tray = new Forms.NotifyIcon
        {
            Icon = Drawing.SystemIcons.Application,
            Text = "Stealth Prompter",
            ContextMenuStrip = menu,
            Visible = true,
        };
        tray.DoubleClick += (_, _) => ToggleShown();
    }
}
