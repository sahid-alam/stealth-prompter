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

Get the latest build from [Releases](../../releases/latest).

### macOS: first launch

Stealth Prompter isn't notarized by Apple yet, so macOS asks you to approve it **once**:

1. Unzip the download and drag **Stealth Prompter.app** into **Applications**.
2. Open it. macOS says it "can't be opened" or "could not verify" it. Click **Done** (not *Move to Trash*).
3. Go to **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to *"Stealth Prompter" was blocked…*. Confirm with your password or Touch ID.
4. Open the app again and click **Open Anyway**. After this it opens normally.

On **macOS 14 Sonoma** you can instead right-click the app → **Open** → **Open**. Or, in Terminal:
`xattr -dr com.apple.quarantine "/Applications/Stealth Prompter.app"`

The app lives in the **menu bar** (top right), not the Dock.

### Windows: first launch

1. Right-click the zip → **Extract All**, then run **StealthPrompter.exe**.
2. If *"Windows protected your PC"* appears, click **More info → Run anyway** (once).

The app lives in the **system tray** (bottom right; check the **^** overflow).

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
