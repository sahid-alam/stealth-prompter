A floating teleprompter for screen recording: it sits under your camera, scrolls at your pace or follows your voice, and asks the OS to keep its window out of screen recordings.

## Download

| Platform | File |
| --- | --- |
| macOS 14+ (Apple Silicon and Intel) | `StealthPrompter-macOS-*.zip` |
| Windows 10 (2004+) / 11, 64-bit | `StealthPrompter-Windows-*.zip` |

## Install on macOS

Stealth Prompter isn't notarized by Apple yet, so macOS asks you to approve it **once**:

1. Download the macOS zip, double-click it to unzip, and drag **Stealth Prompter.app** into **Applications**.
2. Open the app. macOS says it "can't be opened" or "could not verify" it. Click **Done** (not *Move to Trash*).
3. Open **System Settings → Privacy & Security** and scroll down to **Security**. Next to *"Stealth Prompter" was blocked…*, click **Open Anyway** and confirm with your password or Touch ID.
4. Open the app again and click **Open Anyway** in the dialog. From now on it opens normally.

On **macOS 14 Sonoma** you can instead right-click the app, choose **Open**, then click **Open**.

<details><summary>Prefer Terminal?</summary>

```sh
xattr -dr com.apple.quarantine "/Applications/Stealth Prompter.app"
```
</details>

The app lives in the **menu bar** (top right), not the Dock. Voice follow asks for Microphone and Speech Recognition access the first time you turn it on.

## Install on Windows

1. Download the Windows zip, right-click it, choose **Extract All**, and open the extracted folder.
2. Run **StealthPrompter.exe**. If *"Windows protected your PC"* appears, click **More info → Run anyway**. You only do this once.

The app lives in the **system tray** (bottom right, next to the clock; you may need to open the **^** overflow).

## Before your first real recording

Do a 5-second test recording with your own recorder to confirm the prompter is hidden. Some macOS 15+ recorders ignore the hide request. If yours shows it, record a single window or app instead of the whole display.
