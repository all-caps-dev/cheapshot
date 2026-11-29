// Swift. The mask's re-read path: CHE-150 (`flag` hands back line indexes through `flagged`, so no
// caller decodes a line from a rect) and CHE-152 (a re-read round that ends on a reading other
// than the masked copy's text output). The CHE-152 tests run `Masker.mask` with a scripted OCR
// that answers by pixel: a line is gone from a re-read once the pixel at its box centre is black.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskRereadTests: XCTestCase {
    private func redactor(_ rules: [[String: Any]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: rules)))
    }

    // MARK: - CHE-150

    /// `flag` is `flagged` with each entry given its own line's box, whatever the boxes are:
    /// duplicate, zero-size or all the same. `flagged` names each line at most once, in rising
    /// order. Before CHE-150 a caller with no real boxes put the line index in a fake rect and
    /// read it back from the returned box, which only held while `flag` never changed a rect.
    func testFlagIsFlaggedMappedToEachLinesOwnBox() throws {
        let words = ["alpha", "bravo", "charlie", "x", "", " ", "```", MaskDifferentialTests.password,
                     MaskDifferentialTests.mail, "header", "zz123", "clean"]
        let rules: [Redactor] = [Redactor(),
                                 try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]]),
                                 try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]]),
                                 try redactor([["name": "FENCE", "pattern": "(?m)^```$"]])]
        let same = CGRect(x: 5, y: 5, width: 40, height: 16)
        var g = MaskDifferentialTests.LCG(s: 150)
        var checked = 0, withEntries = 0
        for _ in 0..<2000 {
            let n = 1 + g.below(8)
            let lines: [(text: String, bbox: CGRect, confidence: Float)] = (0..<n).map { k in
                // Boxes: all the same, zero, a duplicate of the line before, or the line's own.
                let box: CGRect
                switch g.below(4) {
                case 0: box = same
                case 1: box = .zero
                case 2: box = CGRect(x: 0, y: CGFloat(max(0, k - 1) * 20), width: 30, height: 16)
                default: box = CGRect(x: 0, y: CGFloat(k * 20), width: 30, height: 16)
                }
                return (g.pick(words), box, g.pick([Float(0.1), 0.5, 0.95]))
            }
            let r = g.pick(rules)
            let entries = Masker.flagged(lines.map { ($0.text, $0.confidence) }, redactor: r, minConfidence: 0.3)
            let indexes = entries.map(\.index)
            XCTAssertEqual(indexes, Array(Set(indexes)).sorted(), "at most one entry per line, rising: \(lines.map(\.text))")
            XCTAssertTrue(indexes.allSatisfy(lines.indices.contains))
            let flag = Masker.flag(lines, redactor: r, minConfidence: 0.3)
            XCTAssertEqual(flag, entries.map { MaskBox(rect: lines[$0.index].bbox, reason: $0.reason) }, "\(lines.map(\.text))")
            checked += 1
            if !entries.isEmpty { withEntries += 1 }
        }
        XCTAssertGreaterThan(withEntries, 500, "the pages must exercise flag: \(withEntries) of \(checked)")
    }
}
