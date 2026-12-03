using System.Windows.Threading;
using SR = global::Windows.Media.SpeechRecognition;

namespace StealthPrompter;

// Everything speech-related lives in this file. To drop voice follow, delete it and the
// single `new WinRtVoiceFollow()` line in PrompterModel (swap in any IVoiceFollow).

public interface IVoiceFollow
{
    /// <summary>Words of the latest (partial or final) recognition result. Raised on the UI thread.</summary>
    event Action<string[]>? WordsHeard;
    /// <summary>Raised on the UI thread once, with a user-friendly message; the session is stopped.</summary>
    event Action<string>? Failed;
    void Start();
    void Stop();
}

/// <summary>
/// Windows.Media.SpeechRecognition continuous dictation (needs "Online speech recognition" enabled in
/// Settings > Privacy > Speech, and microphone access). Sessions end on their own (silence / time
/// limits), so a fresh one is started whenever one completes.
/// </summary>
public sealed class WinRtVoiceFollow : IVoiceFollow
{
    public event Action<string[]>? WordsHeard;
    public event Action<string>? Failed;

    readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    SR.SpeechRecognizer? rec;
    bool running;
    int generation;            // bumped on every new/stopped session so late events from old ones are ignored
    int quickFails;
    DateTime started;

    const string OnlineHint = "Turn on Settings > Privacy & security > Speech > Online speech recognition, then try again.";
    const string MicHint = "Allow microphone access: Settings > Privacy & security > Microphone (including \"Let desktop apps access your microphone\").";

    public void Start()
    {
        if (running) return;
        running = true;
        quickFails = 0;
        _ = RunSession();
    }

    public void Stop()
    {
        running = false;
        generation++;
        var r = rec;
        rec = null;
        if (r != null) _ = Release(r);
    }

    async Task RunSession()
    {
        int gen = ++generation;
        SR.SpeechRecognizer? r = null;
        try
        {
            r = new SR.SpeechRecognizer();
            var compiled = await r.CompileConstraintsAsync();
            if (gen != generation) { await Release(r); return; }
            if (compiled.Status != SR.SpeechRecognitionResultStatus.Success)
            {
                await Release(r);
                Fail(compiled.Status == SR.SpeechRecognitionResultStatus.TopicLanguageNotSupported
                    ? "Your Windows speech language isn't supported for dictation. Check Settings > Time & language > Speech."
                    : "Speech recognition couldn't start (" + compiled.Status + "). " + OnlineHint);
                return;
            }
            r.HypothesisGenerated += (_, e) => Post(gen, () => Heard(e.Hypothesis.Text));
            r.ContinuousRecognitionSession.ResultGenerated += (_, e) => Post(gen, () => Heard(e.Result.Text));
            r.ContinuousRecognitionSession.Completed += (sender, e) => Post(gen, () => { _ = Completed(e.Status); });
            rec = r;
            started = DateTime.UtcNow;
            await r.ContinuousRecognitionSession.StartAsync();
        }
        catch (Exception ex)
        {
            if (r != null) await Release(r);
            if (gen == generation) Fail(Describe(ex));
        }
    }

    void Post(int gen, Action a) =>
        ui.BeginInvoke(new Action(() => { if (running && gen == generation) a(); }));

    void Heard(string text)
    {
        var words = text.Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        if (words.Length > 0) WordsHeard?.Invoke(words);
    }

    async Task Completed(SR.SpeechRecognitionResultStatus status)
    {
        quickFails = (DateTime.UtcNow - started).TotalSeconds < 1 ? quickFails + 1 : 0;
        if (status == SR.SpeechRecognitionResultStatus.MicrophoneUnavailable) { Fail("The microphone is unavailable. " + MicHint); return; }
        if (status == SR.SpeechRecognitionResultStatus.NetworkFailure) { Fail("Voice follow needs an internet connection (Windows online speech recognition)."); return; }
        if (quickFails >= 5) { Fail("Speech recognition keeps stopping (" + status + "). " + OnlineHint); return; }

        var old = rec;
        rec = null;
        if (old != null) _ = Release(old);
        int gen = generation;
        await Task.Delay(200);
        if (running && gen == generation) await RunSession();
    }

    void Fail(string message)
    {
        Stop();
        Failed?.Invoke(message);
    }

    static string Describe(Exception ex)
    {
        uint hr = unchecked((uint)ex.HResult);
        if (hr == 0x80045509) return "Windows speech privacy statement not accepted. " + OnlineHint;
        if (hr == 0x80070005 || ex is UnauthorizedAccessException) return "Microphone access was denied. " + MicHint;
        if (hr == 0xC00D36E0) return "No microphone found.";
        if (hr == 0x8004503A) return "No speech language pack for your Windows language. Add one in Settings > Time & language > Speech.";
        return "Voice follow couldn't start: " + ex.Message + " " + OnlineHint;
    }

    static async Task Release(SR.SpeechRecognizer r)
    {
        try { await r.ContinuousRecognitionSession.CancelAsync(); } catch { }
        try { r.Dispose(); } catch { }
    }
}
