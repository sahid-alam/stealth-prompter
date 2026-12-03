import AppKit
import SwiftUI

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

    /// True when text laid out with `o` would wrap exactly like text laid out with `self`.
    func sameLayout(as o: Prefs) -> Bool {
        font == o.font && weight == o.weight && size == o.size && lineSpacing == o.lineSpacing
            && width == o.width && margin == o.margin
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
