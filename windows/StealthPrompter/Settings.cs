using System.IO;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows.Media;

namespace StealthPrompter;

public sealed class Rgba
{
    public double R { get; set; } = 1;
    public double G { get; set; } = 1;
    public double B { get; set; } = 1;
    public double A { get; set; } = 1;

    public Rgba() { }
    public Rgba(double r, double g, double b, double a = 1) { R = r; G = g; B = b; A = a; }

    static byte Byte(double v) => (byte)Math.Round(255 * Math.Clamp(v, 0, 1));

    public SolidColorBrush Brush(double opacity = 1)
    {
        var b = new SolidColorBrush(System.Windows.Media.Color.FromArgb(Byte(A * opacity), Byte(R), Byte(G), Byte(B)));
        b.Freeze();
        return b;
    }

    public string ToHex() => $"#{Byte(R):X2}{Byte(G):X2}{Byte(B):X2}";

    /// <summary>Accepts "#RRGGBB" or "RRGGBB"; keeps the given alpha.</summary>
    public static bool TryParseHex(string text, double alpha, out Rgba result)
    {
        result = new Rgba();
        var s = text.Trim().TrimStart('#');
        if (s.Length != 6 || !int.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out int v)) return false;
        result = new Rgba(((v >> 16) & 255) / 255.0, ((v >> 8) & 255) / 255.0, (v & 255) / 255.0, alpha);
        return true;
    }
}

public enum Spot { Camera, Top, Center, Bottom, Left, Right, Custom }

/// <summary>All preferences. Defaults match `Prefs` in mac/Prompter.swift; missing JSON fields keep these defaults.</summary>
public sealed class Prefs
{
    public string Font { get; set; } = "System";
    public double Size { get; set; } = 38;
    public int Weight { get; set; } = 1;              // 0 regular, 1 medium, 2 semibold, 3 bold
    public double LineSpacing { get; set; } = 0.35;   // x font size
    public int Align { get; set; } = 1;               // 0 left, 1 center, 2 right
    public Rgba TextColor { get; set; } = new(1, 1, 1, 1);
    public Rgba Highlight { get; set; } = new(1, 0.84, 0.04, 1);
    public Rgba Background { get; set; } = new(0.06, 0.06, 0.07, 0.88);
    public double Corner { get; set; } = 22;
    public double Margin { get; set; } = 36;
    public bool Guide { get; set; } = true;
    public double GuideAt { get; set; } = 0.32;
    public bool Fade { get; set; } = true;
    public bool MirrorH { get; set; }
    public bool MirrorV { get; set; }
    public double Speed { get; set; } = 1;            // x 40 DIP/s
    public int Countdown { get; set; } = 3;
    [JsonConverter(typeof(JsonStringEnumConverter))]
    public Spot Spot { get; set; } = Spot.Camera;
    public double Width { get; set; } = 860;
    public double Height { get; set; } = 260;
    public bool OnTop { get; set; } = true;
    public bool HideFromCapture { get; set; } = true;
    public bool ClickThrough { get; set; }

    /// <summary>Repairs nulls / out-of-range values from a hand-edited file.</summary>
    public void Fix()
    {
        Font = string.IsNullOrWhiteSpace(Font) ? "System" : Font;
        TextColor ??= new Rgba(1, 1, 1, 1);
        Highlight ??= new Rgba(1, 0.84, 0.04, 1);
        Background ??= new Rgba(0.06, 0.06, 0.07, 0.88);
        Size = Math.Clamp(Size, 14, 140);
        Weight = Math.Clamp(Weight, 0, 3);
        Align = Math.Clamp(Align, 0, 2);
        LineSpacing = Math.Clamp(LineSpacing, 0, 1.5);
        Corner = Math.Clamp(Corner, 0, 48);
        Margin = Math.Clamp(Margin, 0, 200);
        GuideAt = Math.Clamp(GuideAt, 0.05, 0.8);
        Speed = Math.Clamp(Speed, 0.25, 6);
        Countdown = Math.Clamp(Countdown, 0, 10);
        Width = Math.Clamp(Width, 300, 4000);
        Height = Math.Clamp(Height, 100, 3000);
    }
}

/// <summary>JSON persistence in %APPDATA%\StealthPrompter.</summary>
public static class Store
{
    static readonly JsonSerializerOptions Opts = new() { PropertyNameCaseInsensitive = true, WriteIndented = true };

    static string Dir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "StealthPrompter");
    static string SettingsFile => Path.Combine(Dir, "settings.json");
    static string ScriptFile => Path.Combine(Dir, "script.txt");

    public static Prefs LoadPrefs()
    {
        try
        {
            if (File.Exists(SettingsFile))
            {
                var p = JsonSerializer.Deserialize<Prefs>(File.ReadAllText(SettingsFile), Opts);
                if (p != null) { p.Fix(); return p; }
            }
        }
        catch { /* corrupt file: fall back to defaults */ }
        return new Prefs();
    }

    public static void SavePrefs(Prefs p)
    {
        try { Directory.CreateDirectory(Dir); File.WriteAllText(SettingsFile, JsonSerializer.Serialize(p, Opts)); }
        catch { /* read-only profile: not fatal */ }
    }

    public static string? LoadScript()
    {
        try { return File.Exists(ScriptFile) ? File.ReadAllText(ScriptFile) : null; }
        catch { return null; }
    }

    public static void SaveScript(string s)
    {
        try { Directory.CreateDirectory(Dir); File.WriteAllText(ScriptFile, s); }
        catch { }
    }
}

/// <summary>Colour presets, same as the macOS Settings view.</summary>
public static class Presets
{
    public static readonly Rgba[] TextColors =
    {
        new(1, 1, 1), new(1, 0.84, 0.04), new(0.3, 0.9, 0.45), new(0.35, 0.8, 1), new(1, 0.45, 0.6), new(0.08, 0.08, 0.1),
    };
    public static readonly Rgba[] Backgrounds =
    {
        new(0.06, 0.06, 0.07), new(0.17, 0.17, 0.19), new(0.05, 0.09, 0.2), new(0.04, 0.16, 0.12), new(0.25, 0.06, 0.12), new(0.97, 0.96, 0.93),
    };
}
