// Prompter: a floating teleprompter for recording content.
// App:   ./build.sh  → Prompter.app (double-click it, or drag it into /Applications)
// CLI:   swiftc -O Prompter.swift -o prompter && ./prompter [script.md]   (any .md / .txt; else the last script)
//
// Lives in the menu bar (no Dock icon). Settings: menu bar icon → Settings…, the gear on hover, or ⌘,
// Prompter keys (when focused): space play/pause · ↑/↓ speed · ←/→ jump · +/- text size
//                               [ / ] background opacity · m mirror · r restart · esc quit
// Global hotkeys (work while another app is focused, e.g. during recording):
//   ⌃⌥Space play/pause · ⌃⌥V voice follow · ⌃⌥↑/↓ speed · ⌃⌥R restart · ⌃⌥H show/hide · ⌃⌥C click-through
// Voice follow listens on the mic, highlights the words you say and scrolls with you (needs Prompter.app).
import AppKit
import SwiftUI
import Carbon.HIToolbox
import Speech
import AVFoundation

// MARK: - Settings

struct RGBA: Codable, Equatable {
    var r, g, b, a: Double
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    /// Takes the hue of `c` but keeps this colour's alpha (opacity has its own slider).
    func withRGB(of c: Color) -> RGBA {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        return RGBA(r: n.redComponent, g: n.greenComponent, b: n.blueComponent, a: a)
    }
}

enum Spot: String, Codable, CaseIterable {
    case camera = "Under camera", top = "Top", center = "Center", bottom = "Bottom",
         left = "Left", right = "Right", custom = "Where I drag it"
}

struct Prefs: Codable, Equatable {
    var font = "System"
    var size = 38.0
    var weight = 1                 // 0 regular · 1 medium · 2 semibold · 3 bold
    var lineSpacing = 0.35         // × font size
    var align = 1                  // 0 left · 1 center · 2 right
    var textColor = RGBA(r: 1, g: 1, b: 1, a: 1)
    var highlight = RGBA(r: 1, g: 0.84, b: 0.04, a: 1)   // current word in voice follow
    var background = RGBA(r: 0.06, g: 0.06, b: 0.07, a: 0.88)
    var corner = 22.0
    var margin = 36.0
    var guide = true
    var guideAt = 0.32             // reading line, fraction of window height
    var fade = true
    var mirrorH = false
    var mirrorV = false
    var speed = 1.0                // × 40 pt/s
    var countdown = 3
    var spot = Spot.camera
    var width = 860.0
    var height = 260.0
    var onTop = true
    var hideFromCapture = true
    var clickThrough = false

    var nsFont: NSFont {
        let w = min(max(weight, 0), 3)
        if font != "System",
           let f = NSFontManager.shared.font(withFamily: font, traits: [], weight: [5, 6, 8, 9][w], size: size) { return f }
        return .systemFont(ofSize: size, weight: [.regular, .medium, .semibold, .bold][w])
    }

    // Saved as JSON merged over the defaults, so new fields (or a hand-edited partial blob) never wipe the rest.
    static func load() -> Prefs {
        guard let saved = UserDefaults.standard.string(forKey: "prefs")?.data(using: .utf8),
              let s = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
              let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Prefs())) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: base.merging(s) { $1 }),
              let p = try? JSONDecoder().decode(Prefs.self, from: merged) else { return Prefs() }
        return p
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(String(decoding: d, as: UTF8.self), forKey: "prefs") }
    }
}

// MARK: - Model

final class Prompter: ObservableObject {
    @Published var prefs = Prefs.load() { didSet { if prefs != oldValue { prefs.save(); onPrefs?(oldValue) } } }
    @Published var script = UserDefaults.standard.string(forKey: "script") ?? welcome {
        didSet { UserDefaults.standard.set(script, forKey: "script"); words = tokenize(script); said = 0 }
    }
    @Published var offset: CGFloat = 0
    @Published var playing = false
    @Published var count = 0                 // countdown seconds left
    @Published var textHeight: CGFloat = 1
    // Voice follow
    @Published var listening = false
    @Published var said = 0                  // script words already spoken; words[said] is next
    @Published var voiceNote: String?        // permission / error message shown on the prompter
    private(set) var words: [Word] = []
    private let listener = Listener()
    private var lastTail: [String] = []
    private var layout: (key: String, storage: NSTextStorage, lm: NSLayoutManager, tc: NSTextContainer)?
    var onPrefs: ((Prefs) -> Void)?
    var openSettings: () -> Void = {}
    var moveWindow: (_ ended: Bool) -> Void = { _ in }
    private var last = CACurrentMediaTime()
    private var countTimer: Timer?

    init() {
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)   // keeps scrolling while menus / sliders are tracking
        words = tokenize(script)
        listener.onWords = { [weak self] in self?.heard($0) }
        listener.onFail = { [weak self] msg in self?.listening = false; self?.voiceNote = msg }
    }

    func tick() {
        let now = CACurrentMediaTime(); defer { last = now }
        if listening {   // glide so the next word to say sits on the reading line
            let target = said < words.count ? lineTop(words[said].range.lowerBound) : textHeight
            offset += (target - offset) * CGFloat(min(1, (now - last) * 6))
            return
        }
        guard playing, count == 0 else { return }
        offset += CGFloat(prefs.speed * 40 * (now - last))
        if offset >= textHeight { offset = textHeight; playing = false }
    }

    func toggle() {
        if listening { return toggleVoice() }    // space pauses voice follow too
        countTimer?.invalidate()
        if playing { playing = false; count = 0; return }
        if offset >= textHeight { offset = 0 }
        playing = true
        guard offset == 0, prefs.countdown > 0 else { return }   // countdown only when starting from the top
        count = prefs.countdown
        countTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.count > 0 else { t.invalidate(); return }
                self.count -= 1
            }
        }
    }
    func restart() { countTimer?.invalidate(); playing = false; count = 0; offset = 0; said = 0 }
    func nudge(_ d: CGFloat) {
        offset = min(max(0, offset + d), textHeight)
        if listening { syncSaidToOffset() }       // scrolling by hand re-points voice follow
    }

    // MARK: Voice follow

    func toggleVoice() {
        if listening { listener.stop(); listening = false; return }
        countTimer?.invalidate(); playing = false; count = 0; voiceNote = nil
        syncSaidToOffset()                       // pick up from whatever is on the reading line now
        lastTail = []
        listening = true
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

    /// Y of the top of the line holding `i`, in the same space as `offset`.
    /// TextKit mirrors SwiftUI's layout; the result is rescaled to the measured height to cancel small drift.
    func lineTop(_ i: String.Index) -> CGFloat {
        let p = prefs, width = max(50, p.width - 2 * p.margin)
        let key = "\(script.hashValue)|\(p.font)|\(p.weight)|\(p.size)|\(p.lineSpacing)|\(width)"
        if layout?.key != key {
            let ps = NSMutableParagraphStyle(); ps.lineSpacing = p.size * p.lineSpacing
            let storage = NSTextStorage(string: script, attributes: [.font: p.nsFont, .paragraphStyle: ps])
            let lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc); storage.addLayoutManager(lm); lm.ensureLayout(for: tc)
            layout = (key, storage, lm, tc)
        }
        guard let l = layout, !script.isEmpty else { return 0 }
        let g = l.lm.glyphIndexForCharacter(at: NSRange(i..<i, in: script).location)
        let total = l.lm.usedRect(for: l.tc).height
        return total > 0 ? l.lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY * textHeight / total : 0
    }
    func faster() { prefs.speed = min(6, prefs.speed + 0.25) }
    func slower() { prefs.speed = max(0.25, prefs.speed - 0.25) }

    func open(_ url: URL) {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return }
        script = stripMarkdown(raw); restart()
    }
    func openPanel() {
        let p = NSOpenPanel()
        p.sharingType = prefs.hideFromCapture ? .none : .readOnly
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { open(u) }
    }

    static let welcome = """
    Welcome to Prompter.

    Paste your script in Settings, or open a .md / .txt file from the menu bar icon.

    Press space to start. Up and down change the speed.

    Hover over this window for controls. Drag it anywhere, or pick a position in Settings.
    """
}

struct Word { let key: String; let range: Range<String.Index> }

func normalize(_ w: String) -> String { w.lowercased().filter { $0.isLetter || $0.isNumber } }

func tokenize(_ s: String) -> [Word] {
    s.ranges(of: try! Regex("[\\p{L}\\p{N}][\\p{L}\\p{N}'’]*")).map { Word(key: normalize(String(s[$0])), range: $0) }
}

/// Moves the cursor to just after the longest recent phrase found shortly ahead of it.
/// Short phrases may only jump a little, so a common word like "the" can't yank the prompter forward.
/// Never moves backward: the recognizer re-reports and revises words constantly.
func advance(said: Int, script: [String], heard tail: [String]) -> Int {
    func same(_ a: String, _ b: String) -> Bool { a == b || (a.count >= 4 && b.count >= 4 && a.prefix(4) == b.prefix(4)) }
    for k in stride(from: min(tail.count, 6), through: 1, by: -1) {
        let phrase = Array(tail.suffix(k)), reach = k >= 3 ? 40 : k == 2 ? 10 : 3
        let lo = max(0, said - k), hi = min(script.count - k, said + reach)
        guard lo <= hi else { continue }
        for i in lo...hi where zip(script[i..<i + k], phrase).allSatisfy(same) { return max(said, i + k) }
    }
    return said
}

// Mic → on-device speech recognition. Reads the mic as a normal shared client (no exclusive/"hog" mode,
// no voice processing), so a recorder using the same mic keeps getting the same audio.
final class Listener {
    var onWords: ([String]) -> Void = { _ in }
    var onFail: (String) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private let lock = NSLock()                         // `request` is read on the audio thread
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var running = false, started = Date(), quickFails = 0

    func start() {
        // Without these keys (bare CLI binary) macOS would kill the process on mic access.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            return onFail("Voice follow needs Prompter.app. Run ./build.sh and open the app.")
        }
        SFSpeechRecognizer.requestAuthorization { status in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                DispatchQueue.main.async {
                    guard status == .authorized else { return self.onFail("Allow Speech Recognition for Prompter in System Settings → Privacy & Security.") }
                    guard mic else { return self.onFail("Allow Microphone for Prompter in System Settings → Privacy & Security.") }
                    self.begin()
                }
            }
        }
    }

    private func begin() {
        recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let rec = recognizer, rec.isAvailable else { return onFail("Speech recognition isn't available for your language.") }
        let input = engine.inputNode, hw = input.outputFormat(forBus: 0)
        guard hw.sampleRate > 0 else { return onFail("No microphone found.") }
        // Tap must keep the hardware sample rate; only downmix to mono.
        let fmt = hw.channelCount > 1 ? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hw.sampleRate, channels: 1, interleaved: false) : hw
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            self.lock.lock(); let r = self.request; self.lock.unlock()
            r?.append(buf)
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            return onFail("Couldn't start the microphone: \(error.localizedDescription)")
        }
        running = true; quickFails = 0
        newTask()
    }

    private func newTask() {
        guard running, let rec = recognizer else { return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }   // private, no server time cap
        lock.lock(); request = r; lock.unlock()
        started = Date()
        task = rec.recognitionTask(with: r) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.running, self.request === r else { return }
                if let result { self.onWords(result.bestTranscription.segments.map(\.substring)) }
                guard error != nil || result?.isFinal == true else { return }
                // Sessions end on their own (silence, ~1 min limits): roll over to a fresh one.
                self.quickFails = Date().timeIntervalSince(self.started) < 1 ? self.quickFails + 1 : 0
                guard self.quickFails < 5 else {
                    self.stop()
                    return self.onFail("Speech recognition stopped: \(error?.localizedDescription ?? "unknown error")")
                }
                r.endAudio()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.newTask() }
            }
        }
    }

    func stop() {
        running = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        task?.cancel(); task = nil
    }
}

func stripMarkdown(_ raw: String) -> String {
    raw.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
        var l = String(line)
        while l.hasPrefix("#") { l.removeFirst() }
        return l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }.joined(separator: "\n")
}

// MARK: - Prompter view

struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    // max, not last: sibling views report the default 0 and would overwrite the real height.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct ScriptText: View, Equatable {   // Equatable: not re-laid-out on every scroll frame
    let text: String, p: Prefs
    var current: Range<String.Index>? = nil      // voice follow: next word to say
    var body: some View {
        let a: (TextAlignment, Alignment) = [(.leading, .leading), (.center, .center), (.trailing, .trailing)][p.align]
        var s = AttributedString(text.isEmpty ? " " : text)
        if let current, let r = Range(current, in: s) {
            s[s.startIndex..<r.lowerBound].foregroundColor = p.textColor.color.opacity(0.38)   // already said
            s[r].foregroundColor = p.highlight.color
        }
        return Text(s)
            .font(Font(p.nsFont as CTFont))
            .foregroundStyle(p.textColor.color)
            .lineSpacing(p.size * p.lineSpacing)
            .multilineTextAlignment(a.0)
            .frame(maxWidth: .infinity, alignment: a.1)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PrompterView: View {
    @ObservedObject var m: Prompter
    @State private var hover = false

    var body: some View {
        let p = m.prefs
        let shape = RoundedRectangle(cornerRadius: p.corner, style: .continuous)
        GeometryReader { geo in
            let h = geo.size.height, lineH = p.size * 1.25
            ZStack(alignment: .top) {
                if p.guide {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(p.textColor.color.opacity(0.09))
                        .frame(height: lineH + 12)
                        .padding(.horizontal, 12)
                        .offset(y: h * p.guideAt - 6)
                }
                ScriptText(text: m.script, p: p,
                           current: m.listening && m.said < m.words.count ? m.words[m.said].range : nil)
                    .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
                    .padding(.horizontal, p.margin)
                    .offset(y: h * p.guideAt - m.offset)
            }
            .frame(width: geo.size.width, height: h, alignment: .top)
            .clipped()
            .mask(fadeMask(p.fade))
            .scaleEffect(x: p.mirrorH ? -1 : 1, y: p.mirrorV ? -1 : 1)
            .overlay(alignment: .bottom) { progress }
            .overlay { if m.count > 0 { countdown } }
            .overlay(alignment: .topTrailing) { if m.listening { listeningBadge } }
            .overlay(alignment: .top) { if let n = m.voiceNote { note(n) } }
            .overlay(alignment: .bottom) { if hover { controls } }
        }
        .overlay(alignment: .top) {
            if hover { Capsule().fill(.white.opacity(0.35)).frame(width: 40, height: 5).padding(.top, 7).help("Drag to move") }
        }
        .background(shape.fill(p.background.color))
        .clipShape(shape)
        // Drag anywhere to move the window (the buttons still get their clicks first).
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3).onChanged { _ in m.moveWindow(false) }.onEnded { _ in m.moveWindow(true) })
        .onPreferenceChange(HeightKey.self) { v in MainActor.assumeIsolated { if m.textHeight != max(1, v) { m.textHeight = max(1, v) } } }
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }

    func fadeMask(_ on: Bool) -> LinearGradient {
        LinearGradient(stops: on ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                    .init(color: .black, location: 0.8), .init(color: .clear, location: 1)]
                                 : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    var progress: some View {
        GeometryReader { g in
            Capsule().fill(m.prefs.textColor.color.opacity(0.45))
                .frame(width: g.size.width * min(1, m.offset / m.textHeight), height: 3)
        }
        .frame(height: 3)
    }

    var countdown: some View {
        Text("\(m.count)")
            .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(m.prefs.textColor.color)
            .frame(width: 120, height: 120)
            .background(.black.opacity(0.45), in: Circle())
            .transition(.scale.combined(with: .opacity))
    }

    var listeningBadge: some View {
        Label("Listening", systemImage: "waveform")
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.red.opacity(0.75), in: Capsule())
            .padding(10)
    }

    func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.orange.opacity(0.85), in: Capsule())
            .padding(10)
            .onTapGesture { m.voiceNote = nil }
    }

    var controls: some View {
        HStack(spacing: 4) {
            button("backward.end.fill", "Restart (r)") { m.restart() }
            button("tortoise.fill", "Slower (↓)") { m.slower() }
            button(m.playing ? "pause.fill" : "play.fill", "Play / pause (space)", big: true) { m.toggle() }
            button("hare.fill", "Faster (↑)") { m.faster() }
            button(m.listening ? "mic.fill" : "mic", m.listening ? "Stop voice follow (⌃⌥V)" : "Voice follow: scroll as I speak (⌃⌥V)") {
                m.toggleVoice()
            }
            .foregroundStyle(m.listening ? .red : .white)
            Text(String(format: "%.2f×", m.prefs.speed))
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 44)
            Divider().frame(height: 18).padding(.horizontal, 4)
            button("arrow.left.and.right.righttriangle.left.righttriangle.right", "Mirror (m)") { m.prefs.mirrorH.toggle() }
            button(m.prefs.hideFromCapture ? "eye.slash.fill" : "eye.fill",
                   m.prefs.hideFromCapture ? "Hidden from screen capture" : "Visible to screen capture") {
                m.prefs.hideFromCapture.toggle()
            }
            button("gearshape.fill", "Settings (⌘,)") { m.openSettings() }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 14)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    func button(_ icon: String, _ help: String, big: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: big ? 17 : 13, weight: .semibold))
                .frame(width: big ? 36 : 28, height: big ? 36 : 28)
                .background(big ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.clear), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.white).help(help)
    }
}

final class PromptHost: NSHostingView<PrompterView> {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }   // drag/click works without focusing first
    override func scrollWheel(with e: NSEvent) {          // trackpad / wheel scrubs the script
        rootView.m.nudge(-e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12))
    }
    override func keyDown(with e: NSEvent) {
        let m = rootView.m
        if e.modifierFlags.contains(.command) { return super.keyDown(with: e) }
        switch e.keyCode {
        case 49: m.toggle()                                  // space
        case 126: m.faster()                                 // ↑
        case 125: m.slower()                                 // ↓
        case 123: m.nudge(-m.prefs.size * 3)                 // ←
        case 124: m.nudge(m.prefs.size * 3)                  // →
        case 53: NSApp.terminate(nil)                        // esc
        default:
            switch e.charactersIgnoringModifiers ?? "" {
            case "+", "=": m.prefs.size = min(140, m.prefs.size + 2)
            case "-": m.prefs.size = max(14, m.prefs.size - 2)
            case "]": m.prefs.background.a = min(1, m.prefs.background.a + 0.1)
            case "[": m.prefs.background.a = max(0, m.prefs.background.a - 0.1)
            case "m": m.prefs.mirrorH.toggle()
            case "r": m.restart()
            default: super.keyDown(with: e)
            }
        }
    }
}

// MARK: - Settings view

struct SettingsView: View {
    @ObservedObject var m: Prompter
    static let families = ["System"] + NSFontManager.shared.availableFontFamilies.sorted()
    static let textColors = [RGBA(r: 1, g: 1, b: 1, a: 1), RGBA(r: 1, g: 0.84, b: 0.04, a: 1),
                             RGBA(r: 0.3, g: 0.9, b: 0.45, a: 1), RGBA(r: 0.35, g: 0.8, b: 1, a: 1),
                             RGBA(r: 1, g: 0.45, b: 0.6, a: 1), RGBA(r: 0.08, g: 0.08, b: 0.1, a: 1)]
    static let backgrounds = [RGBA(r: 0.06, g: 0.06, b: 0.07, a: 1), RGBA(r: 0.17, g: 0.17, b: 0.19, a: 1),
                              RGBA(r: 0.05, g: 0.09, b: 0.2, a: 1), RGBA(r: 0.04, g: 0.16, b: 0.12, a: 1),
                              RGBA(r: 0.25, g: 0.06, b: 0.12, a: 1), RGBA(r: 0.97, g: 0.96, b: 0.93, a: 1)]

    var body: some View {
        TabView {
            script.tabItem { Label("Script", systemImage: "doc.text") }
            Form { text }.formStyle(.grouped).tabItem { Label("Text", systemImage: "textformat") }
            Form { look }.formStyle(.grouped).tabItem { Label("Look", systemImage: "paintpalette") }
            Form { window }.formStyle(.grouped).tabItem { Label("Window", systemImage: "macwindow") }
            Form { playback }.formStyle(.grouped).tabItem { Label("Playback", systemImage: "play.circle") }
        }
        .padding(12)
        .frame(width: 540, height: 600)
    }

    var script: some View {
        let words = m.script.split(whereSeparator: \.isWhitespace).count
        let secs = Int(m.textHeight / (m.prefs.speed * 40))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { m.openPanel() } label: { Label("Open File…", systemImage: "folder") }
                Button {
                    if let s = NSPasteboard.general.string(forType: .string) { m.script = stripMarkdown(s); m.restart() }
                } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                Spacer()
                Text("\(words) words · \(secs / 60):\(String(format: "%02d", secs % 60)) at \(String(format: "%.2f", m.prefs.speed))×")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            TextEditor(text: $m.script)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
        }
        .padding(8)
    }

    @ViewBuilder var text: some View {
        Section("Font") {
            Picker("Family", selection: $m.prefs.font) { ForEach(Self.families, id: \.self) { Text($0) } }
            Picker("Weight", selection: $m.prefs.weight) {
                Text("Regular").tag(0); Text("Medium").tag(1); Text("Semibold").tag(2); Text("Bold").tag(3)
            }.pickerStyle(.segmented)
            slider("Size", $m.prefs.size, 14...140, "%.0f pt")
            slider("Line spacing", $m.prefs.lineSpacing, 0...1.5, "%.2f")
            Picker("Alignment", selection: $m.prefs.align) {
                Image(systemName: "text.alignleft").tag(0)
                Image(systemName: "text.aligncenter").tag(1)
                Image(systemName: "text.alignright").tag(2)
            }.pickerStyle(.segmented)
        }
        Section("Color") { colorRow("Text", $m.prefs.textColor, Self.textColors) }
        Section("Preview") {
            Text("The quick brown fox jumps over the lazy dog.")
                .font(Font(m.prefs.nsFont.withSize(min(m.prefs.size, 30)) as CTFont))
                .foregroundStyle(m.prefs.textColor.color)
                .frame(maxWidth: .infinity).padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(m.prefs.background.color))
        }
    }

    @ViewBuilder var look: some View {
        Section("Background") {
            colorRow("Color", $m.prefs.background, Self.backgrounds)
            slider("Opacity", $m.prefs.background.a, 0...1, "%.0f%%", scale: 100)
            slider("Corner radius", $m.prefs.corner, 0...48, "%.0f")
            slider("Side margin", $m.prefs.margin, 0...200, "%.0f")
        }
        Section("Reading aids") {
            Toggle("Reading guide band", isOn: $m.prefs.guide)
            slider("Guide position", $m.prefs.guideAt, 0.05...0.8, "%.0f%%", scale: 100)
            Toggle("Fade top and bottom edges", isOn: $m.prefs.fade)
        }
        Section {
            Toggle("Mirror horizontally", isOn: $m.prefs.mirrorH)
            Toggle("Flip vertically", isOn: $m.prefs.mirrorV)
        } header: { Text("Mirror") } footer: { Text("For beam-splitter glass teleprompter rigs.").foregroundStyle(.secondary) }
    }

    @ViewBuilder var window: some View {
        Section("Position & size") {
            Picker("Position", selection: $m.prefs.spot) { ForEach(Spot.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            slider("Width", $m.prefs.width, 300...2000, "%.0f")
            slider("Height", $m.prefs.height, 100...1200, "%.0f")
        }
        Section {
            Toggle("Hide from screen recording & sharing", isOn: $m.prefs.hideFromCapture)
            Toggle("Always on top", isOn: $m.prefs.onTop)
            Toggle("Click-through (mouse passes to apps below)", isOn: $m.prefs.clickThrough)
        } header: { Text("Behavior") } footer: {
            Text("Hiding asks macOS to exclude Prompter's windows from capture. Some recorders on macOS 15+ ignore it, so do a 5-second test recording with yours first. Click-through: use ⌃⌥C or the menu bar icon to turn it off.")
                .foregroundStyle(.secondary)
        }
        Section { Button("Reset all settings", role: .destructive) { m.prefs = Prefs() } }
    }

    @ViewBuilder var playback: some View {
        Section("Scrolling") {
            slider("Speed", $m.prefs.speed, 0.25...6, "%.2f×")
            Stepper("Countdown before start: \(m.prefs.countdown == 0 ? "off" : "\(m.prefs.countdown) s")",
                    value: $m.prefs.countdown, in: 0...10)
        }
        Section {
            Toggle("Follow my voice (uses the microphone)", isOn: Binding(get: { m.listening }, set: { _ in m.toggleVoice() }))
            colorRow("Current word", $m.prefs.highlight, Self.textColors)
            if let n = m.voiceNote { Text(n).foregroundStyle(.orange) }
        } header: { Text("Voice follow") } footer: {
            Text("Highlights each word as you say it and scrolls to keep your place. Speech is recognised on this Mac when your language supports it. Prompter reads the mic as a shared listener, the same way your recorder does, so it doesn't change what gets recorded.")
                .foregroundStyle(.secondary)
        }
        Section("Global hotkeys (work in any app)") {
            ForEach([("⌃⌥ Space", "Play / pause"), ("⌃⌥ V", "Voice follow on / off"), ("⌃⌥ ↑ / ↓", "Faster / slower"), ("⌃⌥ R", "Restart"),
                     ("⌃⌥ H", "Show / hide prompter"), ("⌃⌥ C", "Toggle click-through")], id: \.0) { k, v in
                LabeledContent(v) { Text(k).monospaced() }
            }
        }
        Section("When the prompter is focused") {
            ForEach([("Space", "Play / pause"), ("↑ / ↓", "Speed"), ("← / →", "Jump back / forward"),
                     ("+ / −", "Text size"), ("[ / ]", "Background opacity"), ("M", "Mirror"),
                     ("R", "Restart"), ("Scroll", "Scrub through script"), ("Esc", "Quit")], id: \.0) { k, v in
                LabeledContent(v) { Text(k).monospaced() }
            }
        }
    }

    func slider(_ title: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ fmt: String, scale: Double = 1) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: v, in: r)
                Text(String(format: fmt, v.wrappedValue * scale)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
        }
    }

    func colorRow(_ title: String, _ c: Binding<RGBA>, _ presets: [RGBA]) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                ForEach(presets.indices, id: \.self) { i in
                    let x = c.wrappedValue, y = presets[i]
                    let on = abs(x.r - y.r) + abs(x.g - y.g) + abs(x.b - y.b) < 0.02
                    Circle().fill(presets[i].color).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: on ? 2.5 : 0))
                        .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                        .onTapGesture { c.wrappedValue = c.wrappedValue.withRGB(of: presets[i].color) }
                }
                ColorPicker("", selection: Binding(get: { c.wrappedValue.color },
                                                   set: { c.wrappedValue = c.wrappedValue.withRGB(of: $0) }),
                            supportsOpacity: false).labelsHidden()
            }
        }
    }
}

// MARK: - App

final class PromptWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }   // may sit over the menu bar / notch
}

var hotKeyActions: [UInt32: () -> Void] = [:]

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let m = Prompter()
    var win: PromptWindow!
    var settings: NSWindow?
    var item: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.count > 1 { m.open(URL(fileURLWithPath: CommandLine.arguments[1])) }
        win = PromptWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 260),
                           styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentView = PromptHost(rootView: PrompterView(m: m))
        win.setFrameAutosaveName("Prompter")
        win.delegate = self
        m.openSettings = { [weak self] in self?.showSettings() }
        m.moveWindow = { [weak self] ended in self?.drag(ended: ended) }
        m.onPrefs = { [weak self] old in self?.apply(old) }
        apply(nil)
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(win.contentView)
        setUpMenus()
        registerHotKeys()
        NSApp.activate(ignoringOtherApps: true)
    }

    func apply(_ old: Prefs?) {
        let p = m.prefs
        win.level = p.onTop ? .statusBar : .normal
        win.ignoresMouseEvents = p.clickThrough
        for w in [win, settings, NSColorPanel.shared] as [NSWindow?] { w?.sharingType = p.hideFromCapture ? .none : .readOnly }
        if old == nil || old!.spot != p.spot || old!.width != p.width || old!.height != p.height { place() }
        win.invalidateShadow()
        (item?.menu?.item(withTag: 1))?.state = p.clickThrough ? .on : .off
        (item?.menu?.item(withTag: 2))?.state = p.hideFromCapture ? .on : .off
    }

    func place() {
        let p = m.prefs, w = CGFloat(p.width), h = CGFloat(p.height), pad: CGFloat = 12
        guard let s = win.screen ?? NSScreen.main else { return }
        let f = s.frame, v = s.visibleFrame
        let o: NSPoint
        switch p.spot {
        case .camera: o = NSPoint(x: f.midX - w / 2, y: f.maxY - s.safeAreaInsets.top - h)   // just below the notch / camera
        case .top: o = NSPoint(x: v.midX - w / 2, y: v.maxY - h - pad)
        case .center: o = NSPoint(x: v.midX - w / 2, y: v.midY - h / 2)
        case .bottom: o = NSPoint(x: v.midX - w / 2, y: v.minY + pad)
        case .left: o = NSPoint(x: v.minX + pad, y: v.midY - h / 2)
        case .right: o = NSPoint(x: v.maxX - w - pad, y: v.midY - h / 2)
        case .custom: o = NSPoint(x: win.frame.minX, y: win.frame.maxY - h)                 // keep the top-left corner
        }
        win.setFrame(NSRect(x: o.x, y: o.y, width: w, height: h), display: true)
    }

    // Moves by the screen-space mouse delta, so the window moving under the cursor can't cause jitter.
    var dragStart: (mouse: NSPoint, origin: NSPoint)?
    func drag(ended: Bool) {
        let mouse = NSEvent.mouseLocation
        if ended { if dragStart != nil { m.prefs.spot = .custom }; dragStart = nil; return }
        let s = dragStart ?? (mouse, win.frame.origin)
        dragStart = s
        win.setFrameOrigin(NSPoint(x: s.origin.x + mouse.x - s.mouse.x, y: s.origin.y + mouse.y - s.mouse.y))
    }

    // windowWillMove fires only for user drags, so a drag switches to "custom" without fighting the presets.
    func windowWillMove(_ n: Notification) { if n.object as? NSWindow === win { m.prefs.spot = .custom } }
    func windowDidEndLiveResize(_ n: Notification) {
        guard n.object as? NSWindow === win else { return }
        m.prefs.width = win.frame.width; m.prefs.height = win.frame.height
    }

    @objc func showSettings() {
        if settings == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Prompter Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(m: m))
            w.center()
            settings = w
            apply(m.prefs)
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
    @objc func togglePlay() { m.toggle() }
    @objc func restart() { m.restart() }
    @objc func toggleVoice() { m.toggleVoice() }
    @objc func openScript() { m.openPanel() }
    @objc func toggleShown() { win.isVisible ? win.orderOut(nil) : win.orderFrontRegardless() }
    @objc func toggleClickThrough() { m.prefs.clickThrough.toggle() }
    @objc func toggleHidden() { m.prefs.hideFromCapture.toggle() }

    func setUpMenus() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "Prompter")
        let menu = NSMenu()
        func add(_ t: String, _ a: Selector, _ k: String = "", tag: Int = 0) {
            let i = menu.addItem(withTitle: t, action: a, keyEquivalent: k); i.target = self; i.tag = tag
        }
        add("Play / Pause   ⌃⌥Space", #selector(togglePlay))
        add("Voice Follow   ⌃⌥V", #selector(toggleVoice), tag: 3)
        add("Restart   ⌃⌥R", #selector(restart))
        add("Show / Hide Prompter   ⌃⌥H", #selector(toggleShown))
        menu.addItem(.separator())
        add("Hide from Screen Recording", #selector(toggleHidden), tag: 2)
        add("Click-through   ⌃⌥C", #selector(toggleClickThrough), tag: 1)
        menu.addItem(.separator())
        add("Open Script…", #selector(openScript))
        add("Settings…", #selector(showSettings))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Prompter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        apply(m.prefs)

        // Hidden main menu: gives ⌘C/⌘V/⌘Z in the script editor, ⌘, ⌘W ⌘Q.
        let main = NSMenu(), appItem = NSMenuItem(), editItem = NSMenuItem()
        main.addItem(appItem); main.addItem(editItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    // Carbon hot keys: system-wide, and they need no Accessibility permission.
    func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            hotKeyActions[id.id]?()
            return noErr
        }, 1, &spec, nil, nil)
        let keys: [(Int, () -> Void)] = [
            (kVK_Space, { [m] in m.toggle() }), (kVK_UpArrow, { [m] in m.faster() }),
            (kVK_DownArrow, { [m] in m.slower() }), (kVK_ANSI_R, { [m] in m.restart() }),
            (kVK_ANSI_H, { [weak self] in self?.toggleShown() }), (kVK_ANSI_V, { [m] in m.toggleVoice() }), (kVK_ANSI_C, { [m] in m.prefs.clickThrough.toggle() }),
        ]
        for (i, (code, action)) in keys.enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey),
                                EventHotKeyID(signature: OSType(0x5052_4d54), id: UInt32(i)),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeyActions[UInt32(i)] = action
        }
    }
}

// `./prompter --selftest`: checks the speech-to-script matcher.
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
    print("selftest ok"); exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
