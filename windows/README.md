# Stealth Prompter for Windows

A floating teleprompter (WPF, .NET 8) whose window is excluded from screen capture. Port of the macOS app in `mac/Sources/`.

Requires Windows 10 version 2004 (build 19041) or later. No NuGet packages.

## Build / run

```
dotnet build windows/StealthPrompter/StealthPrompter.csproj -c Release
dotnet run --project windows/StealthPrompter -- path\to\script.md      # script path is optional
dotnet publish windows/StealthPrompter/StealthPrompter.csproj -c Release -r win-x64 --self-contained -p:PublishSingleFile=true
```

Matcher self-test (plain net8.0, runs anywhere): `dotnet run --project windows/StealthPrompter.Tests` prints `selftest ok`.

The version comes from the repo-root `VERSION` file. There is no app icon yet (the tray uses the stock application icon).

## Notes

- Settings are stored in `%APPDATA%\StealthPrompter\settings.json`, the script in `script.txt`.
- Hide from capture uses `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)`. Before Windows 10 2004 only `WDA_MONITOR` exists (recorders see a black box). Settings > Window shows the real result. Always do a short test recording with your recorder.
- Voice follow uses Windows online speech recognition. Enable Settings > Privacy & security > Speech > Online speech recognition, and allow microphone access for desktop apps. Audio is processed by Microsoft's service. All speech code is in `VoiceFollow.cs`.
- Global hotkeys (Ctrl+Alt+Space / V / Up / Down / R / H / C) skip any key another app already owns; Settings > Playback lists which ones failed.
- Esc pauses (it does not quit). Quit from the tray icon. Click-through can only be turned off by Ctrl+Alt+C or the tray menu.
