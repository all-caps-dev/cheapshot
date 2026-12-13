// Swift. CHE-817: `RowRedaction.rowHits` says which boxes on one row a keyed hit touches, for a
// painter (`cheapshot mask`), and `RowRedaction.rowPage` puts a set-aside band reading beside the
// page boxes on its row. Same scope as CHE-816's row pass: only the keyed rules read a joined row,
// so table cells, shapes cut across boxes and custom rules paint nothing new.
//
// Secret-shaped values are joined from two halves at runtime, so no whole fake secret sits here.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionHitsTests: XCTestCase {
    static let apiValue = "Zq7mW2" + "xK9pLt"
    static let password = "hunter" + "2xyz"
    static let shortToken = "abcdef" + "123456"

    /// A box on the row at y 408, 16 px tall: left edge and width.
    func box(_ x: CGFloat, _ w: CGFloat, y: CGFloat = 408) -> CGRect { CGRect(x: x, y: y, width: w, height: 16) }

    /// `rowHits` over texts already redacted one box at a time, as `Masker.flagged` hands them.
    func hits(_ texts: [String], _ boxes: [CGRect?], redactor: Redactor = Redactor()) -> Set<Int> {
        RowRedaction.rowHits(texts.map { redactor.redact($0).text }, boxes: boxes, with: redactor)
    }

    func testAKeyAndItsValueInTwoBoxesAreBothHit() {
        XCTAssertEqual(hits(["export API_KEY=", Self.apiValue], [box(40, 220), box(270, 120)]), [0, 1])
        XCTAssertEqual(hits(["password:", Self.password], [box(40, 90), box(140, 100)]), [0, 1])
    }

    func testAKeyCutIntoTwoBoxesPaintsEveryBoxUpToTheValue() {
        XCTAssertEqual(hits(["password", ":", Self.password], [box(40, 80), box(124, 8), box(140, 100)]), [0, 1, 2])
    }

    func testTwoPairsOnOneRowHitOnlyTheKeyedPair() {
        let texts = ["user=", "bob", "token=", Self.shortToken]
        XCTAssertEqual(hits(texts, [box(40, 40), box(90, 30), box(140, 50), box(200, 100)]), [2, 3])
    }

    func testCellsShapesAndCustomRulesHitNothing() throws {
        XCTAssertEqual(hits(["398", "612", "3004"], [box(40, 40), box(100, 40), box(160, 50)]), [])
        XCTAssertEqual(hits(["4111", "1111", "1111", "1111"], [box(40, 40), box(100, 40), box(160, 40), box(220, 40)]), [])
        XCTAssertEqual(hits(["user", "@example.com"], [box(40, 40), box(84, 120)]), [])
        XCTAssertEqual(hits(["(212) 555", "0199"], [box(40, 80), box(130, 40)]), [])
        let custom = Redactor(rules: Redactor().rules + [try Rule(name: "CUST", pattern: "alpha bravo")])
        XCTAssertEqual(hits(["alpha", "bravo"], [box(40, 50), box(100, 50)], redactor: custom), [])
    }

    func testABoxAlreadyRedactedOnItsOwnAddsNothing() {
        XCTAssertEqual(hits(["password: " + Self.password, "398"], [box(40, 200), box(260, 40)]), [])
    }

    func testANilBoxOrAnotherRowEndsTheRow() {
        XCTAssertEqual(hits(["password:", "x", Self.password], [box(40, 90), nil, box(140, 100)]), [])
        XCTAssertEqual(hits(["password:", Self.password], [box(40, 90), box(140, 100, y: 440)]), [])
    }

    func testACountMismatchHitsNothing() {
        XCTAssertEqual(hits(["password:", Self.password], [box(40, 90)]), [])
    }

    func testRowPageReadsTheAlternateWithThePageBoxesBesideIt() {
        let key = OCRLine(text: "export API_KEY=", bbox: box(40, 220), confidence: 1)
        let below = OCRLine(text: "next line", bbox: box(40, 220, y: 440), confidence: 1)
        let alternate = OCRLine(text: Self.apiValue, bbox: box(270, 120), confidence: 0.5)
        XCTAssertEqual(RowRedaction.rowPage(of: alternate, in: [below, key]).map(\.text), ["export API_KEY=", Self.apiValue])
        let alone = OCRLine(text: "hello", bbox: box(40, 60, y: 600), confidence: 0.5)
        XCTAssertEqual(RowRedaction.rowPage(of: alone, in: [key, below]).map(\.text), ["hello"])
        let unusable = OCRLine(text: "hello", bbox: .zero, confidence: 0.5)
        XCTAssertEqual(RowRedaction.rowPage(of: unusable, in: [key]).map(\.text), ["hello"])
    }

    /// Bearer and Basic replace their own key word, so the key sits inside the hit: only the hit's
    /// boxes are painted, not the row from its start (Fable F4, Neon N1-1).
    func testABearerOrBasicHitPaintsOnlyItsOwnBoxes() {
        let bearer = ["GET", "/api", "Authorization:", "Bearer", "abcdefghijklmnop" + "qrstuvwxyz012345"]
        let b5 = [box(40, 30), box(80, 40), box(130, 110), box(250, 50), box(310, 200)]
        XCTAssertFalse(hits(bearer, b5).contains(0), "\(hits(bearer, b5))")
        XCTAssertTrue(hits(bearer, b5).isSuperset(of: [3, 4]))
        let basic = ["Name", "bob", "Authorization:", "Basic", "YWxhZGRpbjpv" + "cGVuc2VzYW1l"]
        XCTAssertFalse(hits(basic, b5).contains(0), "\(hits(basic, b5))")
        XCTAssertTrue(hits(basic, b5).contains(4))
    }

    /// An account word after the number is not a BANK_ACCT cue, on the text path or here, so the
    /// row paints nothing (Neon N1-4 asked; `rowHits` still looks right of a hit for its key, then
    /// falls back to the row's start, should a keyed rule ever read a key after its value).
    func testAnAccountWordAfterTheNumberIsNotACue() {
        let texts = ["Row1", "1234567" + "89012", "account"]
        let got = hits(texts, [box(40, 40), box(90, 110), box(210, 70)])
        XCTAssertEqual(got, [])
    }

    /// A row the first reading wrote a token into is read again: an account cue then reaches the
    /// second number, as the text path's alternates pass reads it (Fable F2).
    func testTheRowIsReadAgainUntilNothingChanges() {
        let n = "1234567" + "8901"
        let got = hits(["account", n, n, "page"], [box(40, 70), box(120, 110), box(240, 110), box(360, 40)])
        XCTAssertEqual(got, [0, 1, 2], "the second number is painted too")
    }

    /// A row still changing when the re-read cap runs out is marked whole (fail closed), so the
    /// cap paints more and never less (bot review on #328).
    func testARowStillChangingAtTheCapIsHitWhole() {
        let n = "1234567" + "8901", r = Redactor()
        let texts = ["account", n, n, "page"].map { r.redact($0).text }
        let boxes: [CGRect?] = [box(40, 70), box(120, 110), box(240, 110), box(360, 40)]
        XCTAssertEqual(RowRedaction.rowHits(texts, boxes: boxes, with: r, rounds: 1), [0, 1, 2, 3])
        XCTAssertEqual(RowRedaction.rowHits(texts, boxes: boxes, with: r), [0, 1, 2], "settles within the default cap")
    }

    /// Merge order and a right-hand alternate: `rowPage` returns the row left to right and takes
    /// every page line on it, however far in the list (Fable F1, Neon N1-3).
    func testRowPageIsLeftToRightAndTakesTheWholeRow() {
        let key = OCRLine(text: "export API_KEY=", bbox: box(40, 220), confidence: 1)
        let other = (0..<4).map { OCRLine(text: "row \($0)", bbox: box(40, 220, y: 440 + CGFloat($0) * 30), confidence: 1) }
        let garbled = OCRLine(text: "Zq7", bbox: box(270, 30), confidence: 1)
        let tail = OCRLine(text: "# prod", bbox: box(420, 60), confidence: 1)
        let alternate = OCRLine(text: Self.apiValue, bbox: box(270, 120), confidence: 0.5)
        XCTAssertEqual(RowRedaction.rowPage(of: alternate, in: [key, garbled] + other + [tail]).map(\.text),
                       ["export API_KEY=", Self.apiValue, "# prod"])
    }

    /// A box two rows tall between the key and the alternate: the text output's `besideBoxes` can
    /// step over it (it sorts into the row above), so `rowPages` also reads the alternate with only
    /// the boxes on its own line, and a hit on either page is painted (fuzz on 5b02c29).
    func testRowPagesAlsoReadTheAlternateWithOnlyItsOwnLine() {
        let lead = OCRLine(text: "612", bbox: box(40, 27, y: 139), confidence: 1)
        let key = OCRLine(text: "export API_KEY=", bbox: box(92, 135, y: 141), confidence: 1)
        let tall = OCRLine(text: "12345678" + "901", bbox: CGRect(x: 242, y: 128, width: 99, height: 36), confidence: 1)
        let tail = OCRLine(text: "=", bbox: box(504, 9, y: 142), confidence: 1)
        let alternate = OCRLine(text: Self.password, bbox: box(356, 126, y: 137), confidence: 0.9)
        let pages = RowRedaction.rowPages(of: alternate, in: [lead, key, tall, tail])
        XCTAssertEqual(pages.map { $0.map { $0.text } },
                       [["612", "export API_KEY=", "12345678" + "901", Self.password, "="],
                        ["612", "export API_KEY=", Self.password, "="]])
        let own = pages[1]
        XCTAssertTrue(hits(own.map(\.text), own.map { Optional($0.bbox) }).contains(2))
        // No tall box: one page, as before.
        XCTAssertEqual(RowRedaction.rowPages(of: alternate, in: [lead, key, tail]).count, 1)
    }

    /// Fuzz on the rowPages fix: the text output's `besideBoxes` takes slots near the alternate in
    /// laid-out order and can skip a box between (here `abcdef123456`, laid out four lines away),
    /// joining `~ Authorization: password` with the alternate. `rowPages` reads that same join.
    func testRowPagesAlsoReadTheTextOutputsBesideBoxes() {
        func L(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: h), confidence: 1)
        }
        let lines = [L("Name", 40, 90, 36, 36), L("12345678" + "901", 92, 99, 99, 16), L("~", 40, 141, 9, 16),
                     L("Authorization:", 53, 138, 126, 16), L(Self.shortToken, 193, 140, 108, 16),
                     L("pass" + "word", 324, 128, 72, 36), L("next line", 412, 131, 81, 36)]
        let alternate = OCRLine(text: Self.password, bbox: CGRect(x: 412, y: 132, width: 81, height: 36), confidence: 0.9)
        let pages = RowRedaction.rowPages(of: alternate, in: lines).map { $0.map { $0.text } }
        XCTAssertTrue(pages.contains(["~", "Authorization:", "pass" + "word", Self.password]), "\(pages)")
    }
}
