import AppKit
import Foundation
import PDFKit

enum ScientificText {
    static let supers = "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾"
    static let subs = "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"
    private static let up = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()", supers))
    private static let down = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()aehijklmnoprstuvx", subs))
    private static let upToPlain = Dictionary(uniqueKeysWithValues: zip(supers, "0123456789+-=()"))
    private static let downToPlain = Dictionary(uniqueKeysWithValues: zip(subs, "0123456789+-=()aehijklmnoprstuvx"))

    static let texToUnicodeSymbols: [String: String] = [
        // Uppercase Greek
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Lowercase Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ",
        "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Arrows & Operators
        "to": "→", "rightarrow": "→", "longrightarrow": "→", "leftarrow": "←",
        "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "mapsto": "↦", "rightleftharpoons": "⇌",
        "pm": "±", "mp": "∓", "times": "×", "cdot": "·", "ast": "∗", "star": "⋆",
        "circ": "∘", "bullet": "•", "div": "÷",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "sim": "∼", "simeq": "≃", "equiv": "≡", "propto": "∝",
        "ll": "≪", "gg": "≫", "infty": "∞", "partial": "∂", "nabla": "∇",
        "ell": "ℓ", "hbar": "ℏ", "prime": "′", "dagger": "†", "ddagger": "‡",
        "degree": "°", "angstrom": "Å", "AA": "Å", "Re": "ℜ", "Im": "ℑ",
        "langle": "⟨", "rangle": "⟩", "vert": "|", "Vert": "‖", "mid": "|",
        "sum": "∑", "prod": "∏", "int": "∫", "oplus": "⊕", "otimes": "⊗",
        "subset": "⊂", "supset": "⊃", "in": "∈", "notin": "∉", "forall": "∀", "exists": "∃",
        // Spacing
        ",": "\u{2009}", ";": " ", ":": " ", "!": "", " ": " ", "quad": " ", "qquad": "  ", "enspace": " ", "thinspace": "\u{2009}"
    ]

    static let unicodeToTexCommand: [Character: String] = [
        "Γ": "\\Gamma", "Δ": "\\Delta", "Θ": "\\Theta", "Λ": "\\Lambda", "Ξ": "\\Xi",
        "Π": "\\Pi", "Σ": "\\Sigma", "Υ": "\\Upsilon", "Φ": "\\Phi", "Ψ": "\\Psi", "Ω": "\\Omega",
        "α": "\\alpha", "β": "\\beta", "γ": "\\gamma", "δ": "\\delta", "ε": "\\epsilon",
        "ζ": "\\zeta", "η": "\\eta", "θ": "\\theta", "ϑ": "\\vartheta", "ι": "\\iota", "κ": "\\kappa",
        "λ": "\\lambda", "μ": "\\mu", "ν": "\\nu", "ξ": "\\xi", "π": "\\pi",
        "ρ": "\\rho", "σ": "\\sigma", "ς": "\\varsigma", "τ": "\\tau", "υ": "\\upsilon",
        "φ": "\\phi", "ϕ": "\\phi", "χ": "\\chi", "ψ": "\\psi", "ω": "\\omega",
        "→": "\\to", "←": "\\leftarrow", "↔": "\\leftrightarrow", "⇌": "\\rightleftharpoons",
        "±": "\\pm", "∓": "\\mp", "×": "\\times", "·": "\\cdot", "∗": "\\ast",
        "≤": "\\leq", "≥": "\\geq", "≠": "\\neq", "≈": "\\approx", "∼": "\\sim",
        "≃": "\\simeq", "≡": "\\equiv", "∝": "\\propto", "∞": "\\infty",
        "∂": "\\partial", "ℓ": "\\ell", "ℏ": "\\hbar", "′": "\\prime", "†": "\\dagger",
        "−": "-", "ℬ": "\\mathcal{B}", "ℒ": "\\mathcal{L}", "ℋ": "\\mathcal{H}", "ℳ": "\\mathcal{M}", "𝒪": "\\mathcal{O}"
    ]

    private static let calligraphicMap: [Character: Character] = [
        "A": "𝒜", "B": "ℬ", "C": "𝒞", "D": "𝒟", "E": "ℰ", "F": "ℱ", "G": "𝒢", "H": "ℋ",
        "I": "ℐ", "J": "𝒥", "K": "𝒦", "L": "ℒ", "M": "ℳ", "N": "𝒩", "O": "𝒪", "P": "𝒫",
        "Q": "𝒬", "R": "ℛ", "S": "𝒮", "T": "𝒯", "U": "𝒰", "V": "𝒱", "W": "𝒲", "X": "𝒳", "Y": "𝒴", "Z": "𝒵"
    ]

    // MARK: - Basic Scientific Classification & Validation

    static func script(_ text: String, raised: Bool) -> String {
        let symbols = text.compactMap { (raised ? up : down)[$0 == "−" ? "-" : $0] }
        return symbols.count == text.count ? String(symbols) : (raised ? "^{" : "_{") + text + "}"
    }

    static func hasCorruptedGlyphs(_ text: String) -> Bool {
        text.contains("\u{FFFD}") || text.unicodeScalars.contains { $0.properties.generalCategory == .privateUse }
    }

    static func hasMathMarkup(_ text: String) -> Bool {
        if text.contains("$") || text.contains("\\(") || text.contains("\\[") { return true }
        return text.range(of: #"(?:[\^_]\{[^{}]+\}|\\(?:Lambda|eta|pi|psi|mu|tau|nu|gamma|beta|alpha|to|bar|overline|mathcal|sqrt|frac|pm|mp)\b)"#, options: .regularExpression) != nil
    }

    /// Detects degraded plain-ASCII formula titles often stored in PDF document info attributes
    /// (e.g. "First observation of the decay Lb -> etac(1S) p K-").
    static func isDegradedASCIIFormula(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !hasMathMarkup(s) else { return false }
        let hasUnicodeMath = s.unicodeScalars.contains { (0x0370...0x03FF).contains($0.value) || $0.value == 0x2192 || $0.value == 0x21CC }
        guard !hasUnicodeMath else { return false }
        if s.range(of: #"\s(?:-->|->)\s"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"\b(?:Lb|Bs|Bd|Bu|Bc|etac|jpsi|chic)\b.*(?:\->|\([0-9][A-Z]\)|[pK]\-|[pK]\+)"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// Checks inline TeX balance and environments; returns nil when valid or a clear diagnostic string when invalid.
    static func validateTeX(_ text: String) -> String? {
        let chars = Array(text)
        var i = 0
        var inDollar = false
        var inDoubleDollar = false
        var inParen = false
        var inBracket = false
        var braceDepth = 0
        var environments: [String] = []

        while i < chars.count {
            let c = chars[i]
            if c == "\\" {
                if i + 1 < chars.count {
                    let next = chars[i + 1]
                    if next == "(" {
                        if inParen { return "Nested \\( math opener without closing \\)." }
                        inParen = true; i += 2; continue
                    }
                    if next == ")" {
                        if !inParen { return "Closing \\) without a matching \\(." }
                        inParen = false; i += 2; continue
                    }
                    if next == "[" {
                        if inBracket { return "Nested \\[ display opener without closing \\]." }
                        inBracket = true; i += 2; continue
                    }
                    if next == "]" {
                        if !inBracket { return "Closing \\] without a matching \\[." }
                        inBracket = false; i += 2; continue
                    }
                    if next == "$" || next == "{" || next == "}" || next == "\\" {
                        i += 2; continue
                    }
                    // Check \begin{env} and \end{env}
                    let rest = String(chars[i...])
                    if rest.hasPrefix("\\begin{"), let close = rest.dropFirst(7).firstIndex(of: "}") {
                        let env = String(rest[rest.index(rest.startIndex, offsetBy: 7)..<close])
                        environments.append(env)
                        i += 7 + env.count + 1
                        continue
                    }
                    if rest.hasPrefix("\\end{"), let close = rest.dropFirst(5).firstIndex(of: "}") {
                        let env = String(rest[rest.index(rest.startIndex, offsetBy: 5)..<close])
                        guard let last = environments.popLast(), last == env else {
                            return "Mismatched \\end{\(env)} environment."
                        }
                        i += 5 + env.count + 1
                        continue
                    }
                }
                i += 1
                continue
            }
            if c == "$" {
                if !inDollar && i + 1 < chars.count && chars[i + 1] == "$" {
                    inDoubleDollar.toggle(); i += 2; continue
                }
                if !inDoubleDollar {
                    inDollar.toggle(); i += 1; continue
                }
            }
            if c == "{" { braceDepth += 1 }
            else if c == "}" {
                braceDepth -= 1
                if braceDepth < 0 { return "Unmatched closing brace “}”." }
            }
            i += 1
        }
        if inDollar { return "Unclosed inline math delimiter “$”." }
        if inDoubleDollar { return "Unclosed display math delimiter “$$”." }
        if inParen { return "Unclosed inline math delimiter “\\(”." }
        if inBracket { return "Unclosed display math delimiter “\\[”." }
        if braceDepth > 0 { return "Unclosed brace “{” (\(braceDepth) remaining)." }
        if let openEnv = environments.last { return "Unclosed LaTeX environment \\begin{\(openEnv)}." }
        return nil
    }

    static func normalizedSpacing(_ text: String) -> String {
        var s = text
            .replacingOccurrences(of: #"\s*([→⇌↔])\s*"#, with: " $1 ", options: .regularExpression)
        // Consistently order simultaneous superscript then subscript (e.g. Λ⁰_{b} -> Λ_{b}⁰, X⁰ₛ -> Xₛ⁰, Λ^{0}_{b} -> Λ_{b}^{0})
        let supUnit = #"(?:["# + supers + #"]+|\^\{[^{}]+\})"#
        let subUnit = #"(?:["# + subs + #"]+|_\{[^{}]+\})"#
        s = s.replacingOccurrences(of: "(" + supUnit + ")(" + subUnit + ")", with: "$2$1", options: .regularExpression)
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Exact PDFKit Glyph Geometry Mapper & Script Restoration

    /// Maps UTF-16 character offsets in `page.string` to exact visual glyph bounding boxes
    /// without suffering from PDFKit's newline-induced `characterBounds(at:)` index drift.
    struct PageGlyphMap {
        let page: PDFPage
        private let pageString: NSString
        private let newlinePrefix: [Int]
        private let glyphCount: Int

        init(page: PDFPage) {
            self.page = page
            let raw = (page.string ?? "") as NSString
            self.pageString = raw
            let limit = min(raw.length, 4096)
            var prefix = [Int](repeating: 0, count: limit + 1)
            var count = 0
            for i in 0..<limit {
                let code = raw.character(at: i)
                if code == 0x0A || code == 0x0D { count += 1 }
                prefix[i + 1] = count
            }
            self.newlinePrefix = prefix
            self.glyphCount = page.numberOfCharacters
        }

        func glyphBox(atPageOffset k: Int, lineRect: CGRect, fontSize: CGFloat) -> CGRect? {
            guard k >= 0, k < pageString.length, glyphCount > 0 else { return nil }
            let code = pageString.character(at: k)
            if code == 0x0A || code == 0x0D { return nil }
            // Exact horizontal position from single-character PDFSelection when available
            let subRect = page.selection(for: NSRange(location: k, length: 1))?.bounds(for: page)
            let expectedIndex: Int
            if k < newlinePrefix.count {
                expectedIndex = max(0, min(glyphCount - 1, k - newlinePrefix[k]))
            } else {
                expectedIndex = max(0, min(glyphCount - 1, k - (newlinePrefix.last ?? 0)))
            }

            func validBox(_ idx: Int) -> CGRect? {
                guard idx >= 0, idx < glyphCount else { return nil }
                let b = page.characterBounds(at: idx)
                guard b.width > 0.2, b.height > 0.4 else { return nil }
                guard abs(b.midY - lineRect.midY) < max(lineRect.height, fontSize * 1.8) else { return nil }
                return b
            }

            if let subRect, subRect.width > 0.1 {
                if let direct = validBox(expectedIndex),
                   abs(direct.minX - subRect.minX) < max(4, fontSize * 0.45),
                   abs(direct.maxX - subRect.maxX) < max(5, fontSize * 0.65) {
                    return direct
                }
                // Bounded local search around expectedIndex for any synthetic whitespace offset
                var bestBox: CGRect?
                var bestDist = CGFloat.infinity
                let lo = max(0, expectedIndex - 14), hi = min(glyphCount - 1, expectedIndex + 14)
                for idx in lo...hi {
                    guard let b = validBox(idx) else { continue }
                    let dx = abs(b.minX - subRect.minX) + abs(b.maxX - subRect.maxX)
                    if dx < bestDist { bestDist = dx; bestBox = b }
                }
                if let bestBox, bestDist < max(8, fontSize * 0.85) { return bestBox }
            }
            return validBox(expectedIndex)
        }
    }

    struct ScriptFragment {
        let attributed: NSAttributedString
        let range: NSRange
        let rect: CGRect
    }

    /// Reconstructs superscripts and subscripts across one or more baseline-aligned PDFSelection fragments
    /// using exact glyph Y-coordinates and font sizes.
    static func restoringScripts(fragments: [ScriptFragment], page: PDFPage, mainSize: CGFloat, map: PageGlyphMap? = nil) -> String {
        guard !fragments.isEmpty else { return "" }
        let totalLength = fragments.reduce(0) { $0 + $1.attributed.length }
        guard totalLength <= 420 else {
            return fragments.map { $0.attributed.string }.joined()
        }

        let glyphMap = map ?? PageGlyphMap(page: page)
        let unionRect = fragments.dropFirst().reduce(fragments[0].rect) { $0.union($1.rect) }

        struct RunItem {
            let text: String
            let fontSize: CGFloat
            let pageOffset: Int
            let isSmallScriptCandidate: Bool
            let boxes: [CGRect]
        }

        var runs: [RunItem] = []
        var baselineMinYs: [CGFloat] = []
        var baselineMidYs: [CGFloat] = []

        for frag in fragments {
            let attr = frag.attributed
            let raw = attr.string as NSString
            let baseLoc = frag.range.location
            guard baseLoc != NSNotFound else {
                runs.append(RunItem(text: attr.string, fontSize: mainSize, pageOffset: NSNotFound, isSmallScriptCandidate: false, boxes: []))
                continue
            }
            attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length)) { value, rng, _ in
                let fontSize = (value as? NSFont)?.pointSize ?? mainSize
                let text = raw.substring(with: rng)
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                let isSmall = fontSize < mainSize * 0.88 &&
                    (1...5).contains(trimmed.count) &&
                    trimmed.allSatisfy({ $0.isLetter || $0.isNumber || "+−-±∓=∗*′'".contains($0) })
                var boxes: [CGRect] = []
                for offset in rng.location..<NSMaxRange(rng) {
                    let ch = raw.substring(with: NSRange(location: offset, length: 1))
                    if ch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                    if let b = glyphMap.glyphBox(atPageOffset: baseLoc + offset, lineRect: unionRect, fontSize: fontSize) {
                        boxes.append(b)
                        if !isSmall && fontSize >= mainSize * 0.88 && b.height > mainSize * 0.28 {
                            // Prefer uppercase/digit/non-descender letters for baseline stability
                            let hasDescender = "gjpqyημρξζχφψ()[]".contains(ch)
                            if !hasDescender {
                                baselineMinYs.append(b.minY)
                                baselineMidYs.append(b.midY)
                            }
                        }
                    }
                }
                runs.append(RunItem(text: text, fontSize: fontSize, pageOffset: baseLoc + rng.location, isSmallScriptCandidate: isSmall, boxes: boxes))
            }
        }

        // Fallback baseline if all non-small chars had descenders (e.g. a very short formula fragment)
        if baselineMinYs.isEmpty {
            for run in runs where !run.isSmallScriptCandidate {
                for b in run.boxes where b.height > mainSize * 0.25 {
                    baselineMinYs.append(b.minY)
                    baselineMidYs.append(b.midY)
                }
            }
        }
        guard !baselineMinYs.isEmpty else {
            return fragments.map { $0.attributed.string }.joined()
        }

        baselineMinYs.sort()
        baselineMidYs.sort()
        let baseMinY = baselineMinYs[baselineMinYs.count / 2]
        let baseMidY = baselineMidYs[baselineMidYs.count / 2]

        var output = ""
        for (idx, run) in runs.enumerated() {
            if !run.isSmallScriptCandidate || run.boxes.isEmpty {
                output += run.text
                continue
            }
            let trimmed = run.text.trimmingCharacters(in: .whitespaces)
            // Compute average glyph minY, midY, maxY for this small script run
            let gMinY = run.boxes.map(\.minY).reduce(0, +) / CGFloat(run.boxes.count)
            let gMidY = run.boxes.map(\.midY).reduce(0, +) / CGFloat(run.boxes.count)
            let gMaxY = run.boxes.map(\.maxY).reduce(0, +) / CGFloat(run.boxes.count)
            let gHeight = gMaxY - gMinY

            let deltaMid = gMidY - baseMidY
            let deltaMin = gMinY - baseMinY

            // Trailing single digit after a lowercase word separated by whitespace is a footnote mark, not a physics script
            if idx == runs.count - 1, trimmed.count == 1, trimmed.first?.isNumber == true,
               run.text.first?.isWhitespace == true, output.last?.isLowercase == true {
                continue
            }

            let isRaised = deltaMid > mainSize * 0.11 || (deltaMin > mainSize * 0.13 && gHeight < mainSize * 0.55)
            let isLowered = deltaMid < -mainSize * 0.11 || (deltaMin < -mainSize * 0.08 && gMaxY < baseMidY + mainSize * 0.10)

            if isRaised && !isLowered {
                let s = script(trimmed, raised: true)
                output += run.text.replacingOccurrences(of: trimmed, with: s)
            } else if isLowered && !isRaised {
                let s = script(trimmed, raised: false)
                output += run.text.replacingOccurrences(of: trimmed, with: s)
            } else if isRaised && isLowered {
                let s = script(trimmed, raised: deltaMid >= 0)
                output += run.text.replacingOccurrences(of: trimmed, with: s)
            } else {
                output += run.text
            }
        }
        return output
    }

    static func restoringScripts(_ a: NSAttributedString, selection: PDFSelection, page: PDFPage, size: CGFloat, map: PageGlyphMap? = nil) -> String {
        guard selection.numberOfTextRanges(on: page) == 1 else { return a.string }
        let frag = ScriptFragment(attributed: a, range: selection.range(at: 0, on: page), rect: selection.bounds(for: page))
        return restoringScripts(fragments: [frag], page: page, mainSize: size, map: map)
    }

    struct SelectionExtraction {
        let reconstructed: String
        let raw: String
        let hasCorruptedGlyphs: Bool
        let pageBounds: (page: PDFPage, bounds: CGRect)?
    }

    /// Reconstructs scientific notation from a user's highlighted PDFSelection ("Use Selected Text as Title…")
    /// instead of flattening superscripts/subscripts via raw `selection.string`.
    static func extractSelection(_ selection: PDFSelection, in document: PDFDocument) -> SelectionExtraction {
        let rawText = (selection.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let page = selection.pages.first else {
            return SelectionExtraction(reconstructed: rawText, raw: rawText, hasCorruptedGlyphs: hasCorruptedGlyphs(rawText), pageBounds: nil)
        }
        let selBounds = selection.bounds(for: page)
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else {
            return SelectionExtraction(reconstructed: rawText, raw: rawText, hasCorruptedGlyphs: hasCorruptedGlyphs(rawText), pageBounds: (page, selBounds))
        }
        let glyphMap = PageGlyphMap(page: page)

        // Group PDFKit selectionsByLine fragments that belong to the same visual line
        struct LineGroup {
            var fragments: [ScriptFragment]
            var rect: CGRect
            var mainSize: CGFloat
        }
        var rawFrags: [(ScriptFragment, CGFloat)] = []
        for lineSel in lines {
            guard lineSel.pages.first === page, let attr = lineSel.attributedString, attr.length > 0 else { continue }
            var sizes: [CGFloat: Int] = [:]
            attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length)) { v, r, _ in
                if let f = v as? NSFont { sizes[f.pointSize, default: 0] += r.length }
            }
            let size = sizes.max(by: { $0.value < $1.value })?.key ?? lineSel.bounds(for: page).height
            let range = lineSel.numberOfTextRanges(on: page) > 0 ? lineSel.range(at: 0, on: page) : NSRange(location: NSNotFound, length: 0)
            rawFrags.append((ScriptFragment(attributed: attr, range: range, rect: lineSel.bounds(for: page)), size))
        }
        guard !rawFrags.isEmpty else {
            return SelectionExtraction(reconstructed: rawText, raw: rawText, hasCorruptedGlyphs: hasCorruptedGlyphs(rawText), pageBounds: (page, selBounds))
        }

        // Order top-to-bottom, grouping fragments on the same visual line left-to-right
        var groups: [LineGroup] = []
        for (frag, size) in rawFrags {
            if let idx = groups.lastIndex(where: { abs($0.rect.midY - frag.rect.midY) < max($0.mainSize, size) * 0.45 }) {
                groups[idx].fragments.append(frag)
                groups[idx].rect = groups[idx].rect.union(frag.rect)
                groups[idx].mainSize = max(groups[idx].mainSize, size)
            } else {
                groups.append(LineGroup(fragments: [frag], rect: frag.rect, mainSize: size))
            }
        }
        groups.sort { $0.rect.midY > $1.rect.midY }
        let reconstructedLines = groups.map { group -> String in
            let ordered = group.fragments.sorted { lhs, rhs in
                if abs(lhs.rect.minX - rhs.rect.minX) > 2 { return lhs.rect.minX < rhs.rect.minX }
                return lhs.range.location < rhs.range.location
            }
            return restoringScripts(fragments: ordered, page: page, mainSize: group.mainSize, map: glyphMap)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }

        let joined = normalizedSpacing(reconstructedLines.joined(separator: " "))
        return SelectionExtraction(
            reconstructed: joined.isEmpty ? rawText : joined,
            raw: rawText,
            hasCorruptedGlyphs: hasCorruptedGlyphs(rawText) || hasCorruptedGlyphs(joined),
            pageBounds: (page, selBounds)
        )
    }

    // MARK: - MathML / JATS / HTML to Canonical Inline TeX Conversion

    /// Converts provider titles and abstracts containing MathML (`<mml:math>` / `<math>`), JATS,
    /// or HTML (`<sub>`/`<sup>`/`<i>`) into clean canonical inline TeX (`$...$`) while leaving
    /// existing LaTeX expressions and mathematical inequalities (`<`, `>`) untouched.
    static func markupToTeX(_ raw: String, preserveParagraphs: Bool = false) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")

        // Fast path: if no real XML/HTML/MathML tags or HTML entities exist, preserve raw LaTeX/text directly!
        let hasTags = s.range(of: #"<(?:mml:|jats:|/?(?:math|sub|sup|i|em|italic|b|strong|p|sec|title|scp|span|div|br|inf|monospace|roman|styled-content)\b)"#, options: [.regularExpression, .caseInsensitive]) != nil
        let hasEntities = s.contains("&") && s.range(of: #"&(?:#\d+|#x[0-9a-fA-F]+|[a-zA-Z]{2,10});"#, options: .regularExpression) != nil
        if !hasTags && !hasEntities {
            return collapseWhitespace(s, preserveParagraphs: preserveParagraphs)
        }

        // 1. Convert <mml:math ...>...</mml:math> and <math ...>...</math> blocks into canonical inline TeX $...$
        if let mathRegex = try? NSRegularExpression(pattern: #"<((?:mml:)?)math\b[^>]*>.*?</\1math>"#, options: [.dotMatchesLineSeparators, .caseInsensitive]) {
            let matches = mathRegex.matches(in: s, range: NSRange(s.startIndex..., in: s))
            for m in matches.reversed() {
                guard let range = Range(m.range, in: s) else { continue }
                let xmlSnippet = String(s[range])
                if let tex = convertMathMLToTeX(xmlSnippet), !tex.isEmpty {
                    s.replaceSubrange(range, with: "$" + tex + "$")
                }
            }
        }

        // 2. Strip optional leading JATS <jats:title>Abstract</jats:title>
        s = s.replacingOccurrences(of: #"(?is)<(?:jats:)?title>\s*abstract\s*</(?:jats:)?title>"#, with: "", options: .regularExpression)

        // 3. Preserve paragraph breaks from <jats:p> / <p> when formatting abstracts
        if preserveParagraphs {
            s = s.replacingOccurrences(of: #"(?i)</(?:jats:)?p>\s*<(?:jats:)?p\b[^>]*>"#, with: "\n\n", options: .regularExpression)
            s = s.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        }

        // 4. Convert inline HTML/JATS scientific script sequences (e.g. <i>B</i><sub><i>s</i></sub><sup>0</sup> or X<sub>c</sub> or K<sup>-</sup>)
        s = convertHTMLScriptsToTeX(s)

        // 5. Remove remaining recognized HTML/JATS wrapper tags (never touching bare math `< 0.24` inequalities!)
        s = s.replacingOccurrences(of: #"(?i)</?(?:jats:[a-z0-9_-]+|mml:[a-z0-9_-]+|i|em|italic|b|strong|p|sec|title|scp|span|div|br|sub|sup|inf|monospace|roman|styled-content)\b[^>]*>"#, with: "", options: .regularExpression)

        // 6. Decode HTML/XML entities
        s = decodeEntities(s)

        return collapseWhitespace(s, preserveParagraphs: preserveParagraphs)
    }

    private static func convertMathMLToTeX(_ xml: String) -> String? {
        // Ensure mml namespace is declared if fragment uses mml: prefix without xmlns:mml
        var wrapped = xml
        if wrapped.contains("mml:") && !wrapped.contains("xmlns:mml") {
            wrapped = "<root xmlns:mml=\"http://www.w3.org/1998/Math/MathML\">" + wrapped + "</root>"
        } else {
            wrapped = "<root>" + wrapped + "</root>"
        }
        guard let doc = try? XMLDocument(xmlString: wrapped, options: [.nodeLoadExternalEntitiesNever]),
              let root = doc.rootElement() else { return nil }
        let tex = mathMLNodeToTeX(root).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanupTeXSpacing(tex)
    }

    private static func mathMLNodeToTeX(_ node: XMLNode) -> String {
        if node.kind == .text {
            let text = node.stringValue ?? ""
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        }
        guard let el = node as? XMLElement else { return "" }
        let tag = (el.localName ?? el.name ?? "").lowercased()
        let children = (el.children ?? []).filter { child in
            if child.kind == .text {
                return !(child.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return child.kind == .element
        }

        func childTeX(_ idx: Int) -> String {
            guard idx < children.count else { return "" }
            return mathMLNodeToTeX(children[idx]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func formatScriptArg(_ arg: String) -> String {
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "{}" }
            if trimmed.count == 1 && !trimmed.hasPrefix("\\") { return trimmed }
            return "{" + trimmed + "}"
        }

        switch tag {
        case "root", "math", "mrow", "mstyle", "mpadded", "mphantom", "semantics":
            let inner = joinedTeX(children.map(mathMLNodeToTeX))
            if tag == "mstyle", let variant = el.attribute(forName: "mathvariant")?.stringValue?.lowercased() {
                if variant.contains("script") || variant == "cal" { return "\\mathcal{" + inner + "}" }
                if variant == "bold" { return "\\mathbf{" + inner + "}" }
            }
            return inner
        case "annotation", "annotation-xml":
            return ""
        case "mi", "mn", "mo":
            let raw = (el.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return "" }
            let variant = el.attribute(forName: "mathvariant")?.stringValue?.lowercased() ?? ""
            let mapped = mapMathMLToken(raw, isOperator: tag == "mo")
            if variant.contains("script") || variant == "cal" {
                return "\\mathcal{" + mapped + "}"
            }
            if tag == "mi" && variant == "normal" && raw.count > 1 && raw.allSatisfy(\.isASCII) && raw.allSatisfy(\.isLetter) {
                return "\\mathrm{" + raw + "}"
            }
            return mapped
        case "mtext":
            let raw = (el.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return "" }
            if raw.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "/" }) {
                return "\\,\\mathrm{" + raw + "}"
            }
            return "\\text{" + raw + "}"
        case "mspace":
            return "\\,"
        case "msub":
            let base = childTeX(0), sub = childTeX(1)
            return base + "_" + formatScriptArg(sub)
        case "msup":
            let base = childTeX(0), sup = childTeX(1)
            return base + "^" + formatScriptArg(sup)
        case "msubsup":
            let base = childTeX(0), sub = childTeX(1), sup = childTeX(2)
            return base + "_" + formatScriptArg(sub) + "^" + formatScriptArg(sup)
        case "mover":
            let base = childTeX(0), over = (children.count > 1 ? (children[1].stringValue ?? "") : "").trimmingCharacters(in: .whitespacesAndNewlines)
            if ["¯", "‾", "―", "−", "-", "\u{0304}", "\u{0305}", "—", "–"].contains(over) {
                return base.count <= 1 || base.hasPrefix("\\") ? "\\bar{" + base + "}" : "\\overline{" + base + "}"
            }
            if ["~", "˜", "\u{0303}"].contains(over) { return "\\tilde{" + base + "}" }
            if ["^", "ˆ", "\u{0302}"].contains(over) { return "\\hat{" + base + "}" }
            if ["→", "\u{20D7}"].contains(over) { return "\\vec{" + base + "}" }
            return base + "^" + formatScriptArg(childTeX(1))
        case "munder":
            let base = childTeX(0), under = childTeX(1)
            return base + "_" + formatScriptArg(under)
        case "munderover":
            return childTeX(0) + "_" + formatScriptArg(childTeX(1)) + "^" + formatScriptArg(childTeX(2))
        case "mfrac":
            return "\\frac{" + childTeX(0) + "}{" + childTeX(1) + "}"
        case "msqrt":
            let inner = joinedTeX(children.map(mathMLNodeToTeX)).trimmingCharacters(in: .whitespacesAndNewlines)
            return "\\sqrt{" + inner + "}"
        case "mroot":
            return "\\sqrt[" + childTeX(1) + "]{" + childTeX(0) + "}"
        case "mfenced":
            let open = el.attribute(forName: "open")?.stringValue ?? "("
            let close = el.attribute(forName: "close")?.stringValue ?? ")"
            let sep = el.attribute(forName: "separators")?.stringValue ?? ","
            return open + children.map(mathMLNodeToTeX).joined(separator: sep) + close
        case "mmultiscripts":
            var before = "", after = ""
            var prescripts = false
            var scripts: [String] = []
            for child in children.dropFirst() {
                if (child as? XMLElement)?.localName == "mprescripts" {
                    prescripts = true
                    continue
                }
                scripts.append(mathMLNodeToTeX(child))
                if scripts.count == 2 {
                    let sub = scripts[0].isEmpty ? "" : "_" + formatScriptArg(scripts[0])
                    let sup = scripts[1].isEmpty ? "" : "^" + formatScriptArg(scripts[1])
                    if prescripts { before += "{}" + sub + sup }
                    else { after += (after.isEmpty ? "" : "{}") + sub + sup }
                    scripts.removeAll(keepingCapacity: true)
                }
            }
            return before + childTeX(0) + after
        default:
            return joinedTeX(children.map(mathMLNodeToTeX))
        }
    }

    /// TeX control words end at a nonletter. A subsequent identifier must remain a new token.
    private static func joinedTeX(_ fragments: [String]) -> String {
        var result = ""
        var previous = ""
        for fragment in fragments where !fragment.isEmpty {
            if let first = fragment.first, first.isASCII && first.isLetter,
               let last = previous.last, last.isASCII && last.isLetter,
               previous.reversed().drop(while: { $0.isASCII && $0.isLetter }).first == "\\" {
                result += " "
            }
            result += fragment
            previous = fragment
        }
        return result
    }

    private static func mapMathMLToken(_ token: String, isOperator: Bool) -> String {
        if token.count == 1, let ch = token.first, let cmd = unicodeToTexCommand[ch] {
            if isOperator && ["\\to", "\\leftarrow", "\\leftrightarrow", "\\pm", "\\mp", "\\times", "\\cdot", "\\leq", "\\geq", "\\neq", "\\approx", "\\sim", "\\equiv", "\\propto"].contains(cmd) {
                return " " + cmd + " "
            }
            return cmd
        }
        if isOperator && ["=", "+", "<", ">"].contains(token) {
            return " " + token + " "
        }
        return joinedTeX(token.map { unicodeToTexCommand[$0] ?? String($0) })
    }

    private static func convertHTMLScriptsToTeX(_ input: String) -> String {
        var s = input
        // Match particle/symbol bases followed by one or more HTML/JATS <sub> / <sup> groups:
        // e.g. <i>B</i><sub><i>s</i></sub><sup>0</sup>, K<sup>−</sup>, Λ<sub>b</sub><sup>0</sup>
        let pattern = #"(?i)(?:<(?:i|em|italic|jats:italic)>)?([A-Za-z0-9α-ωΑ-Ωℬ√][A-Za-z0-9α-ωΑ-Ω\(\)]*)(?:</(?:i|em|italic|jats:italic)>)?((?:\s*<(?:jats:)?(?:sub|sup)>(?:(?!</(?:jats:)?(?:sub|sup)>).){1,40}</(?:jats:)?(?:sub|sup)>)+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let matches = re.matches(in: s, range: NSRange(s.startIndex..., in: s))
        for m in matches.reversed() {
            guard let fullRange = Range(m.range, in: s),
                  let baseRange = Range(m.range(at: 1), in: s),
                  let scriptsRange = Range(m.range(at: 2), in: s) else { continue }
            var base = String(s[baseRange])
            base = joinedTeX(base.map { unicodeToTexCommand[$0] ?? String($0) })
            let scriptsHTML = String(s[scriptsRange])
            var subPart = "", supPart = ""
            if let tagRe = try? NSRegularExpression(pattern: #"(?i)<(?:jats:)?(sub|sup)>(.*?)</(?:jats:)?\1>"#) {
                for tm in tagRe.matches(in: scriptsHTML, range: NSRange(scriptsHTML.startIndex..., in: scriptsHTML)) {
                    guard let kindR = Range(tm.range(at: 1), in: scriptsHTML),
                          let valR = Range(tm.range(at: 2), in: scriptsHTML) else { continue }
                    let kind = scriptsHTML[kindR].lowercased()
                    var val = String(scriptsHTML[valR])
                    val = val.replacingOccurrences(of: #"(?i)</?(?:i|em|italic|jats:italic|roman|b|strong)>"#, with: "", options: .regularExpression)
                    val = decodeEntities(val).trimmingCharacters(in: .whitespacesAndNewlines)
                    val = joinedTeX(val.map { unicodeToTexCommand[$0] ?? String($0) })
                    let arg = (val.count == 1 && !val.hasPrefix("\\")) ? val : "{" + val + "}"
                    if kind == "sub" { subPart += "_" + arg }
                    else { supPart += "^" + arg }
                }
            }
            let expr = "$" + base + subPart + supPart + "$"
            s.replaceSubrange(fullRange, with: expr)
        }
        return s
    }

    private static func decodeEntities(_ text: String) -> String {
        var s = text
        let named: [(String, String)] = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&nbsp;", " "), ("&thinsp;", "\u{2009}"), ("&minus;", "−"), ("&rarr;", "→"), ("&larr;", "←"),
            ("&harr;", "↔"), ("&plusmn;", "±"), ("&times;", "×"), ("&middot;", "·"), ("&le;", "≤"), ("&ge;", "≥"),
            ("&ne;", "≠"), ("&approx;", "≈"), ("&sim;", "∼"), ("&infin;", "∞"), ("&prime;", "′"),
            ("&ndash;", "–"), ("&mdash;", "—"), ("&lsquo;", "‘"), ("&rsquo;", "’"), ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&Lambda;", "Λ"), ("&Gamma;", "Γ"), ("&Delta;", "Δ"), ("&Theta;", "Θ"), ("&Xi;", "Ξ"),
            ("&Pi;", "Π"), ("&Sigma;", "Σ"), ("&Phi;", "Φ"), ("&Psi;", "Ψ"), ("&Omega;", "Ω"),
            ("&alpha;", "α"), ("&beta;", "β"), ("&gamma;", "γ"), ("&delta;", "δ"), ("&epsilon;", "ε"),
            ("&eta;", "η"), ("&theta;", "θ"), ("&kappa;", "κ"), ("&lambda;", "λ"), ("&mu;", "μ"),
            ("&nu;", "ν"), ("&xi;", "ξ"), ("&pi;", "π"), ("&rho;", "ρ"), ("&sigma;", "σ"),
            ("&tau;", "τ"), ("&phi;", "φ"), ("&chi;", "χ"), ("&psi;", "ψ"), ("&omega;", "ω")
        ]
        for (entity, rep) in named {
            if s.contains(entity) { s = s.replacingOccurrences(of: entity, with: rep) }
        }
        if let hexRe = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#) {
            for m in hexRe.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let full = Range(m.range, in: s), let digits = Range(m.range(at: 1), in: s),
                      let code = UInt32(s[digits], radix: 16), let scalar = UnicodeScalar(code) else { continue }
                s.replaceSubrange(full, with: String(scalar))
            }
        }
        if let decRe = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            for m in decRe.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let full = Range(m.range, in: s), let digits = Range(m.range(at: 1), in: s),
                      let code = UInt32(s[digits]), let scalar = UnicodeScalar(code) else { continue }
                s.replaceSubrange(full, with: String(scalar))
            }
        }
        return s
    }

    private static func cleanupTeXSpacing(_ tex: String) -> String {
        tex.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func collapseWhitespace(_ text: String, preserveParagraphs: Bool) -> String {
        if preserveParagraphs {
            let paragraphs = text.components(separatedBy: "\n\n").map { para in
                para.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }.filter { !$0.isEmpty }
            return paragraphs.joined(separator: "\n\n")
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Lightweight Native Inline Math Parser (Powers ScientificTitle Everywhere)

    struct InlineMathRun: Equatable {
        enum ScriptStyle: Equatable { case normal, superscript, subscriptScript }
        let text: String
        var italic: Bool = false
        var bold: Bool = false
        var script: ScriptStyle = .normal
        var isError: Bool = false
    }

    /// Parses prose + inline TeX (`$...$`, `\(...\)`) + bare `^{...}` / `_{...}` + Unicode scripts
    /// into lightweight styled runs for instant, WebView-free rendering in list rows and headings.
    static func parseInlineMath(_ input: String) -> [InlineMathRun] {
        guard !input.isEmpty else { return [] }
        var runs: [InlineMathRun] = []
        let chars = Array(input)
        var i = 0
        var proseBuffer = ""

        func appendMath(_ body: String, source: ArraySlice<Character>) {
            let start = runs.count
            parseTeXMathBody(body, into: &runs)
            if runs[start...].contains(where: \.isError) {
                runs.replaceSubrange(start..., with: [InlineMathRun(text: String(source), isError: true)])
            }
        }

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            appendBareScriptsAndUnicode(proseBuffer, into: &runs)
            proseBuffer = ""
        }

        while i < chars.count {
            let c = chars[i]
            // Escaped dollar \$ in prose -> literal $
            if c == "\\" && i + 1 < chars.count && chars[i + 1] == "$" {
                proseBuffer.append("$")
                i += 2
                continue
            }
            // Inline \( ... \)
            if c == "\\" && i + 1 < chars.count && chars[i + 1] == "(" {
                if let endIdx = findClosingParenMath(chars, from: i + 2) {
                    flushProse()
                    let mathStr = String(chars[(i + 2)..<endIdx])
                    appendMath(mathStr, source: chars[i..<(endIdx + 2)])
                    i = endIdx + 2
                    continue
                } else {
                    flushProse()
                    runs.append(InlineMathRun(text: String(chars[i...]), isError: true))
                    return coalesceRuns(runs)
                }
            }
            // Inline $ ... $ (ignore $$ display delimiters inside single-line titles by consuming both)
            if c == "$" {
                let isDouble = (i + 1 < chars.count && chars[i + 1] == "$")
                let openerLen = isDouble ? 2 : 1
                let start = i + openerLen
                if let endIdx = findClosingDollar(chars, from: start, double: isDouble) {
                    let mathStr = String(chars[start..<endIdx])
                    if !mathStr.trimmingCharacters(in: .whitespaces).isEmpty {
                        flushProse()
                        appendMath(mathStr, source: chars[i..<(endIdx + openerLen)])
                        i = endIdx + openerLen
                        continue
                    }
                } else {
                    // Unbalanced $: preserve raw text gracefully so nothing disappears!
                    flushProse()
                    runs.append(InlineMathRun(text: String(chars[i...]), isError: true))
                    return coalesceRuns(runs)
                }
            }
            proseBuffer.append(c)
            i += 1
        }
        flushProse()
        return coalesceRuns(runs)
    }

    private static func findClosingDollar(_ chars: [Character], from start: Int, double: Bool) -> Int? {
        var j = start
        while j < chars.count {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == "$" {
                if double {
                    if j + 1 < chars.count && chars[j + 1] == "$" { return j }
                } else {
                    return j
                }
            }
            j += 1
        }
        return nil
    }

    private static func findClosingParenMath(_ chars: [Character], from start: Int) -> Int? {
        var j = start
        while j + 1 < chars.count {
            if chars[j] == "\\" && chars[j + 1] == ")" { return j }
            if chars[j] == "\\" { j += 2; continue }
            j += 1
        }
        return nil
    }

    private static func appendBareScriptsAndUnicode(_ prose: String, into runs: inout [InlineMathRun]) {
        let chars = Array(prose)
        var i = 0
        var buf = ""
        func flush() {
            if !buf.isEmpty { runs.append(InlineMathRun(text: buf)); buf = "" }
        }
        while i < chars.count {
            let c = chars[i]
            if (c == "^" || c == "_"), i + 1 < chars.count, chars[i + 1] == "{" {
                if let close = findMatchingBrace(chars, openIndex: i + 1) {
                    let inner = String(chars[(i + 2)..<close])
                    if !inner.isEmpty && inner.count <= 16 {
                        flush()
                        let style: InlineMathRun.ScriptStyle = c == "^" ? .superscript : .subscriptScript
                        parseTeXMathBody(inner, defaultScript: style, forceRoman: true, into: &runs)
                        i = close + 1
                        continue
                    }
                }
            }
            if let mapped = upToPlain[c] {
                flush()
                let sym = mapped == "-" ? "−" : String(mapped)
                runs.append(InlineMathRun(text: sym, italic: false, script: .superscript))
                i += 1
                continue
            }
            if let mapped = downToPlain[c] {
                flush()
                let sym = mapped == "-" ? "−" : String(mapped)
                runs.append(InlineMathRun(text: sym, italic: false, script: .subscriptScript))
                i += 1
                continue
            }
            buf.append(c)
            i += 1
        }
        flush()
    }

    private static func findMatchingBrace(_ chars: [Character], openIndex: Int) -> Int? {
        guard openIndex < chars.count, chars[openIndex] == "{" else { return nil }
        var depth = 0
        var j = openIndex
        while j < chars.count {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == "{" { depth += 1 }
            else if chars[j] == "}" {
                depth -= 1
                if depth == 0 { return j }
            }
            j += 1
        }
        return nil
    }

    private static func parseTeXMathBody(_ body: String, defaultScript: InlineMathRun.ScriptStyle = .normal, forceRoman: Bool = false, depth: Int = 0, into runs: inout [InlineMathRun]) {
        guard depth < 64 else {
            runs.append(InlineMathRun(text: body, isError: true))
            return
        }
        let chars = Array(body)
        var i = 0

        func readGroupOrToken() -> String {
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            guard i < chars.count else {
                runs.append(InlineMathRun(text: body, isError: true))
                return ""
            }
            if chars[i] == "{" {
                if let close = findMatchingBrace(chars, openIndex: i) {
                    let content = String(chars[(i + 1)..<close])
                    i = close + 1
                    return content
                }
                runs.append(InlineMathRun(text: String(chars[i...]), isError: true))
                i = chars.count
                return ""
            }
            if chars[i] == "\\" {
                let start = i
                i += 1
                if i < chars.count && chars[i].isLetter {
                    while i < chars.count && chars[i].isLetter { i += 1 }
                } else if i < chars.count {
                    i += 1
                }
                return String(chars[start..<i])
            }
            let ch = String(chars[i])
            i += 1
            return ch
        }

        // An inline radical or slash has no bar to show its scope. Delimit compound operands.
        func appendOperand(_ operand: String) {
            let oneSymbol = operand.count == 1 || (operand.hasPrefix("\\") && operand.dropFirst().allSatisfy(\.isLetter))
            if !oneSymbol { runs.append(InlineMathRun(text: "(", script: defaultScript)) }
            parseTeXMathBody(operand, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &runs)
            if !oneSymbol { runs.append(InlineMathRun(text: ")", script: defaultScript)) }
        }

        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                // Keep meaningful spaces inside math only when not adjacent to operators/braces
                i += 1
                continue
            }
            if c == "~" {
                runs.append(InlineMathRun(text: " ", italic: false, script: defaultScript))
                i += 1
                continue
            }
            if c == "{" {
                if let close = findMatchingBrace(chars, openIndex: i) {
                    let inner = String(chars[(i + 1)..<close])
                    parseTeXMathBody(inner, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &runs)
                    i = close + 1
                } else {
                    runs.append(InlineMathRun(text: "{", italic: false, script: defaultScript, isError: true))
                    i += 1
                }
                continue
            }
            if c == "}" {
                runs.append(InlineMathRun(text: "}", italic: false, script: defaultScript, isError: true))
                i += 1
                continue
            }
            if c == "^" || c == "_" {
                i += 1
                let arg = readGroupOrToken()
                let style: InlineMathRun.ScriptStyle = c == "^" ? .superscript : .subscriptScript
                guard defaultScript == .normal else {
                    // A second script level cannot be represented by a single baseline offset.
                    runs.append(InlineMathRun(text: body, isError: true))
                    return
                }
                parseTeXMathBody(arg, defaultScript: style, forceRoman: false, depth: depth + 1, into: &runs)
                continue
            }
            if c == "'" {
                runs.append(InlineMathRun(text: "′", italic: false, script: defaultScript))
                i += 1
                continue
            }
            if c == "\\" {
                i += 1
                guard i < chars.count else {
                    runs.append(InlineMathRun(text: body, isError: true))
                    break
                }
                var cmd = ""
                if chars[i].isLetter {
                    while i < chars.count && chars[i].isLetter { cmd.append(chars[i]); i += 1 }
                } else {
                    cmd = String(chars[i]); i += 1
                }
                switch cmd {
                case "mathrm", "operatorname":
                    parseTeXMathBody(readGroupOrToken(), defaultScript: defaultScript, forceRoman: true, depth: depth + 1, into: &runs)
                case "text", "textrm", "mbox", "rm":
                    if cmd == "rm" { continue }
                    let arg = readGroupOrToken()
                    runs.append(InlineMathRun(text: arg, italic: false, script: defaultScript))
                case "mathbf", "bf", "boldsymbol":
                    if cmd == "bf" { continue }
                    let arg = readGroupOrToken()
                    let start = runs.count
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: cmd == "mathbf", depth: depth + 1, into: &runs)
                    for index in start..<runs.count { runs[index].bold = true }
                case "mathit", "it":
                    if cmd == "it" { continue }
                    let arg = readGroupOrToken()
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: false, depth: depth + 1, into: &runs)
                case "mathcal", "mathscr":
                    let arg = readGroupOrToken()
                    let mapped = String(arg.map { calligraphicMap[$0] ?? $0 })
                    runs.append(InlineMathRun(text: mapped, italic: false, script: defaultScript))
                case "bar", "overline":
                    let arg = readGroupOrToken()
                    var innerRuns: [InlineMathRun] = []
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &innerRuns)
                    for r in innerRuns {
                        let barred = r.text.map { String($0) + "\u{0304}" }.joined()
                        runs.append(InlineMathRun(text: barred, italic: r.italic, bold: r.bold, script: r.script, isError: r.isError))
                    }
                case "tilde", "widetilde":
                    let arg = readGroupOrToken()
                    var innerRuns: [InlineMathRun] = []
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &innerRuns)
                    for r in innerRuns {
                        let tilded = r.text.map { String($0) + "\u{0303}" }.joined()
                        runs.append(InlineMathRun(text: tilded, italic: r.italic, bold: r.bold, script: r.script, isError: r.isError))
                    }
                case "hat", "widehat":
                    let arg = readGroupOrToken()
                    var innerRuns: [InlineMathRun] = []
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &innerRuns)
                    for r in innerRuns {
                        let hatted = r.text.map { String($0) + "\u{0302}" }.joined()
                        runs.append(InlineMathRun(text: hatted, italic: r.italic, bold: r.bold, script: r.script, isError: r.isError))
                    }
                case "vec":
                    let arg = readGroupOrToken()
                    runs.append(InlineMathRun(text: arg + "\u{20D7}", italic: true, script: defaultScript))
                case "sqrt":
                    // Handle optional [n] root index
                    if i < chars.count && chars[i] == "[" {
                        var rootIdx = ""
                        i += 1
                        while i < chars.count && chars[i] != "]" { rootIdx.append(chars[i]); i += 1 }
                        if i < chars.count { i += 1 }
                        if !rootIdx.isEmpty { runs.append(InlineMathRun(text: rootIdx, italic: false, script: .superscript)) }
                    }
                    runs.append(InlineMathRun(text: "√", italic: false, script: defaultScript))
                    let arg = readGroupOrToken()
                    appendOperand(arg)
                case "frac", "tfrac", "dfrac":
                    let num = readGroupOrToken()
                    let den = readGroupOrToken()
                    appendOperand(num)
                    runs.append(InlineMathRun(text: "/", italic: false, script: defaultScript))
                    appendOperand(den)
                case "ensuremath":
                    let arg = readGroupOrToken()
                    parseTeXMathBody(arg, defaultScript: defaultScript, forceRoman: forceRoman, depth: depth + 1, into: &runs)
                case "left", "right", "big", "Big", "bigg", "Bigg", "displaystyle", "textstyle", "scriptstyle":
                    continue
                case "{", "}", "%", "&", "_", "#", "$":
                    runs.append(InlineMathRun(text: cmd, italic: false, script: defaultScript))
                default:
                    if let sym = texToUnicodeSymbols[cmd] {
                        let spacedOps: Set<String> = ["to", "rightarrow", "longrightarrow", "leftarrow", "leftrightarrow", "Rightarrow", "Leftrightarrow", "mapsto", "rightleftharpoons", "times", "leq", "le", "geq", "ge", "neq", "ne", "approx", "sim", "simeq", "equiv", "propto"]
                        let isSpaced = spacedOps.contains(cmd) && defaultScript == .normal
                        let display = isSpaced ? " " + sym + " " : sym
                        let isLowerGreek = cmd.first?.isLowercase == true && sym.unicodeScalars.first.map { (0x03B1...0x03C9).contains($0.value) } == true
                        runs.append(InlineMathRun(text: display, italic: isLowerGreek && !forceRoman, script: defaultScript))
                    } else {
                        // Preserve unknown command visibly instead of dropping it
                        runs.append(InlineMathRun(text: "\\" + cmd, italic: false, script: defaultScript, isError: true))
                    }
                }
                continue
            }

            // Plain characters inside math mode
            if c == "-" {
                let display = (defaultScript == .normal && !runs.isEmpty && runs.last?.text.last != "(") ? " − " : "−"
                runs.append(InlineMathRun(text: display, italic: false, script: defaultScript))
            } else if c == "+" {
                let display = (defaultScript == .normal && !runs.isEmpty && runs.last?.text.last != "(") ? " + " : "+"
                runs.append(InlineMathRun(text: display, italic: false, script: defaultScript))
            } else if c == "=" || c == "<" || c == ">" {
                let display = defaultScript == .normal ? " " + String(c) + " " : String(c)
                runs.append(InlineMathRun(text: display, italic: false, script: defaultScript))
            } else if c.isLetter {
                let isUpperGreek = c.unicodeScalars.first.map { (0x0391...0x03A9).contains($0.value) } == true
                runs.append(InlineMathRun(text: String(c), italic: !forceRoman && !isUpperGreek, script: defaultScript))
            } else {
                runs.append(InlineMathRun(text: String(c), italic: false, script: defaultScript))
            }
            i += 1
        }
    }

    private static func coalesceRuns(_ runs: [InlineMathRun]) -> [InlineMathRun] {
        var result: [InlineMathRun] = []
        for run in runs where !run.text.isEmpty {
            if let last = result.last, last.italic == run.italic && last.bold == run.bold && last.script == run.script && last.isError == run.isError {
                result[result.count - 1] = InlineMathRun(text: last.text + run.text, italic: last.italic, bold: last.bold, script: last.script, isError: last.isError)
            } else {
                result.append(run)
            }
        }
        return result
    }

    // MARK: - Plain Unicode & Searchable Representations

    /// Converts canonical inline TeX / script notation into readable Unicode text for accessibility labels,
    /// tooltips, and clean Obsidian Markdown filenames (without raw `$` or `\` characters).
    static func plainUnicode(_ text: String) -> String {
        guard hasMathMarkup(text) else { return text }
        let runs = parseInlineMath(text)
        var out = ""
        for run in runs {
            switch run.script {
            case .normal:
                out += run.text
            case .superscript:
                let mapped = run.text.compactMap { up[$0 == "−" ? "-" : $0] }
                out += mapped.count == run.text.count ? String(mapped) : run.text
            case .subscriptScript:
                let mapped = run.text.compactMap { down[$0 == "−" ? "-" : $0] }
                out += mapped.count == run.text.count ? String(mapped) : run.text
            }
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Generates a search-friendly string containing original text, Unicode rendering, and ASCII particle names
    /// so researchers can search using ordinary particle names ("Lambda_b", "eta_c", "Bs", "Pc(4312)"),
    /// Unicode ("Λb", "ηc", "Bₛ"), or TeX source ("\Lambda_b").
    static func searchableText(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let unicode = plainUnicode(text)
        var parts = [text]
        if unicode != text { parts.append(unicode) }

        // Build ASCII transliteration preserving particle name joins like Lambda_b, Lambdab, eta_c, etac, B_s, Bs
        let ascii = unicode
        let greekNames: [Character: String] = [
            "Γ": "Gamma", "Δ": "Delta", "Θ": "Theta", "Λ": "Lambda", "Ξ": "Xi",
            "Π": "Pi", "Σ": "Sigma", "Υ": "Upsilon", "Φ": "Phi", "Ψ": "Psi", "Ω": "Omega",
            "α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "ε": "epsilon",
            "ζ": "zeta", "η": "eta", "θ": "theta", "ι": "iota", "κ": "kappa",
            "λ": "lambda", "μ": "mu", "ν": "nu", "ξ": "xi", "π": "pi",
            "ρ": "rho", "σ": "sigma", "τ": "tau", "υ": "upsilon", "φ": "phi",
            "χ": "chi", "ψ": "psi", "ω": "omega", "→": " to ", "←": " ", "↔": " ",
            "±": "+-", "∓": "-+", "−": "-", "√": "sqrt ", "ℬ": "B ", "ℓ": "l"
        ]
        var expanded = ""
        var underscorized = ""
        var prevWasGreek = false
        for ch in ascii {
            if ch == "\u{0304}" || ch == "\u{0303}" || ch == "\u{0302}" { continue }
            if let u = upToPlain[ch] {
                expanded.append(u)
                underscorized.append(u)
                prevWasGreek = false
            } else if let d = downToPlain[ch] {
                expanded.append(d)
                underscorized.append("_")
                underscorized.append(d)
                prevWasGreek = false
            } else if let g = greekNames[ch] {
                expanded += g
                underscorized += g
                prevWasGreek = true
            } else {
                if prevWasGreek && ch.isLowercase {
                    underscorized.append("_")
                }
                expanded.append(ch)
                underscorized.append(ch)
                prevWasGreek = false
            }
        }
        // Also strip raw TeX punctuation from original for searches like "Lambda_b" or "eta_c"
        let strippedTeX = text
            .replacingOccurrences(of: #"[\$\{\}]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\\(mathrm|text|mathcal|bar|overline|sqrt)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\\"#, with: "")

        parts.append(expanded)
        if underscorized != expanded { parts.append(underscorized) }
        if strippedTeX != text { parts.append(strippedTeX) }
        return parts.joined(separator: " ")
    }
}
