# Stealth Prompter

A floating teleprompter for people who record their screen. It sits right under your camera so your eyes stay near the lens, scrolls at your pace or follows your voice, and asks the operating system to keep its window out of screen recordings.

Available for **macOS 14+** (Apple Silicon and Intel) and **Windows 10 (2004) / 11**.

## Features

- **Hidden from screen capture** (see the note below): your recording shows your screen, not your script.
- **Voice follow**: highlights each word as you say it and scrolls to keep your place. Ad-libs don't throw it off; skipping ahead does move it.
- **Smooth auto-scroll** with eased speed changes, a 3-2-1 countdown, and a progress bar.
- **Looks how you want**: any font, size, weight, line spacing, alignment, text and background colours, opacity, corner radius, margins, a reading-guide band, faded edges, and mirror/flip for glass teleprompter rigs.
- **Put it anywhere**: under the camera, top, center, bottom, sides, or drag it. Always-on-top and click-through modes.
- **Global hotkeys** that work while another app is focused.
- Load `.md` / `.txt` scripts (drag & drop works), or paste them in.

## Download

Get the latest build from [Releases](../../releases).

- **macOS**: unzip and move **Stealth Prompter.app** to Applications. The app isn't notarized yet, so the first time, right-click it and choose **Open**. It lives in the menu bar (no Dock icon).
- **Windows**: unzip and run **StealthPrompter.exe**. The app isn't code-signed yet, so SmartScreen may warn you: click **More info → Run anyway**. It lives in the system tray.

## Shortcuts

| Action | macOS | Windows |
| --- | --- | --- |
| Play / pause | ⌃⌥ Space | Ctrl+Alt+Space |
| Voice follow on/off | ⌃⌥ V | Ctrl+Alt+V |
| Faster / slower | ⌃⌥ ↑ / ↓ | Ctrl+Alt+↑ / ↓ |
| Restart | ⌃⌥ R | Ctrl+Alt+R |
| Show / hide prompter | ⌃⌥ H | Ctrl+Alt+H |
| Click-through on/off | ⌃⌥ C | Ctrl+Alt+C |

When the prompter is focused: Space play/pause · ↑/↓ speed · ←/→ jump · +/− text size · [ ] background opacity · M mirror · R restart · Esc pause · ? all shortcuts.

## About "hidden from screen capture"

The app uses each OS's official switch for this: `NSWindow.sharingType = .none` on macOS and `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` on Windows. How well recorders respect it varies:

- **Windows 10 2004+ / 11**: respected by most capture tools.
- **macOS 15 and later**: recorders built on Apple's ScreenCaptureKit may still capture the window ([Apple forum report](https://developer.apple.com/forums/thread/792152)). Older capture paths respect it.

**Always do a 5-second test recording with your own recorder before a real take.** If the prompter shows up, record a single window or app instead of the whole display, or put the prompter on a second screen that you don't record.

## Privacy

- **Voice follow on macOS** uses Apple's speech recognition, on-device when your language supports it.
- **Voice follow on Windows** uses Windows online speech recognition, which sends audio to Microsoft. It's off until you turn it on.
- The mic is opened as a normal shared input, so your recorder's audio isn't changed.
- Nothing is stored except your settings and last script.

## Build from source

- **macOS** (Xcode command-line tools): `./mac/build.sh`, which builds `mac/build/Stealth Prompter.app`. Add `--release` to also make a zip in `dist/`.
- **Windows** (.NET 8 SDK): see [windows/README.md](windows/README.md).

The version number lives in [VERSION](VERSION). Pushing a tag like `v1.0.0` makes GitHub Actions build both apps and create a draft release.

## License

[MIT](LICENSE)
