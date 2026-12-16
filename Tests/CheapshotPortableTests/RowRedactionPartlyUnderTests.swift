// Swift. CHE-865: a page box on an alternate's row that overlaps the alternate by less than half
// of its area is neither beside it (`apart`) nor under it (`Bands.overlapsHalf`), so the
// alternates pass never read it and the value it held printed. The partly-under sweep (`spill`)
// reads it on the printed lines. Boxes from the stack 5 fuzz log (mode clean+tall+whole).
//
// Secret-shaped values are joined from two halves at runtime, as in RowRedactionTests.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionPartlyUnderTests: XCTestCase {
    static let tail = "7mW2xK" + "9pLt"
    let a = CGRect(x: 38, y: 417, width: 140, height: 16)
    let alt = OCRLine(text: "export API_KEY=Zq" + "7mW2xK" + "9pLt", bbox: CGRect(x: 40, y: 415, width: 214, height: 17), confidence: 0.9)

    func run(_ second: String, _ box: CGRect) -> RowRedaction.Reading {
        RowRedaction.redact("export API_KEY=Zq\n" + second, boxes: [a, box], alternates: [alt], with: Redactor())
    }

    /// The card's boxes: the second is under the alternate by just under half its area.
    func testAlternatePartlyUnderBoxIsRedacted() {
        let b = CGRect(x: 178, y: 413, width: 135, height: 17)
        XCTAssertFalse(Bands.overlapsHalf(b, alt.bbox))
        XCTAssertFalse(RowRedaction.apart(b, alt.bbox))
        let out = run(Self.tail + " # prod", b)
        XCTAssertFalse(out.text.contains(Self.tail), out.text)
        XCTAssertEqual(out.text, "[SECRET]\n[SECRET] # prod")
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
        // The decision reading stays main's.
        let both = RowRedaction.readings("export API_KEY=Zq\n" + Self.tail + " # prod", boxes: [a, b], alternates: [alt], with: Redactor())
        XCTAssertEqual(both.plain.text, "[SECRET]\n" + Self.tail + " # prod")
    }

    /// A neighbour that only grazes the alternate keeps its text.
    func testAlternateGrazingNeighbourKeepsText() {
        for (text, box) in [("# prod", CGRect(x: 248, y: 414, width: 52, height: 17)),
                            ("token =", CGRect(x: 248, y: 414, width: 60, height: 17)),
                            // Fable review F1: text that sits inside the run stays too.
                            ("2", CGRect(x: 248, y: 414, width: 14, height: 17)),
                            ("K9", CGRect(x: 248, y: 414, width: 52, height: 17))] {
            XCTAssertFalse(RowRedaction.apart(box, alt.bbox), text)
            let out = run(text, box)
            XCTAssertEqual(out.text, "[SECRET]\n" + text)
        }
    }

    /// The alternates pass wrote the run nowhere (no page box under the alternate), so the sweep
    /// writes it and counts it once.
    func testSweepCountsARunTheAlternatesPassDidNotWrite() {
        let b = CGRect(x: 178, y: 413, width: 135, height: 17)
        let out = RowRedaction.redact(Self.tail + " # prod", boxes: [b], alternates: [alt], with: Redactor())
        XCTAssertEqual(out.text, "[SECRET] # prod")
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// Fable review F2: a tall alternate shares the row with the next text row's box, but the box
    /// is not on its line, so the end of the run at the box's start stays as read.
    func testTallAlternateDoesNotSpillIntoTheNextLine() {
        let tall = OCRLine(text: "token=abcdefgh", bbox: CGRect(x: 100, y: 400, width: 100, height: 40), confidence: 0.9)
        let box = CGRect(x: 20, y: 431, width: 300, height: 17)
        XCTAssertTrue(RowRedaction.sameRow(box, tall.bbox))
        let out = RowRedaction.redact("fgh is the suffix here", boxes: [box], alternates: [tall], with: Redactor())
        XCTAssertEqual(out.text, "fgh is the suffix here")
    }

    /// A box on the next row is not on the alternate's row and keeps its text.
    func testAlternateNextRowBoxKeepsText() {
        let out = run(Self.tail + " # prod", CGRect(x: 178, y: 437, width: 135, height: 17))
        XCTAssertEqual(out.text, "[SECRET]\n" + Self.tail + " # prod")
    }

    /// The box misreads a glyph of the value: on the alternate's own line and at least half its
    /// width under the alternate, it fails closed; a wider box that only partly sits under it
    /// prints as main prints it.
    func testAlternatePartlyUnderMisreadFailsClosed() {
        let misread = "7mW2xK" + "9pIt # prod"
        let narrow = CGRect(x: 178, y: 413, width: 135, height: 17)
        XCTAssertFalse(Bands.overlapsHalf(narrow, alt.bbox))
        XCTAssertEqual(run(misread, narrow).text, "[SECRET]\n[SECRET]")
        let wide = CGRect(x: 178, y: 413, width: 300, height: 17)
        XCTAssertEqual(run(misread, wide).text, "[SECRET]\n" + misread)
    }
}
