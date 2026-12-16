// Swift. CHE-872 and CHE-882: the extension pass of `RowRedaction` (`extend`, `place`). A no-fence
// row `secret` | `= Mn4bV7 cX1zLk` (OCR put a space inside the value) is changed by the row pass
// to `= [SECRET] cX1zLk`, since a SECRET value stops at a space; the alternate over the value box
// reads the value whole (`= Mn4bV7cX1zLk`) or with one glyph misread (`= Mn4bV7cXlzLk`). The
// alternates pass keeps a box an earlier pass changed, so `cX1zLk` printed. The extension pass
// finds the alternate's hidden run in the box as read and hides the rest of it.
//
// Secret-shaped values are joined from two halves at runtime, as in RowRedactionTests.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionExtendTests: XCTestCase {
    static let half1 = "Mn4bV7", half2 = "cX1zLk"
    let k1 = CGRect(x: 42, y: 703, width: 48, height: 16)
    let k2 = CGRect(x: 98, y: 703, width: 125, height: 16)
    let altBox = CGRect(x: 98, y: 702, width: 118, height: 17)

    func alt(_ text: String, _ box: CGRect? = nil) -> OCRLine { OCRLine(text: text, bbox: box ?? altBox, confidence: 0.9) }

    func run(_ value: String, _ alternate: OCRLine, valueBox: CGRect? = nil) -> RowRedaction.Reading {
        RowRedaction.redact("secret\n" + value, boxes: [k1, valueBox ?? k2], alternates: [alternate], with: Redactor())
    }

    /// A misread at another place in the run, and two misreads in a 12-character run.
    func testMisreadElsewhereStillHidesTheValue() {
        let v = "= " + Self.half1 + " " + Self.half2
        for a in ["= Mn4bVTcX1zLk", "= Mn4bV7cX1zLK", "= Mn4bVTcXlzLk"] {
            let out = run(v, alt(a))
            XCTAssertEqual(out.text, "secret\n= [SECRET]", a)
            XCTAssertEqual(out.report.counts, ["SECRET": 1], a)
        }
    }

    /// Words after the value that are not part of the run stay.
    func testWordsAfterTheValueStay() {
        let out = run("= " + Self.half1 + " " + Self.half2 + " # dev key", alt("= Mn4bV7cXlzLk"),
                      valueBox: CGRect(x: 98, y: 703, width: 175, height: 16))
        XCTAssertEqual(out.text, "secret\n= [SECRET] # dev key")
    }

    /// The value has no second half: the word after the token is ordinary text and stays.
    func testWordAfterTheTokenStays() {
        for a in [alt("= " + Self.half1, CGRect(x: 98, y: 702, width: 64, height: 17)),
                  alt("= " + Self.half1 + ".", CGRect(x: 98, y: 702, width: 72, height: 17))] {
            let out = run("= " + Self.half1 + " staging", a)
            XCTAssertEqual(out.text, "secret\n= [SECRET] staging", a.text)
        }
    }

    /// Over the edit limit, or an unrelated alternate: the box prints as main prints it.
    func testOverTheLimitPrintsAsMain() {
        for a in ["= Mn4bVTcXlzLK", "= Qw8rT5yU3iOp"] {
            let out = run("= " + Self.half1 + " " + Self.half2, alt(a))
            XCTAssertEqual(out.text, "secret\n= [SECRET] " + Self.half2, a)
        }
    }

    /// `place` refuses a row of words (more than two spaces inside) and short runs.
    func testPlaceRefusesWordRowsAndShortRuns() {
        XCTAssertNil(RowRedaction.place(of: "abcdef", in: Array("a b c d e f g h")))
        XCTAssertNil(RowRedaction.place(of: "abcde", in: Array("abcde")))
        XCTAssertEqual(RowRedaction.place(of: "Mn4bV7cXlzLk", in: Array("= Mn4bV7 cX1zLk")), 2 ..< 15)
        // Over the cap (run x text over 100,000 characters): not searched.
        XCTAssertNil(RowRedaction.place(of: "Mn4bV7", in: Array(String(repeating: "a", count: 17_000) + "Mn4bV7")))
    }

    /// A stray glyph at either end of the alternate's run does not buy a word beside the value
    /// (Fable review of CHE-872, 2): fewer spaces rank ahead of longer, and a first fragment
    /// before a space goes when the run matches the rest with no more edits.
    func testStrayGlyphAtTheRunEdgeTakesNoNeighbourWord() {
        XCTAssertEqual(RowRedaction.place(of: "Mn4bV7.", in: Array("= Mn4bV7 x 2")), 2 ..< 8)
        XCTAssertEqual(RowRedaction.place(of: "Mn4bV7cX1zLk.,", in: Array("= Mn4bV7 cX1zLk is ok")), 2 ..< 15)
        XCTAssertEqual(RowRedaction.place(of: "\"Mn4bV7cX1zLk", in: Array("= Mn4bV7 cX1zLk")), 2 ..< 15)
        XCTAssertEqual(RowRedaction.place(of: "xMn4bV7cX1zLk", in: Array("j@b.co Mn4bV7 cX1zLk")), 7 ..< 20)
        // A real first half is kept: dropping it costs more edits.
        XCTAssertEqual(RowRedaction.place(of: "Mn4bV7cX1zLk", in: Array("Mn 4bV7cX1zLk")), 0 ..< 13)
    }

    /// A box no earlier pass wrote a token into the run of: the run's token is placed once and
    /// counted once, beside the other hit on the line (the new-token branch).
    func testRunWithNoTokenYetGetsItsOwn() {
        let box = CGRect(x: 40, y: 703, width: 240, height: 16)
        let out = RowRedaction.redact(Self.half1 + " " + Self.half2 + " bob@example.com", boxes: [box],
                                      alternates: [alt("API_KEY=" + Self.half1 + Self.half2, CGRect(x: 40, y: 702, width: 150, height: 17))],
                                      with: Redactor())
        XCTAssertEqual(out.text, "[SECRET] [EMAIL]")
        XCTAssertEqual(out.report.counts, ["SECRET": 1, "EMAIL": 1])
    }

    /// A custom rule's hit that takes a line break leaves its page to the page pass and the two
    /// passes before `plain` (`stretches`): the extension pass does not run there, so the split
    /// value prints as main prints it (a known gap, kept as main's).
    func testCustomCrossLineRuleKeepsTheStretchAsPlain() throws {
        let rule = try RuleFile.parse(try JSONSerialization.data(withJSONObject: [["name": "CROSS", "pattern": #"BEGIN-X\n\S+"#]]))
        let r = Redactor(customRules: rule)
        let text = "BEGIN-X\npayload1234\n\nsecret\n= " + Self.half1 + " " + Self.half2
        let both = RowRedaction.readings(text, boxes: [CGRect(x: 40, y: 40, width: 80, height: 16), CGRect(x: 40, y: 60, width: 100, height: 16),
                                                      nil, k1, k2],
                                         alternates: [alt("= " + Self.half1 + Self.half2)], with: r)
        XCTAssertEqual(both.crossed.text, both.plain.text)
        XCTAssertTrue(both.crossed.text.hasSuffix("= [SECRET] " + Self.half2), both.crossed.text)
    }

    /// The decision reading (`plain`) is main's; only the printed one (`crossed`) changes.
    func testDecisionReadingUnchanged() {
        let both = RowRedaction.readings("secret\n= " + Self.half1 + " " + Self.half2, boxes: [k1, k2],
                                         alternates: [alt("= " + Self.half1 + Self.half2)], with: Redactor())
        XCTAssertEqual(both.plain.text, "secret\n= [SECRET] " + Self.half2)
        XCTAssertEqual(both.crossed.text, "secret\n= [SECRET]")
        XCTAssertEqual(both.plain.report.counts, ["SECRET": 1])
        XCTAssertEqual(both.crossed.report.counts, ["SECRET": 1])
    }
}
