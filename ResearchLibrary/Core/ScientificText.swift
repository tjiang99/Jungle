import AppKit
import PDFKit

enum ScientificText {
    static let supers = "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾"
    static let subs = "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"
    private static let up = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()", supers))
    private static let down = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()aehijklmnoprstuvx", subs))

    static func script(_ text: String, raised: Bool) -> String {
        let symbols = text.compactMap { (raised ? up : down)[$0 == "−" ? "-" : $0] }
        return symbols.count == text.count ? String(symbols) : (raised ? "^{" : "_{") + text + "}"
    }

    static func restoringScripts(_ a: NSAttributedString, selection: PDFSelection, page: PDFPage, size: CGFloat) -> String {
        guard a.length <= 270, selection.numberOfTextRanges(on: page) == 1 else { return a.string }
        let raw = a.string as NSString
        var small: [NSRange] = []
        a.enumerateAttribute(.font, in: NSRange(location: 0, length: a.length)) { value, range, _ in
            guard let f = value as? NSFont, f.pointSize < size * 0.85 else { return }
            let text = raw.substring(with: range).trimmingCharacters(in: .whitespaces)
            if (1...4).contains(text.count) && text.allSatisfy({ $0.isLetter || $0.isNumber || "+−-±∓=".contains($0) }) { small.append(range) }
        }
        guard !small.isEmpty else { return a.string }
        let rect = selection.bounds(for: page), hint = selection.range(at: 0, on: page).location
        guard hint != NSNotFound else { return a.string }
        // PDFKit's selection ranges include synthetic separators. Its glyph bounds can use
        // a different index after line breaks. Anchor the first glyph to the selection box.
        let start = max(0, hint - 160), end = min(page.numberOfCharacters, hint + 161)
        guard start < end else { return a.string }
        var nearest = hint, distance = CGFloat.infinity
        for i in start..<end {
            let box = page.characterBounds(at: i)
            guard box.height > 2, box.width < size * 2, abs(box.midY - rect.midY) < rect.height * 0.48 else { continue }
            let d = abs(box.minX - rect.minX) + abs(box.midY - rect.midY) * 0.2
            if d < distance { nearest = i; distance = d }
        }
        guard distance < size, nearest + a.length <= page.numberOfCharacters else { return a.string }
        let baseline = (0..<a.length).compactMap { i -> CGFloat? in
            guard !small.contains(where: { NSLocationInRange(i, $0) }) else { return nil }
            let box = page.characterBounds(at: nearest + i)
            return box.height > size * 0.25 && abs(box.midY - rect.midY) < size ? box.minY : nil
        }.sorted()
        guard !baseline.isEmpty else { return a.string }
        let mid = baseline[baseline.count / 2]
        let result = NSMutableString(string: a.string)
        for r in small.reversed() {
            let text = raw.substring(with: r)
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let box = page.characterBounds(at: nearest + r.location)
            let delta = box.minY - mid
            guard abs(delta) > size * 0.11 else { continue }
            let script = script(trimmed, raised: delta > 0)
            result.replaceCharacters(in: r, with: text.replacingOccurrences(of: trimmed, with: script))
        }
        return result as String
    }
    static func normalizedSpacing(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s*([→⇌↔])\\s*", with: " $1 ", options: .regularExpression)
            .replacingOccurrences(of: "([" + supers + "]+)([" + subs + "]+)", with: "$2$1", options: .regularExpression)
    }
}
