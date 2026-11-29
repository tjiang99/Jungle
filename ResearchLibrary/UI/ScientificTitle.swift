import SwiftUI

// Unicode supplies most scientific scripts, but has no superscript ± or ∓.
// Render the remaining short TeX script groups at their proper baseline.
struct ScientificTitle: View {
    let value: String
    let size: CGFloat
    var body: some View {
        let matches = value.ranges(of: #/[\^_]\{[^{}\n]{1,8}\}/#)
        var result = Text(""), start = value.startIndex
        for match in matches {
            let token = value[match]
            result = result + Text(verbatim: String(value[start..<match.lowerBound]))
            result = result + Text(verbatim: String(token.dropFirst(2).dropLast())).font(.system(size: size * 0.70))
                .baselineOffset(token.first == "^" ? size * 0.34 : -size * 0.15)
            start = match.upperBound
        }
        return (result + Text(verbatim: String(value[start...]))).accessibilityLabel(value)
    }
}
