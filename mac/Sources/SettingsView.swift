import AppKit
import SwiftUI
import ServiceManagement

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
                Image(systemName: "text.alignleft").tag(0).accessibilityLabel("Align left")
                Image(systemName: "text.aligncenter").tag(1).accessibilityLabel("Align center")
                Image(systemName: "text.alignright").tag(2).accessibilityLabel("Align right")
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
            LaunchAtLogin()
        } header: { Text("Behavior") } footer: {
            Text("Hiding asks macOS to exclude Stealth Prompter's windows from capture. Some recorders on macOS 15+ ignore it, so do a 5-second test recording with yours first. Click-through: use ⌃⌥C or the menu bar icon to turn it off.")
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
            Text("Highlights each word as you say it and scrolls to keep your place. Speech is recognised on this Mac when your language supports it. Stealth Prompter reads the mic as a shared listener, the same way your recorder does, so it doesn't change what gets recorded.")
                .foregroundStyle(.secondary)
        }
        Section("Global hotkeys (work in any app)") {
            ForEach([("⌃⌥ Space", "Play / pause"), ("⌃⌥ V", "Voice follow on / off"), ("⌃⌥ ↑ / ↓", "Faster / slower"), ("⌃⌥ R", "Restart"),
                     ("⌃⌥ H", "Show / hide prompter"), ("⌃⌥ C", "Toggle click-through")], id: \.0) { k, v in
                LabeledContent(v) { Text(k).monospaced() }
            }
        }
        Section("When the prompter is focused") {
            ForEach(focusedKeys, id: \.0) { k, v in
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
                        .accessibilityLabel("Color preset \(i + 1)").accessibilityAddTraits(.isButton)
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

/// Only meaningful inside the .app: SMAppService registers the bundle it is running from.
struct LaunchAtLogin: View {
    @State private var on = SMAppService.mainApp.status == .enabled
    @State private var error: String?
    var body: some View {
        Toggle("Launch at login", isOn: Binding(get: { on }, set: set))
            .disabled(!Bundle.main.bundlePath.hasSuffix(".app"))
        if let error { Text(error).foregroundStyle(.orange) }
    }
    func set(_ v: Bool) {
        do {
            if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = SMAppService.mainApp.status == .requiresApproval ? "Approve Stealth Prompter in System Settings → General → Login Items." : nil
        } catch let e {
            error = "Couldn't change the login item: \(e.localizedDescription)"
        }
        on = SMAppService.mainApp.status == .enabled
    }
}
