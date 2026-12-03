import AppKit
import SwiftUI
import Carbon.HIToolbox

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
        win.setFrameAutosaveName("StealthPrompter")
        win.delegate = self
        m.openSettings = { [weak self] in self?.showSettings() }
        m.moveWindow = { [weak self] ended in self?.drag(ended: ended) }
        m.onPrefs = { [weak self] old in self?.apply(old) }
        m.onState = { [weak self] in self?.updateIcon() }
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
        if old == nil || old!.spot != p.spot || old!.width != p.width || old!.height != p.height {
            // Only a preset change glides; sliders and first launch jump.
            place(animated: old != nil && old!.spot != p.spot && p.spot != .custom && !reduceMotion)
        }
        win.invalidateShadow()
        (item?.menu?.item(withTag: 1))?.state = p.clickThrough ? .on : .off
        (item?.menu?.item(withTag: 2))?.state = p.hideFromCapture ? .on : .off
    }

    func place(animated: Bool = false) {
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
        let r = NSRect(x: o.x, y: o.y, width: w, height: h)
        if animated {
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.3; c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                win.animator().setFrame(r, display: true)
            }
        } else {
            win.setFrame(r, display: true)
        }
    }

    // Moves by the screen-space mouse delta, so the window moving under the cursor can't cause jitter.
    // This is the only path that switches the position to "custom"; programmatic moves (presets) never do.
    var dragStart: (mouse: NSPoint, origin: NSPoint)?
    func drag(ended: Bool) {
        let mouse = NSEvent.mouseLocation
        if ended { if dragStart != nil { m.prefs.spot = .custom }; dragStart = nil; return }
        let s = dragStart ?? (mouse, win.frame.origin)
        dragStart = s
        win.setFrameOrigin(NSPoint(x: s.origin.x + mouse.x - s.mouse.x, y: s.origin.y + mouse.y - s.mouse.y))
    }

    func windowDidEndLiveResize(_ n: Notification) {
        guard n.object as? NSWindow === win else { return }
        m.prefs.width = win.frame.width; m.prefs.height = win.frame.height
    }

    @objc func showSettings() {
        if settings == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Stealth Prompter Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(m: m))
            w.center()
            settings = w
            apply(m.prefs)
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)   // name, version and icon come from Info.plist
    }
    @objc func togglePlay() { m.toggle() }
    @objc func restart() { m.restart() }
    @objc func toggleVoice() { m.toggleVoice() }
    @objc func openScript() { m.openPanel() }
    @objc func toggleShown() { win.isVisible ? win.orderOut(nil) : win.orderFrontRegardless() }
    @objc func toggleClickThrough() { m.prefs.clickThrough.toggle() }
    @objc func toggleHidden() { m.prefs.hideFromCapture.toggle() }

    func updateIcon() {
        let (symbol, state) = m.listening ? ("mic.fill", "listening") : m.playing ? ("play.rectangle.fill", "playing") : ("text.viewfinder", "idle")
        item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Stealth Prompter, \(state)")
    }

    func setUpMenus() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateIcon()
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
        add("About Stealth Prompter", #selector(showAbout))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Stealth Prompter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        apply(m.prefs)

        // Hidden main menu: gives ⌘C/⌘V/⌘Z in the script editor, ⌘, ⌘W ⌘Q.
        let main = NSMenu(), appItem = NSMenuItem(), editItem = NSMenuItem()
        main.addItem(appItem); main.addItem(editItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Stealth Prompter", action: #selector(showAbout), keyEquivalent: "").target = self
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
