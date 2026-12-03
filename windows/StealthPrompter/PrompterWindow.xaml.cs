using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace StealthPrompter;

/// <summary>Panel that lets its child be as tall as it wants (no clipping to the window), so the text can scroll.</summary>
public sealed class TallPanel : Panel
{
    protected override Size MeasureOverride(Size available)
    {
        foreach (UIElement c in InternalChildren) c.Measure(new Size(available.Width, double.PositiveInfinity));
        return new Size(double.IsInfinity(available.Width) ? 0 : available.Width, 0);
    }

    protected override Size ArrangeOverride(Size final)
    {
        foreach (UIElement c in InternalChildren) c.Arrange(new Rect(0, 0, final.Width, c.DesiredSize.Height));
        return final;
    }
}

public partial class PrompterWindow : Window
{
    readonly PrompterModel m;
    readonly Stopwatch clock = Stopwatch.StartNew();
    double lastT;
    readonly Run rBefore = new(), rCur = new(), rAfter = new();   // already said | next word | rest
    readonly TranslateTransform scroll = new();
    readonly ScaleTransform mirror = new();
    bool hwndReady;
    bool? appliedHide, appliedClickThrough;
    Spot? placedSpot;
    double placedW, placedH;

    public PrompterWindow(PrompterModel model)
    {
        m = model;
        InitializeComponent();

        ScriptText.Inlines.Add(rBefore);
        ScriptText.Inlines.Add(rCur);
        ScriptText.Inlines.Add(rAfter);
        ScriptText.RenderTransform = scroll;
        TextLayer.RenderTransform = mirror;

        m.Changed += Refresh;
        m.LineTop = LineTopOfChar;
        ScriptText.SizeChanged += (_, _) => m.SetTextHeight(ScriptText.ActualHeight);
        CompositionTarget.Rendering += OnRender;
        Refresh();
    }

    // MARK: per-frame scroll

    void OnRender(object? sender, EventArgs e)
    {
        double t = clock.Elapsed.TotalSeconds;
        double dt = Math.Min(t - lastT, 0.1);   // real elapsed time, capped so a stall can't jump the text
        lastT = t;
        m.Tick(dt);
        scroll.Y = Card.ActualHeight * m.P.GuideAt - m.Offset;
        Progress.Width = Card.ActualWidth * Math.Min(1, m.Offset / m.TextHeight);
    }

    // MARK: text position for voice follow

    /// <summary>Y of the top of the line that holds script char index i, in the same space as the scroll offset.</summary>
    double LineTopOfChar(int index)
    {
        if (m.Script.Length == 0) return 0;
        ScriptText.UpdateLayout();
        int start = 0;
        foreach (var run in new[] { rBefore, rCur, rAfter })
        {
            int len = run.Text.Length;
            if (index < start + len || run == rAfter)
            {
                var tp = run.ContentStart.GetPositionAtOffset(Math.Clamp(index - start, 0, len));
                if (tp == null) return 0;
                var rect = tp.GetCharacterRect(LogicalDirection.Forward);
                return rect.IsEmpty ? 0 : rect.Top;
            }
            start += len;
        }
        return 0;
    }

    // MARK: apply model state to the visuals

    double LineBox => m.P.Size * (1.2 + m.P.LineSpacing);

    void Refresh()
    {
        var p = m.P;
        Topmost = p.OnTop;
        PlaceIfNeeded();

        Card.Background = p.Background.Brush();
        Card.CornerRadius = new CornerRadius(p.Corner);

        ScriptText.FontFamily = p.Font == "System" ? new FontFamily("Segoe UI") : new FontFamily(p.Font);
        ScriptText.FontSize = p.Size;
        ScriptText.FontWeight = p.Weight switch { 0 => FontWeights.Normal, 1 => FontWeights.Medium, 2 => FontWeights.SemiBold, _ => FontWeights.Bold };
        ScriptText.Foreground = p.TextColor.Brush();
        ScriptText.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        ScriptText.LineHeight = LineBox;
        ScriptText.TextAlignment = p.Align switch { 0 => TextAlignment.Left, 2 => TextAlignment.Right, _ => TextAlignment.Center };
        ScriptText.Margin = new Thickness(p.Margin, 0, p.Margin, 0);

        // Voice follow: dim what's been said, highlight the next word.
        string s = m.Script.Length == 0 ? " " : m.Script;
        if (m.Listening && m.Said < m.Words.Length)
        {
            var w = m.Words[m.Said];
            rBefore.Text = s[..w.Start];
            rCur.Text = s.Substring(w.Start, w.Length);
            rAfter.Text = s[(w.Start + w.Length)..];
        }
        else
        {
            rBefore.Text = "";
            rCur.Text = "";
            rAfter.Text = s;
        }
        rBefore.Foreground = p.TextColor.Brush(0.38);
        rCur.Foreground = p.Highlight.Brush();

        mirror.ScaleX = p.MirrorH ? -1 : 1;
        mirror.ScaleY = p.MirrorV ? -1 : 1;
        TextLayer.OpacityMask = p.Fade ? FadeMask() : null;
        Progress.Background = p.TextColor.Brush(0.45);
        GuideBand.Background = p.TextColor.Brush(0.09);
        UpdateGeometry();

        CountdownBox.Visibility = m.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CountdownText.Text = m.Count.ToString();
        Badge.Visibility = m.Listening ? Visibility.Visible : Visibility.Collapsed;
        NoteBox.Visibility = m.Note != null ? Visibility.Visible : Visibility.Collapsed;
        NoteText.Text = m.Note ?? "";
        PlayGlyph.Text = m.Playing ? "" : "";
        MicGlyph.Foreground = m.Listening ? Brushes.Red : Brushes.White;
        SpeedText.Text = p.Speed.ToString("0.00") + "x";
        HideGlyph.Opacity = p.HideFromCapture ? 1 : 0.45;

        if (hwndReady) ApplyNative();
    }

    static LinearGradientBrush FadeMask()
    {
        var b = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        b.GradientStops.Add(new GradientStop(Colors.Transparent, 0));
        b.GradientStops.Add(new GradientStop(Colors.Black, 0.2));
        b.GradientStops.Add(new GradientStop(Colors.Black, 0.8));
        b.GradientStops.Add(new GradientStop(Colors.Transparent, 1));
        b.Freeze();
        return b;
    }

    void UpdateGeometry()
    {
        var p = m.P;
        double h = Card.ActualHeight;
        GuideBand.Visibility = p.Guide ? Visibility.Visible : Visibility.Collapsed;
        GuideBand.Height = LineBox + 12;
        GuideBand.Margin = new Thickness(12, h * p.GuideAt - 6, 12, 0);
        Card.Clip = new RectangleGeometry(new Rect(0, 0, Card.ActualWidth, h), p.Corner, p.Corner);
    }

    void PlaceIfNeeded()
    {
        var p = m.P;
        if (placedSpot == p.Spot && placedW == p.Width && placedH == p.Height) return;
        placedSpot = p.Spot; placedW = p.Width; placedH = p.Height;

        Width = p.Width;
        Height = p.Height;
        const double pad = 12;
        var wa = SystemParameters.WorkArea;   // primary monitor, DIPs
        switch (p.Spot)
        {
            case Spot.Camera: Left = (SystemParameters.PrimaryScreenWidth - Width) / 2; Top = 0; break;   // top of the screen, under the webcam
            case Spot.Top: Left = wa.Left + (wa.Width - Width) / 2; Top = wa.Top + pad; break;
            case Spot.Center: Left = wa.Left + (wa.Width - Width) / 2; Top = wa.Top + (wa.Height - Height) / 2; break;
            case Spot.Bottom: Left = wa.Left + (wa.Width - Width) / 2; Top = wa.Bottom - Height - pad; break;
            case Spot.Left: Left = wa.Left + pad; Top = wa.Top + (wa.Height - Height) / 2; break;
            case Spot.Right: Left = wa.Right - Width - pad; Top = wa.Top + (wa.Height - Height) / 2; break;
            case Spot.Custom: break;   // keep the top-left corner
        }
    }

    /// <summary>Capture exclusion and click-through need the HWND, so they run after SourceInitialized.</summary>
    void ApplyNative()
    {
        var p = m.P;
        if (appliedHide != p.HideFromCapture)
        {
            appliedHide = p.HideFromCapture;
            Native.PrompterCaptureStatus = Native.SetCaptureHidden(this, p.HideFromCapture);
        }
        if (appliedClickThrough != p.ClickThrough)
        {
            appliedClickThrough = p.ClickThrough;
            Native.SetClickThrough(this, p.ClickThrough);
        }
    }

    void Window_SourceInitialized(object? sender, EventArgs e)
    {
        hwndReady = true;
        ApplyNative();
    }

    void Window_Closing(object? sender, System.ComponentModel.CancelEventArgs e)
    {
        if (App.Quitting) return;
        e.Cancel = true;   // Alt+F4 just hides it; Quit lives in the tray menu
        Hide();
    }

    // MARK: mouse

    void Window_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        // Buttons / thumb / note mark their clicks handled, so only empty space gets here.
        if (e.ButtonState != MouseButtonState.Pressed) return;
        Activate();
        Focus();
        double l = Left, t = Top;
        try { DragMove(); } catch (InvalidOperationException) { return; }
        if (Math.Abs(Left - l) > 2 || Math.Abs(Top - t) > 2)
        {
            placedSpot = Spot.Custom;
            m.P.Spot = Spot.Custom;
            m.Commit();
        }
    }

    void Window_MouseWheel(object sender, MouseWheelEventArgs e) => m.Nudge(-e.Delta * 0.5);

    void Card_MouseEnter(object sender, MouseEventArgs e) => SetHover(true);
    void Card_MouseLeave(object sender, MouseEventArgs e) => SetHover(false);

    void SetHover(bool on)
    {
        ControlBar.IsHitTestVisible = on;
        foreach (var el in new UIElement[] { ControlBar, DragHandle, ResizeThumb })
            el.BeginAnimation(OpacityProperty, new DoubleAnimation(on ? 1 : 0, TimeSpan.FromMilliseconds(180)));
    }

    void Card_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateGeometry();

    void Note_Click(object sender, MouseButtonEventArgs e)
    {
        m.Note = null;
        m.Notify();
        e.Handled = true;
    }

    void Help_Click(object sender, MouseButtonEventArgs e)
    {
        HelpOverlay.Visibility = Visibility.Collapsed;
        e.Handled = true;
    }

    void Resize_DragDelta(object sender, DragDeltaEventArgs e)
    {
        Width = Math.Max(MinWidth, Width + e.HorizontalChange);
        Height = Math.Max(MinHeight, Height + e.VerticalChange);
    }

    void Resize_DragCompleted(object sender, DragCompletedEventArgs e)
    {
        placedW = Width; placedH = Height;
        m.P.Width = Math.Round(Width);
        m.P.Height = Math.Round(Height);
        m.Commit();
    }

    // MARK: drag and drop

    void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    void Window_Drop(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files && files.Length > 0) m.OpenFile(files[0]);
        e.Handled = true;
    }

    // MARK: control bar buttons

    void Restart_Click(object sender, RoutedEventArgs e) => m.Restart();
    void Slower_Click(object sender, RoutedEventArgs e) => m.Slower();
    void Play_Click(object sender, RoutedEventArgs e) => m.Toggle();
    void Faster_Click(object sender, RoutedEventArgs e) => m.Faster();
    void Voice_Click(object sender, RoutedEventArgs e) => m.ToggleVoice();
    void Mirror_Click(object sender, RoutedEventArgs e) { m.P.MirrorH = !m.P.MirrorH; m.Commit(); }
    void Hide_Click(object sender, RoutedEventArgs e) { m.P.HideFromCapture = !m.P.HideFromCapture; m.Commit(); }
    void Settings_Click(object sender, RoutedEventArgs e) => m.OpenSettings();

    // MARK: local keys

    void Window_KeyDown(object sender, KeyEventArgs e)
    {
        if ((Keyboard.Modifiers & (ModifierKeys.Control | ModifierKeys.Alt)) != 0) return;
        var p = m.P;
        e.Handled = true;
        switch (e.Key)
        {
            case Key.Space: m.Toggle(); break;
            case Key.Up: m.Faster(); break;
            case Key.Down: m.Slower(); break;
            case Key.Left: m.Nudge(-p.Size * 3); break;
            case Key.Right: m.Nudge(p.Size * 3); break;
            case Key.OemPlus: case Key.Add: p.Size = Math.Min(140, p.Size + 2); m.Commit(); break;
            case Key.OemMinus: case Key.Subtract: p.Size = Math.Max(14, p.Size - 2); m.Commit(); break;
            case Key.OemCloseBrackets: p.Background.A = Math.Min(1, p.Background.A + 0.1); m.Commit(); break;
            case Key.OemOpenBrackets: p.Background.A = Math.Max(0, p.Background.A - 0.1); m.Commit(); break;
            case Key.M: p.MirrorH = !p.MirrorH; m.Commit(); break;
            case Key.R: m.Restart(); break;
            case Key.OemQuestion:
                HelpOverlay.Visibility = HelpOverlay.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
                break;
            case Key.Escape:   // pauses (does not quit)
                if (HelpOverlay.Visibility == Visibility.Visible) HelpOverlay.Visibility = Visibility.Collapsed;
                else if (m.Listening) m.ToggleVoice();
                else m.Pause();
                break;
            default: e.Handled = false; break;
        }
    }
}
