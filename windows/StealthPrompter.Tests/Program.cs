using StealthPrompter;

// Same cases as `prompter --selftest` in mac/Prompter.swift.
int failures = 0;
void Check(bool ok, string what)
{
    if (!ok) { failures++; Console.Error.WriteLine("FAIL: " + what); }
}

var w = Matcher.Tokenize("The cat sat on the mat. Then the dog, the big dog, ran home.").Select(x => x.Key).ToArray();
Check(w.Length == 14 && w[5] == "mat", "tokenize");
Check(Matcher.Advance(0, w, new[] { "the", "cat", "sat" }) == 3, "phrase from the start");
Check(Matcher.Advance(3, w, new[] { "the", "cat", "sat" }) == 3, "re-reported words: stay");
Check(Matcher.Advance(3, w, new[] { "on", "the", "mat" }) == 6, "on the mat");
Check(Matcher.Advance(0, w, new[] { "the" }) == 1, "one word: tiny step only");
Check(Matcher.Advance(0, w, new[] { "home" }) == 0, "one word far ahead: ignored");
Check(Matcher.Advance(6, w, new[] { "the", "big", "dog", "ran" }) == 13, "skipped words: jump");
Check(Matcher.Advance(6, w, new[] { "umm", "uh" }) == 6, "ad-libs: stay");

if (failures > 0) return 1;
Console.WriteLine("selftest ok");
return 0;
