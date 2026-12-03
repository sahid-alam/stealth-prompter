import Foundation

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

func stripMarkdown(_ raw: String) -> String {
    raw.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
        var l = String(line)
        while l.hasPrefix("#") { l.removeFirst() }
        return l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }.joined(separator: "\n")
}

/// Exponential approach to `t`: within 5% of it after 3·tau (0.3 s by default).
func smooth(_ v: Double, toward t: Double, dt: Double, tau: Double = 0.1) -> Double { t + (v - t) * exp(-dt / tau) }
