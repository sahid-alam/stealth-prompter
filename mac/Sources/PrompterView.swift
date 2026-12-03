import AppKit
import SwiftUI
import QuartzCore

/// Shared by the on-screen "?" cheat-sheet and the Settings list.
let focusedKeys = [("Space", "Play / pause"), ("↑ / ↓", "Speed"), ("← / →", "Jump back / forward"),
                   ("+ / −", "Text size"), ("[ / ]", "Background opacity"), ("M", "Mirror"),
                   ("R", "Restart"), ("Esc", "Pause"), ("?", "Show / hide this help"),
                   ("Scroll", "Scrub through script"), ("⌘Q", "Quit")]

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

/// The only views that observe the per-frame scroll position. Values come in as plain parameters
/// (not the model) so SwiftUI re-runs `body` whenever the script or prefs change.
struct ScrollingScript: View {
    @ObservedObject var scroll: ScrollState
    let text: String, p: Prefs, h: CGFloat
    let current: Range<String.Index>?
    var body: some View {
        ScriptText(text: text, p: p, current: current)
            .animation(motion(.easeOut(duration: 0.2)), value: current)
            .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
            .padding(.horizontal, p.margin)
            .offset(y: h * p.guideAt - scroll.offset)
    }
}

struct ProgressBar: View {
    @ObservedObject var scroll: ScrollState
    let total: CGFloat, color: Color
    var body: some View {
        GeometryReader { g in
            Capsule().fill(color).frame(width: g.size.width * min(1, scroll.offset / total), height: 3)
        }
        .frame(height: 3)
    }
}

struct PrompterView: View {
    @ObservedObject var m: Prompter
    @State private var hover = false
    @State private var dropping = false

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
                ScrollingScript(scroll: m.scroll, text: m.script, p: p, h: h,
                                current: m.listening && m.said < m.words.count ? m.words[m.said].range : nil)
            }
            .frame(width: geo.size.width, height: h, alignment: .top)
            .clipped()
            .mask(fadeMask(p.fade))
            .scaleEffect(x: p.mirrorH ? -1 : 1, y: p.mirrorV ? -1 : 1)
            .animation(motion(.easeInOut(duration: 0.4)), value: (p.mirrorH ? 1 : 0) + (p.mirrorV ? 2 : 0))
            .overlay(alignment: .bottom) { ProgressBar(scroll: m.scroll, total: m.textHeight, color: p.textColor.color.opacity(0.45)) }
            .overlay {
                ZStack {
                    if m.count > 0 { countdown }
                    if m.showHelp { help }
                }
                .animation(motion(), value: m.count)
                .animation(motion(), value: m.showHelp)
            }
            .overlay(alignment: .topTrailing) { if m.listening { listeningBadge } }
            .overlay(alignment: .top) { if let n = m.voiceNote { note(n) } }
            .overlay(alignment: .bottom) { if hover { controls } }
        }
        .overlay(alignment: .top) {
            if hover {
                Capsule().fill(.white.opacity(0.35)).frame(width: 40, height: 5).padding(.top, 7)
                    .help("Drag to move").accessibilityHidden(true).transition(.opacity)
            }
        }
        .background(shape.fill(p.background.color))
        .overlay { if dropping { shape.strokeBorder(Color.accentColor, lineWidth: 3) } }
        .clipShape(shape)
        // Drag anywhere to move the window (the buttons still get their clicks first).
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3).onChanged { _ in m.moveWindow(false) }.onEnded { _ in m.moveWindow(true) })
        .onDrop(of: [.fileURL], isTargeted: $dropping, perform: drop)
        .onPreferenceChange(HeightKey.self) { v in MainActor.assumeIsolated { if m.textHeight != max(1, v) { m.textHeight = max(1, v) } } }
        .onHover { h in withAnimation(motion(.easeOut(duration: 0.18))) { hover = h } }
    }

    /// Drop a .md / .txt file onto the window to load it.
    func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) else { return false }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            DispatchQueue.main.async {
                guard let url else { return }
                if ["md", "markdown", "txt", "text"].contains(url.pathExtension.lowercased()) { m.open(url) }
                else { m.voiceNote = "Drop a .md or .txt file." }
            }
        }
        return true
    }

    func fadeMask(_ on: Bool) -> LinearGradient {
        LinearGradient(stops: on ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                    .init(color: .black, location: 0.8), .init(color: .clear, location: 1)]
                                 : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    var countdown: some View {
        Text("\(m.count)")
            .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .foregroundStyle(m.prefs.textColor.color)
            .frame(width: 120, height: 120)
            .background(.black.opacity(0.45), in: Circle())
            .transition(.scale.combined(with: .opacity))
            .accessibilityLabel("Starting in \(m.count)")
    }

    var help: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 8) {
            ForEach(focusedKeys, id: \.0) { k, v in
                HStack(spacing: 6) {
                    Text(k).font(.system(size: 12, weight: .semibold)).monospaced()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                    Text(v).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(16)
        // Near-solid backing: a material alone lets the script bleed through in this transparent window.
        .background(Color(white: 0.09).opacity(0.96), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .padding(14)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .allowsHitTesting(false)   // the window stays draggable underneath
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
            button("backward.end.fill", "Restart", "Restart (r)") { m.restart() }
            button("tortoise.fill", "Slower", "Slower (↓)") { m.slower() }
            button(m.playing ? "pause.fill" : "play.fill", m.playing ? "Pause" : "Play", "Play / pause (space)", big: true) { m.toggle() }
            button("hare.fill", "Faster", "Faster (↑)") { m.faster() }
            button(m.listening ? "mic.fill" : "mic", m.listening ? "Stop voice follow" : "Start voice follow",
                   m.listening ? "Stop voice follow (⌃⌥V)" : "Voice follow: scroll as I speak (⌃⌥V)") {
                m.toggleVoice()
            }
            .foregroundStyle(m.listening ? .red : .white)
            Text(String(format: "%.2f×", m.prefs.speed))
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 44)
                .accessibilityLabel("Speed \(String(format: "%.2f", m.prefs.speed)) times")
            Divider().frame(height: 18).padding(.horizontal, 4)
            button("arrow.left.and.right.righttriangle.left.righttriangle.right", "Mirror", "Mirror (m)") {
                m.prefs.mirrorH.toggle()
            }
            button(m.prefs.hideFromCapture ? "eye.slash.fill" : "eye.fill",
                   m.prefs.hideFromCapture ? "Hidden from screen capture. Show" : "Visible to screen capture. Hide",
                   m.prefs.hideFromCapture ? "Hidden from screen capture" : "Visible to screen capture") {
                m.prefs.hideFromCapture.toggle()
            }
            button("questionmark.circle", "Keyboard shortcuts", "Keyboard shortcuts (?)") { m.showHelp.toggle() }
            button("gearshape.fill", "Settings", "Settings (⌘,)") { m.openSettings() }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color(white: 0.12).opacity(0.94), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 14)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    func button(_ icon: String, _ label: String, _ help: String, big: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: big ? 17 : 13, weight: .semibold))
                .frame(width: big ? 36 : 28, height: big ? 36 : 28)
                .background(big ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.clear), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.white).help(help).accessibilityLabel(label)
    }
}

final class PromptHost: NSHostingView<PrompterView> {
    private var link: CADisplayLink?
    private var lastStamp: CFTimeInterval = 0

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }   // drag/click works without focusing first

    // Scrolling is driven by the display, with real frame timestamps. The link pauses itself when nothing moves.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        rootView.m.wake = { [weak self] in self?.lastStamp = 0; self?.link?.isPaused = false }
    }
    @objc private func frame(_ l: CADisplayLink) {
        let dt = lastStamp == 0 ? 0 : min(l.timestamp - lastStamp, 0.1)   // clamp: first frame / stalls
        lastStamp = l.timestamp
        let m = rootView.m
        m.tick(dt)
        if m.idle { l.isPaused = true }
    }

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
        case 53: if m.showHelp { m.showHelp = false } else { m.pause() }   // esc: pause only, never quit
        default:
            switch e.charactersIgnoringModifiers ?? "" {
            case "+", "=": m.prefs.size = min(140, m.prefs.size + 2)
            case "-": m.prefs.size = max(14, m.prefs.size - 2)
            case "]": m.prefs.background.a = min(1, m.prefs.background.a + 0.1)
            case "[": m.prefs.background.a = max(0, m.prefs.background.a - 0.1)
            case "m": m.prefs.mirrorH.toggle()
            case "r": m.restart()
            case "?", "/": m.showHelp.toggle()
            default: super.keyDown(with: e)
            }
        }
    }
}
