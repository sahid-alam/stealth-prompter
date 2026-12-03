using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace StealthPrompter;

/// <summary>
/// Settings UI. The tabs are built in code through a few row helpers; each helper registers a
/// refresher so every control follows the model (e.g. after Reset or a hotkey changes a value).
/// </summary>
public partial class SettingsWindow : Window
{
    static readonly Brush Dim = Hex("#A0A2AA");
    static readonly Brush Accent = Hex("#4C8DFF");
    static readonly Brush Warn = Hex("#FF9F0A");
    static Brush Hex(string s) => (Brush)new BrushConverter().ConvertFromString(s)!;

    readonly PrompterModel m;
    readonly List<Action> refreshers = new();
    bool syncing;
    bool? appliedHide;

    public SettingsWindow(PrompterModel model)
    {
        m = model;
        InitializeComponent();
        BuildScript();
        BuildText();
        BuildLook();
        BuildWindow();
        BuildPlayback();
        SyncAll();
        m.Changed += OnModelChanged;
        m.TextMeasured += OnModelChanged;
    }

    void OnModelChanged()
    {
        ApplyCapture();
        SyncAll();
    }

    void Window_SourceInitialized(object? sender, EventArgs e) => ApplyCapture();

    void Window_Closed(object? sender, EventArgs e)
    {
        m.Changed -= OnModelChanged;
        m.TextMeasured -= OnModelChanged;
        m.Flush();
    }

    /// <summary>The settings window shows the script, so it is hidden from capture too.</summary>
    void ApplyCapture()
    {
        if (appliedHide == m.P.HideFromCapture) return;
        appliedHide = m.P.HideFromCapture;
        Native.SetCaptureHidden(this, m.P.HideFromCapture);
    }

    void SyncAll()
    {
        syncing = true;
        foreach (var r in refreshers) r();
        syncing = false;
    }

    // MARK: tabs

    void BuildScript()
    {
        var info = new TextBlock { Foreground = Dim, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0) };
        var open = new Button { Content = "Open File..." };
        open.Click += (_, _) => m.OpenPanel();
        var paste = new Button { Content = "Paste" };
        paste.Click += (_, _) =>
        {
            try
            {
                if (!Clipboard.ContainsText()) return;
                m.SetScript(Markdown.Strip(Clipboard.GetText()));
                m.Restart();
            }
            catch (System.Runtime.InteropServices.COMException) { /* clipboard busy */ }
        };
        var bar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 10) };
        bar.Children.Add(open);
        bar.Children.Add(paste);
        bar.Children.Add(info);
        DockPanel.SetDock(bar, Dock.Top);
        ScriptHost.Children.Add(bar);

        var editor = new TextBox
        {
            AcceptsReturn = true, AcceptsTab = false, TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, FontSize = 14, Padding = new Thickness(10),
        };
        editor.TextChanged += (_, _) => { if (!syncing) m.SetScript(editor.Text); };
        ScriptHost.Children.Add(editor);

        refreshers.Add(() =>
        {
            if (editor.Text.Replace("\r\n", "\n") != m.Script) editor.Text = m.Script;
            int words = m.Script.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;
            int secs = (int)(m.TextHeight / (m.P.Speed * 40));
            info.Text = $"{words} words  -  {secs / 60}:{secs % 60:00} at {m.P.Speed:0.00}x";
        });
    }

    void BuildText()
    {
        var h = TextHost;
        Header(h, "Font");
        var fonts = new[] { "System" }.Concat(Fonts.SystemFontFamilies.Select(f => f.Source).OrderBy(n => n)).ToArray();
        AddCombo(h, "Family", fonts,
            () => Math.Max(0, Array.IndexOf(fonts, m.P.Font)), i => m.P.Font = fonts[i]);
        AddCombo(h, "Weight", new[] { "Regular", "Medium", "Semibold", "Bold" }, () => m.P.Weight, i => m.P.Weight = i);
        AddSlider(h, "Size", 14, 140, () => m.P.Size, v => m.P.Size = v, "0' pt'", step: 1);
        AddSlider(h, "Line spacing", 0, 1.5, () => m.P.LineSpacing, v => m.P.LineSpacing = v, "0.00");
        AddCombo(h, "Alignment", new[] { "Left", "Center", "Right" }, () => m.P.Align, i => m.P.Align = i);
        Header(h, "Color");
        AddColor(h, "Text", () => m.P.TextColor, c => m.P.TextColor = c, Presets.TextColors);

        Header(h, "Preview");
        var preview = new TextBlock
        {
            Text = "The quick brown fox jumps over the lazy dog.", TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
        };
        var box = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(14), Child = preview };
        h.Children.Add(box);
        refreshers.Add(() =>
        {
            var p = m.P;
            box.Background = p.Background.Brush();
            preview.Foreground = p.TextColor.Brush();
            preview.FontFamily = p.Font == "System" ? new FontFamily("Segoe UI") : new FontFamily(p.Font);
            preview.FontSize = Math.Min(p.Size, 30);
            preview.FontWeight = p.Weight switch { 0 => FontWeights.Normal, 1 => FontWeights.Medium, 2 => FontWeights.SemiBold, _ => FontWeights.Bold };
        });
    }

    void BuildLook()
    {
        var h = LookHost;
        Header(h, "Background");
        AddColor(h, "Color", () => m.P.Background, c => m.P.Background = c, Presets.Backgrounds);
        AddSlider(h, "Opacity", 0, 1, () => m.P.Background.A, v => m.P.Background.A = v, "0'%'", scale: 100);
        AddSlider(h, "Corner radius", 0, 48, () => m.P.Corner, v => m.P.Corner = v, "0");
        AddSlider(h, "Side margin", 0, 200, () => m.P.Margin, v => m.P.Margin = v, "0");
        Header(h, "Reading aids");
        AddToggle(h, "Reading guide band", () => m.P.Guide, v => m.P.Guide = v);
        AddSlider(h, "Guide position", 0.05, 0.8, () => m.P.GuideAt, v => m.P.GuideAt = v, "0'%'", scale: 100);
        AddToggle(h, "Fade top and bottom edges", () => m.P.Fade, v => m.P.Fade = v);
        Header(h, "Mirror");
        AddToggle(h, "Mirror horizontally", () => m.P.MirrorH, v => m.P.MirrorH = v);
        AddToggle(h, "Flip vertically", () => m.P.MirrorV, v => m.P.MirrorV = v);
        Note(h, "For beam-splitter glass teleprompter rigs.");
    }

    void BuildWindow()
    {
        var h = WindowHost;
        Header(h, "Position & size");
        AddCombo(h, "Position", new[] { "Under camera", "Top", "Center", "Bottom", "Left", "Right", "Where I drag it" },
            () => (int)m.P.Spot, i => m.P.Spot = (Spot)i);
        AddSlider(h, "Width", 300, 2000, () => m.P.Width, v => m.P.Width = v, "0");
        AddSlider(h, "Height", 100, 1200, () => m.P.Height, v => m.P.Height = v, "0");
        Header(h, "Behavior");
        AddToggle(h, "Hide from screen recording & sharing", () => m.P.HideFromCapture, v => m.P.HideFromCapture = v);
        var status = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = 12, Margin = new Thickness(0, 0, 0, 6) };
        h.Children.Add(status);
        refreshers.Add(() =>
        {
            string s = Native.PrompterCaptureStatus;
            status.Text = s;
            status.Foreground = s.StartsWith("Hidden") || s.StartsWith("Visible") ? Dim : Warn;
        });
        AddToggle(h, "Always on top", () => m.P.OnTop, v => m.P.OnTop = v);
        AddToggle(h, "Click-through (mouse passes to apps below)", () => m.P.ClickThrough, v => m.P.ClickThrough = v);
        Note(h, "Hiding uses Windows' capture exclusion; do a 5-second test recording with your recorder first. " +
                "Click-through: use Ctrl+Alt+C or the tray icon to turn it off.");
        var reset = new Button { Content = "Reset all settings", HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 14, 0, 0) };
        reset.Click += (_, _) => m.ResetPrefs();
        h.Children.Add(reset);
    }

    void BuildPlayback()
    {
        var h = PlaybackHost;
        Header(h, "Scrolling");
        AddSlider(h, "Speed", 0.25, 6, () => m.P.Speed, v => m.P.Speed = v, "0.00'x'", step: 0.25);
        AddSlider(h, "Countdown (s, 0 = off)", 0, 10, () => m.P.Countdown, v => m.P.Countdown = (int)Math.Round(v), "0", step: 1);

        Header(h, "Voice follow");
        var follow = new CheckBox { Content = "Follow my voice (uses the microphone)" };
        follow.Click += (_, _) => { if (!syncing) m.ToggleVoice(); };
        h.Children.Add(follow);
        var voiceNote = new TextBlock { Foreground = Warn, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 2, 0, 4) };
        h.Children.Add(voiceNote);
        refreshers.Add(() =>
        {
            follow.IsChecked = m.Listening;
            voiceNote.Text = m.Note ?? "";
            voiceNote.Visibility = m.Note == null ? Visibility.Collapsed : Visibility.Visible;
        });
        AddColor(h, "Current word", () => m.P.Highlight, c => m.P.Highlight = c, Presets.TextColors);
        Note(h, "Highlights each word as you say it and scrolls to keep your place. Uses Windows online speech " +
                "recognition: enable Settings > Privacy & security > Speech > Online speech recognition, and allow " +
                "microphone access for desktop apps. Your voice is sent to Microsoft for recognition.");

        Header(h, "Global hotkeys (work in any app)");
        KeyList(h, ("Ctrl+Alt+Space", "Play / pause"), ("Ctrl+Alt+V", "Voice follow on / off"),
            ("Ctrl+Alt+Up / Down", "Faster / slower"), ("Ctrl+Alt+R", "Restart"),
            ("Ctrl+Alt+H", "Show / hide prompter"), ("Ctrl+Alt+C", "Toggle click-through"));
        if (Native.HotkeyReport != "")
            h.Children.Add(new TextBlock { Text = Native.HotkeyReport, Foreground = Warn, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) });

        Header(h, "When the prompter is focused");
        KeyList(h, ("Space", "Play / pause"), ("Up / Down", "Speed"), ("Left / Right", "Jump back / forward"),
            ("+ / -", "Text size"), ("[ / ]", "Background opacity"), ("M", "Mirror"), ("R", "Restart"),
            ("Mouse wheel", "Scrub through script"), ("Esc", "Pause (stops voice follow)"), ("?", "Shortcut overlay"));
    }

    // MARK: row helpers

    static void Header(Panel host, string text) => host.Children.Add(new TextBlock
    {
        Text = text.ToUpperInvariant(), FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Dim,
        Margin = new Thickness(0, 18, 0, 6),
    });

    static void Note(Panel host, string text) => host.Children.Add(new TextBlock
    {
        Text = text, FontSize = 12, Foreground = Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4),
    });

    static void KeyList(Panel host, params (string key, string what)[] items)
    {
        foreach (var (key, what) in items)
        {
            var row = new DockPanel { Margin = new Thickness(0, 2, 0, 2) };
            var k = new TextBlock { Text = key, FontFamily = new FontFamily("Consolas"), Foreground = Dim };
            DockPanel.SetDock(k, Dock.Right);
            row.Children.Add(k);
            row.Children.Add(new TextBlock { Text = what });
            host.Children.Add(row);
        }
    }

    static Grid Row(string title, UIElement control)
    {
        var g = new Grid { Margin = new Thickness(0, 5, 0, 5) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(160) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.Children.Add(new TextBlock { Text = title, VerticalAlignment = VerticalAlignment.Center });
        Grid.SetColumn(control, 1);
        g.Children.Add(control);
        return g;
    }

    void AddSlider(Panel host, string title, double min, double max, Func<double> get, Action<double> set,
                   string format, double scale = 1, double step = 0)
    {
        var slider = new Slider { Minimum = min, Maximum = max, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
        if (step > 0) { slider.TickFrequency = step; slider.IsSnapToTickEnabled = true; }
        var value = new TextBlock { Width = 64, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Foreground = Dim };
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(value, 1);
        g.Children.Add(slider);
        g.Children.Add(value);
        slider.ValueChanged += (_, _) =>
        {
            if (syncing) return;
            set(slider.Value);
            m.Commit();
        };
        refreshers.Add(() =>
        {
            slider.Value = get();
            value.Text = (get() * scale).ToString(format, CultureInfo.CurrentCulture);
        });
        host.Children.Add(Row(title, g));
    }

    void AddToggle(Panel host, string text, Func<bool> get, Action<bool> set)
    {
        var cb = new CheckBox { Content = text };
        cb.Click += (_, _) =>
        {
            if (syncing) return;
            set(cb.IsChecked == true);
            m.Commit();
        };
        refreshers.Add(() => cb.IsChecked = get());
        host.Children.Add(cb);
    }

    void AddCombo(Panel host, string title, string[] items, Func<int> get, Action<int> set)
    {
        var cb = new ComboBox { ItemsSource = items, Width = 240, HorizontalAlignment = HorizontalAlignment.Left };
        cb.SelectionChanged += (_, _) =>
        {
            if (syncing || cb.SelectedIndex < 0) return;
            set(cb.SelectedIndex);
            m.Commit();
        };
        refreshers.Add(() => cb.SelectedIndex = get());
        host.Children.Add(Row(title, cb));
    }

    /// <summary>Preset swatches plus a hex box. Picking a colour keeps the current alpha (opacity has its own slider).</summary>
    void AddColor(Panel host, string title, Func<Rgba> get, Action<Rgba> set, Rgba[] presets)
    {
        var wrap = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
        var swatches = new List<(Border border, Rgba preset)>();
        foreach (var preset in presets)
        {
            var b = new Border
            {
                Width = 24, Height = 24, CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(2.5),
                BorderBrush = Brushes.Transparent, Margin = new Thickness(0, 2, 8, 2), Cursor = Cursors.Hand,
                Background = new Rgba(preset.R, preset.G, preset.B, 1).Brush(),
            };
            var p = preset;
            b.MouseLeftButtonDown += (_, _) =>
            {
                set(new Rgba(p.R, p.G, p.B, get().A));
                m.Commit();
            };
            swatches.Add((b, preset));
            wrap.Children.Add(b);
        }

        var hex = new TextBox { Width = 84, MaxLength = 7, VerticalAlignment = VerticalAlignment.Center, ToolTip = "Hex colour, e.g. #FFD60A" };
        void Apply()
        {
            if (syncing) return;
            if (Rgba.TryParseHex(hex.Text, get().A, out var c)) { set(c); m.Commit(); }
            else hex.Text = get().ToHex();
        }
        hex.LostFocus += (_, _) => Apply();
        hex.KeyDown += (_, e) => { if (e.Key == Key.Enter) Apply(); };
        wrap.Children.Add(hex);

        refreshers.Add(() =>
        {
            var cur = get();
            foreach (var (border, preset) in swatches)
            {
                bool on = Math.Abs(cur.R - preset.R) + Math.Abs(cur.G - preset.G) + Math.Abs(cur.B - preset.B) < 0.02;
                border.BorderBrush = on ? Accent : Brushes.Transparent;
            }
            if (!hex.IsKeyboardFocused) hex.Text = cur.ToHex();
        });
        host.Children.Add(Row(title, wrap));
    }
}
