import SwiftUI

/// Lightweight native mathematical title view.
/// Renders canonical inline TeX (`$...$`, `\(...\)`), bare script groups (`^{...}`, `_{...}`),
/// and Unicode scientific notation using native SwiftUI `Text` without per-row WebViews.
struct ScientificTitle: View {
    let value: String
    let size: CGFloat

    var body: some View {
        let runs = ScientificText.parseInlineMath(value)
        var result = Text("")
        for run in runs {
            var segment = Text(verbatim: run.text)
            if run.bold {
                segment = segment.bold()
            }
            if run.italic {
                segment = segment.italic()
            }
            switch run.script {
            case .normal:
                break
            case .superscript:
                segment = segment
                    .font(.system(size: max(8, size * 0.72)))
                    .baselineOffset(size * 0.34)
            case .subscriptScript:
                segment = segment
                    .font(.system(size: max(8, size * 0.72)))
                    .baselineOffset(-size * 0.16)
            }
            if run.isError {
                segment = segment.foregroundColor(.orange)
            }
            result = result + segment
        }
        return result.accessibilityLabel(ScientificText.plainUnicode(value))
    }
}
