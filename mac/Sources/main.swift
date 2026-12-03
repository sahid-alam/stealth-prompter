// Stealth Prompter: a floating teleprompter for recording content.
// App:   ./mac/build.sh  → mac/build/Stealth Prompter.app (double-click it, or drag it into /Applications)
// CLI:   swiftc -O -swift-version 5 mac/Sources/*.swift -o prompter && ./prompter [script.md]   (any .md / .txt; else the last script)
//
// Lives in the menu bar (no Dock icon). Settings: menu bar icon → Settings…, the gear on hover, or ⌘,
// Prompter keys (when focused): space play/pause · ↑/↓ speed · ←/→ jump · +/- text size
//                               [ / ] background opacity · m mirror · r restart · esc pause · ? shortcut help
// Esc only pauses (it must never kill a recording session); quit with ⌘Q or the menu bar icon.
// Global hotkeys (work while another app is focused, e.g. during recording):
//   ⌃⌥Space play/pause · ⌃⌥V voice follow · ⌃⌥↑/↓ speed · ⌃⌥R restart · ⌃⌥H show/hide · ⌃⌥C click-through
// Voice follow listens on the mic, highlights the words you say and scrolls with you (needs the .app).
import AppKit

// `--selftest`: checks the speech-to-script matcher and the speed ramp.
if CommandLine.arguments.contains("--selftest") {
    let w = tokenize("The cat sat on the mat. Then the dog, the big dog, ran home.").map(\.key)
    precondition(w.count == 14 && w[5] == "mat")
    precondition(advance(said: 0, script: w, heard: ["the", "cat", "sat"]) == 3)              // phrase from the start
    precondition(advance(said: 3, script: w, heard: ["the", "cat", "sat"]) == 3)              // re-reported words: stay
    precondition(advance(said: 3, script: w, heard: ["on", "the", "mat"]) == 6)
    precondition(advance(said: 0, script: w, heard: ["the"]) == 1)                            // one word: tiny step only
    precondition(advance(said: 0, script: w, heard: ["home"]) == 0)                           // one word far ahead: ignored
    precondition(advance(said: 6, script: w, heard: ["the", "big", "dog", "ran"]) == 13)      // skipped words: jump
    precondition(advance(said: 6, script: w, heard: ["umm", "uh"]) == 6)                      // ad-libs: stay
    precondition(smooth(0, toward: 40, dt: 0) == 0)                                           // ramp starts at the old speed
    precondition(abs(smooth(0, toward: 40, dt: 0.3) - 40) < 40 * 0.051)                       // ~95% there after 0.3 s
    precondition(smooth(40, toward: 40, dt: 0.016) == 40)                                     // steady state is stable
    precondition(stripMarkdown("## Title\n**bold** `code`") == "Title\nbold code")
    print("selftest ok"); exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
