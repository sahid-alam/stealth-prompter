using System.IO;
using System.Windows.Threading;

namespace StealthPrompter;

/// <summary>Prompter state and behaviour (scroll, playback, voice follow). The windows only render it.</summary>
public sealed class PrompterModel
{
    public const string Welcome =
        "Welcome to Stealth Prompter.\n\n" +
        "Paste your script in Settings, or open a .md / .txt file from the tray icon.\n\n" +
        "Press space to start. Up and down change the speed.\n\n" +
        "Hover over this window for controls. Drag it anywhere, or pick a position in Settings.";

    public Prefs P { get; private set; }
    public string Script { get; private set; }
    public Word[] Words { get; private set; } = Array.Empty<Word>();
    public double Offset;                       // how far the script has scrolled, in DIPs
    public double TextHeight = 1;
    public bool Playing;
    public int Count;                           // countdown seconds left
    public bool Listening;
    public int Said;                            // script words already spoken; Words[Said] is next
    public string? Note;                        // banner message (voice errors, file errors)

    /// <summary>Anything the UI shows changed.</summary>
    public event Action? Changed;
    /// <summary>The text was laid out again (word count / duration estimate may differ).</summary>
    public event Action? TextMeasured;

    /// <summary>Set by the prompter window: y of the line that holds script char index i, in scroll space.</summary>
    public Func<int, double> LineTop { get; set; } = _ => 0;
    public Action OpenSettings { get; set; } = () => { };

    string[] keys = Array.Empty<string>();
    string[] lastTail = Array.Empty<string>();
    double rate;                                // current scroll speed (DIP/s), eased towards the target
    double target;
    bool targetDirty = true;
    readonly IVoiceFollow voice;
    readonly DispatcherTimer countTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly DispatcherTimer saveTimer = new() { Interval = TimeSpan.FromMilliseconds(600) };

    public PrompterModel()
    {
        P = Store.LoadPrefs();
        Script = Normalize(Store.LoadScript() ?? Welcome);
        SetWords();

        countTimer.Tick += (_, _) =>
        {
            if (Count > 0) Count--;
            if (Count == 0) countTimer.Stop();
            Notify();
        };
        saveTimer.Tick += (_, _) => { saveTimer.Stop(); Flush(); };

        voice = new WinRtVoiceFollow();
        voice.WordsHeard += Heard;
        voice.Failed += msg => { Listening = false; Note = msg; Notify(); };
    }

    static string Normalize(string s) => s.Replace("\r\n", "\n").Replace('\r', '\n');

    void SetWords()
    {
        Words = Matcher.Tokenize(Script);
        keys = Words.Select(w => w.Key).ToArray();
        Said = 0;
        targetDirty = true;
    }

    public void Notify() => Changed?.Invoke();

    /// <summary>Call after changing anything on <see cref="P"/>.</summary>
    public void Commit()
    {
        saveTimer.Stop(); saveTimer.Start();
        Notify();
    }

    public void ResetPrefs()
    {
        P = new Prefs();
        Commit();
    }

    public void Flush()
    {
        Store.SavePrefs(P);
        Store.SaveScript(Script);
    }

    public void Shutdown()
    {
        voice.Stop();
        Flush();
    }

    // MARK: script

    public void SetScript(string s)
    {
        s = Normalize(s);
        if (s == Script) return;
        Script = s;
        SetWords();
        saveTimer.Stop(); saveTimer.Start();
        Notify();
    }

    public void OpenFile(string path)
    {
        try
        {
            SetScript(Markdown.Strip(File.ReadAllText(path)));
            Restart();
        }
        catch (Exception ex)
        {
            Note = "Couldn't open the file: " + ex.Message;
            Notify();
        }
    }

    public void OpenPanel()
    {
        var dlg = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Open script",
            Filter = "Scripts (*.md;*.markdown;*.txt)|*.md;*.markdown;*.txt|All files (*.*)|*.*",
        };
        if (dlg.ShowDialog() == true) OpenFile(dlg.FileName);
    }

    public void SetTextHeight(double h)
    {
        h = Math.Max(1, h);
        if (Math.Abs(h - TextHeight) < 0.01) { targetDirty = true; return; }
        TextHeight = h;
        targetDirty = true;
        TextMeasured?.Invoke();
    }

    // MARK: playback

    /// <summary>Advances the scroll by dt seconds. Called every rendered frame.</summary>
    public void Tick(double dt)
    {
        if (Listening)
        {
            // glide so the next word to say sits on the reading line
            if (targetDirty)
            {
                target = Said < Words.Length ? LineTop(Words[Said].Start) : TextHeight;
                targetDirty = false;
            }
            Offset = Math.Clamp(Offset + (target - Offset) * Math.Min(1, dt * 6), 0, TextHeight);
            return;
        }

        double want = Playing && Count == 0 ? P.Speed * 40 : 0;
        rate += (want - rate) * (1 - Math.Exp(-dt / 0.1));   // ~0.3 s to settle
        if (want == 0 && rate < 0.5) rate = 0;
        if (rate <= 0) return;

        Offset += rate * dt;
        if (Offset >= TextHeight)
        {
            Offset = TextHeight; Playing = false; rate = 0;
            Notify();
        }
    }

    public void Toggle()
    {
        if (Listening) { ToggleVoice(); return; }     // space stops voice follow too
        countTimer.Stop();
        if (Playing) { Playing = false; Count = 0; Notify(); return; }
        if (Offset >= TextHeight) Offset = 0;
        Playing = true;
        if (Offset == 0 && P.Countdown > 0)           // countdown only when starting from the top
        {
            Count = P.Countdown;
            countTimer.Start();
        }
        Notify();
    }

    public void Pause()
    {
        countTimer.Stop();
        Playing = false; Count = 0;
        Notify();
    }

    public void Restart()
    {
        countTimer.Stop();
        Playing = false; Count = 0; Offset = 0; Said = 0; rate = 0;
        targetDirty = true;
        Notify();
    }

    public void Nudge(double d)
    {
        Offset = Math.Clamp(Offset + d, 0, TextHeight);
        if (Listening) SyncSaidToOffset();            // scrolling by hand re-points voice follow
    }

    public void Faster() { P.Speed = Math.Min(6, P.Speed + 0.25); Commit(); }
    public void Slower() { P.Speed = Math.Max(0.25, P.Speed - 0.25); Commit(); }

    // MARK: voice follow

    public void ToggleVoice()
    {
        if (Listening) { voice.Stop(); Listening = false; Notify(); return; }
        countTimer.Stop(); Playing = false; Count = 0; rate = 0; Note = null;
        SyncSaidToOffset();                           // pick up from whatever is on the reading line now
        lastTail = Array.Empty<string>();
        Listening = true;
        voice.Start();
        Notify();
    }

    void SyncSaidToOffset()
    {
        // LineTop never decreases with the word index, so binary search for the first word at or below the offset
        int lo = 0, hi = Words.Length;
        while (lo < hi)
        {
            int mid = (lo + hi) / 2;
            if (LineTop(Words[mid].Start) >= Offset - 2) hi = mid; else lo = mid + 1;
        }
        Said = lo;
        targetDirty = true;
        Notify();
    }

    void Heard(string[] spoken)
    {
        var tail = spoken.TakeLast(6).Select(Matcher.Normalize).Where(s => s.Length > 0).ToArray();
        if (tail.Length == 0 || tail.SequenceEqual(lastTail)) return;
        lastTail = tail;
        int next = Matcher.Advance(Said, keys, tail);
        if (next == Said) return;
        Said = next;
        targetDirty = true;
        Notify();
    }
}

public static class Markdown
{
    /// <summary>Port of stripMarkdown: drops leading #, **, and backticks per line.</summary>
    public static string Strip(string raw)
    {
        var lines = raw.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        return string.Join("\n", lines.Select(line =>
            line.TrimStart('#').Replace("**", "").Replace("`", "").Trim()));
    }
}
