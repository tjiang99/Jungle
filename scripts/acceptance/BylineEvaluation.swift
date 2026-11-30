import Foundation
import NaturalLanguage

/// Compare one production byline heuristic with an on-device named-entity gate on a fixed holdout.
/// The end-to-end extractor additionally uses positions, sizes, surrounding lines and provenance.
@main struct BylineEvaluation {
    static let authors = [
        "Maya Okafor", "Leonard Wu", "Ana María Torres", "A. K. Raman", "Giulia Bianchi",
        "Elena Kowalski", "J. P. van Dijk", "Nadia Ben Salem", "Rui Zhang", "Léa Martin",
        "Peter O'Connor", "S. Ito"
    ]
    static let other = [
        "Quantum Field Theory", "Particle Detectors", "Optical Timing", "Statistical Mechanics",
        "David Tong Lectures", "Josephson Junctions", "Calorimeter Calibration", "Signals in Matter",
        "Institute of Physics", "Oxford University Press", "K⁰ → π⁰", "Measurement of the phase"
    ]
    static func main() throws {
        let available = NLTagger.availableTagSchemes(for:.word,language:.english).contains(.nameType)
        guard available else { print("English named-entity tagging unavailable on this host."); return }
        let tagger = NLTagger(tagSchemes:[.nameType])
        var counts = Array(repeating:[0,0,0,0],count:2) // TP, FP, FN, TN
        let start = Date()
        for (positive,items) in [(true,authors),(false,other)] {
            for line in items {
                let rule = TitleEvidence.person(line)
                let tagged = LocalBylineCheck.taggedName(line,using:tagger)
                for (i,prediction) in [rule,rule && tagged].enumerated() {
                    let bin = prediction ? (positive ? 0 : 1) : (positive ? 2 : 3)
                    counts[i][bin] += 1
                }
            }
        }
        for (i,label) in ["Deterministic byline rule","Rule plus local name tag"].enumerated() {
            print(label,"TP FP FN TN",counts[i])
        }
        print("24 synthetic name/title lines, seconds",Date().timeIntervalSince(start))
    }
}
