using System.Text;
using System.Text.RegularExpressions;

namespace StealthPrompter;

/// <summary>A script word: normalised key plus its char range in the script text.</summary>
public readonly record struct Word(string Key, int Start, int Length);

/// <summary>Pure speech-to-script matching (port of normalize/tokenize/advance in mac/Prompter.swift). No UI.</summary>
public static class Matcher
{
    static readonly Regex WordRx = new(@"[\p{L}\p{N}][\p{L}\p{N}'’]*", RegexOptions.Compiled);

    public static string Normalize(string w)
    {
        var sb = new StringBuilder(w.Length);
        foreach (var c in w.ToLowerInvariant())
            if (char.IsLetter(c) || char.IsNumber(c)) sb.Append(c);
        return sb.ToString();
    }

    public static Word[] Tokenize(string s)
    {
        var list = new List<Word>();
        foreach (Match m in WordRx.Matches(s))
            list.Add(new Word(Normalize(m.Value), m.Index, m.Length));
        return list.ToArray();
    }

    static bool Same(string a, string b) =>
        a == b || (a.Length >= 4 && b.Length >= 4 && string.CompareOrdinal(a, 0, b, 0, 4) == 0);

    /// <summary>
    /// Moves the cursor to just after the longest recent phrase found shortly ahead of it.
    /// Short phrases may only jump a little, so a common word like "the" can't yank the prompter forward.
    /// Never moves backward: the recognizer re-reports and revises words constantly.
    /// </summary>
    public static int Advance(int said, IReadOnlyList<string> script, IReadOnlyList<string> tail)
    {
        for (int k = Math.Min(tail.Count, 6); k >= 1; k--)
        {
            int reach = k >= 3 ? 40 : k == 2 ? 10 : 3;
            int lo = Math.Max(0, said - k), hi = Math.Min(script.Count - k, said + reach);
            if (lo > hi) continue;
            int off = tail.Count - k;
            for (int i = lo; i <= hi; i++)
            {
                bool all = true;
                for (int j = 0; j < k; j++)
                    if (!Same(script[i + j], tail[off + j])) { all = false; break; }
                if (all) return Math.Max(said, i + k);
            }
        }
        return said;
    }
}
