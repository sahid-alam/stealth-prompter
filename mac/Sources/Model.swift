import AppKit
import SwiftUI

var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
/// nil (= no animation) when the user asked for reduced motion.
func motion(_ a: Animation = .easeOut(duration: 0.25)) -> Animation? { reduceMotion ? nil : a }

/// The scroll position changes every display frame. It lives apart from `Prompter` so only the
/// prompter view re-renders per frame, not the Settings window that observes `Prompter`.
final class ScrollState: ObservableObject { @Published var offset: CGFloat = 0 }

final class Prompter: ObservableObject {
    @Published var prefs = Prefs.load() {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save()
            if !prefs.sameLayout(as: oldValue) { layout = nil; cachedTarget = nil }
            onPrefs?(oldValue)
        }
    }
    @Published var script = UserDefaults.standard.string(forKey: "script") ?? welcome {
        didSet { UserDefaults.standard.set(script, forKey: "script"); layout = nil; words = tokenize(script); said = 0 }
    }
    let scroll = ScrollState()
    var offset: CGFloat { get { scroll.offset } set { scroll.offset = newValue } }
    @Published var playing = false { didSet { onState() } }
    @Published var count = 0                 // countdown seconds left
    @Published var textHeight: CGFloat = 1 { didSet { cachedTarget = nil } }
    @Published var showHelp = false          // shortcut cheat-sheet overlay
    // Voice follow
    @Published var listening = false { didSet { onState() } }
    @Published var said = 0 { didSet { cachedTarget = nil } }   // script words already spoken; words[said] is next
    @Published var voiceNote: String?        // permission / error message shown on the prompter
    private(set) var words: [Word] = []
    private let listener = Listener()
    private var lastTail: [String] = []
    // Both caches are dropped when the script, said, or anything affecting wrapping changes, never per frame.
    private var layout: (storage: NSTextStorage, lm: NSLayoutManager, tc: NSTextContainer)?
    private var cachedTarget: CGFloat?
    private var velocity = 0.0               // pt/s, eased toward the wanted speed
    private var countTimer: Timer?
    var onPrefs: ((Prefs) -> Void)?
    var onState: () -> Void = {}             // playing / listening changed (menu bar icon)
    var wake: () -> Void = {}                // the display link pauses when idle; this restarts it
    var openSettings: () -> Void = {}
    var moveWindow: (_ ended: Bool) -> Void = { _ in }

    init() {
        words = tokenize(script)
        listener.onWords = { [weak self] in self?.heard($0) }
        listener.onFail = { [weak self] msg in self?.listening = false; self?.voiceNote = msg }
    }

    /// Advances the scroll by `dt` real seconds. Called once per display frame.
    func tick(_ dt: Double) {
        if listening {   // glide so the next word to say sits on the reading line
            offset += (target - offset) * CGFloat(min(1, dt * 6))
            return
        }
        let goal = playing && count == 0 ? prefs.speed * 40 : 0
        velocity = smooth(velocity, toward: goal, dt: dt, tau: reduceMotion ? 0.03 : 0.1)
        if goal == 0 && velocity < 0.5 { velocity = 0 }
        offset += CGFloat(velocity * dt)
        if offset >= textHeight { offset = textHeight; velocity = 0; playing = false }
    }
    var idle: Bool { !playing && !listening && velocity == 0 }

    func toggle() {
        if listening { return toggleVoice() }    // space pauses voice follow too
        countTimer?.invalidate()
        if playing { playing = false; count = 0; return }
        if offset >= textHeight { offset = 0 }
        playing = true; wake()
        guard offset == 0, prefs.countdown > 0 else { return }   // countdown only when starting from the top
        count = prefs.countdown
        countTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.count > 0 else { t.invalidate(); return }
                self.count -= 1
            }
        }
    }
    /// Stops scrolling and voice follow (Esc). Never quits.
    func pause() {
        if listening { toggleVoice() }
        countTimer?.invalidate(); playing = false; count = 0
    }
    func restart() { countTimer?.invalidate(); playing = false; count = 0; velocity = 0; offset = 0; said = 0 }
    func nudge(_ d: CGFloat) {
        offset = min(max(0, offset + d), textHeight)
        if listening { syncSaidToOffset() }       // scrolling by hand re-points voice follow
    }

    // MARK: Voice follow

    func toggleVoice() {
        if listening { listener.stop(); listening = false; return }
        countTimer?.invalidate(); playing = false; count = 0; voiceNote = nil; velocity = 0
        syncSaidToOffset()                       // pick up from whatever is on the reading line now
        lastTail = []
        listening = true
        wake()
        listener.start()
    }

    func syncSaidToOffset() {
        said = words.firstIndex { lineTop($0.range.lowerBound) >= offset - 2 } ?? words.count
    }

    func heard(_ spoken: [String]) {
        let tail = spoken.suffix(6).map(normalize).filter { !$0.isEmpty }
        guard !tail.isEmpty, tail != lastTail else { return }
        lastTail = tail
        said = advance(said: said, script: words.map(\.key), heard: tail)
    }

    /// Scroll offset that puts words[said] on the reading line.
    private var target: CGFloat {
        if let t = cachedTarget { return t }
        let t = said < words.count ? lineTop(words[said].range.lowerBound) : textHeight
        cachedTarget = t
        return t
    }

    /// Y of the top of the line holding `i`, in the same space as `offset`.
    /// TextKit mirrors SwiftUI's layout; the result is rescaled to the measured height to cancel small drift.
    func lineTop(_ i: String.Index) -> CGFloat {
        let p = prefs, width = max(50, p.width - 2 * p.margin)
        if layout == nil {
            let ps = NSMutableParagraphStyle(); ps.lineSpacing = p.size * p.lineSpacing
            let storage = NSTextStorage(string: script, attributes: [.font: p.nsFont, .paragraphStyle: ps])
            let lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc); storage.addLayoutManager(lm); lm.ensureLayout(for: tc)
            layout = (storage, lm, tc)
        }
        guard let l = layout, !script.isEmpty else { return 0 }
        let g = l.lm.glyphIndexForCharacter(at: NSRange(i..<i, in: script).location)
        let total = l.lm.usedRect(for: l.tc).height
        return total > 0 ? l.lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY * textHeight / total : 0
    }
    func faster() { prefs.speed = min(6, prefs.speed + 0.25) }
    func slower() { prefs.speed = max(0.25, prefs.speed - 0.25) }

    func open(_ url: URL) {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            voiceNote = "Couldn't read \(url.lastPathComponent) as text."
            return
        }
        script = stripMarkdown(raw); restart()
    }
    func openPanel() {
        let p = NSOpenPanel()
        p.sharingType = prefs.hideFromCapture ? .none : .readOnly
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { open(u) }
    }

    static let welcome = """
    Welcome to Stealth Prompter.

    Paste your script in Settings, open a .md / .txt file from the menu bar icon, or drop one onto this window.

    Press space to start. Up and down change the speed. Press ? for all shortcuts.

    Hover over this window for controls. Drag it anywhere, or pick a position in Settings.
    """
}
