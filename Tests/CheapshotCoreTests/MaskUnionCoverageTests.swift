// Swift. CHE-216: a seen or fresh box counts as painted when the union of the painted rects
// covers it, not only when one painted rect holds it whole.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class MaskUnionCoverageTests: XCTestCase {
    let line = CGRect(x: 10, y: 10, width: 200, height: 16)
    // Two painted rects that overlap in the middle of the line: neither holds it alone.
    var leftPaint: CGRect { CGRect(x: 6, y: 6, width: 120, height: 24) }
    var rightPaint: CGRect { CGRect(x: 100, y: 6, width: 114, height: 24) }

    func testOneRectStillCoversAsBefore() {
        XCTAssertTrue(Masker.coveredByPaint(line, painted: [line.insetBy(dx: -4, dy: -4)]))
        XCTAssertFalse(Masker.coveredByPaint(line, painted: [leftPaint]))
        XCTAssertFalse(Masker.coveredByPaint(line, painted: []))
    }

    func testTwoOverlappingRectsCoverTogether() {
        XCTAssertTrue(Masker.coveredByPaint(line, painted: [leftPaint, rightPaint]))
        XCTAssertTrue(Masker.coveredByPaint(line, painted: [rightPaint, leftPaint]))
    }

    /// Two rects that only touch edge to edge still cover: the half-pixel slack holds per rect.
    func testTwoAbuttingRectsCover() {
        let a = CGRect(x: 6, y: 6, width: 100, height: 24), b = CGRect(x: 106, y: 6, width: 108, height: 24)
        XCTAssertTrue(Masker.coveredByPaint(line, painted: [a, b]))
    }

    /// A gap between the rects, or a strip above or below them, is still unpainted.
    func testAGapOrAStripLeftOverIsNotCovered() {
        let a = CGRect(x: 6, y: 6, width: 90, height: 24), b = CGRect(x: 100, y: 6, width: 114, height: 24)
        XCTAssertFalse(Masker.coveredByPaint(line, painted: [a, b]), "a 4 px gap between the rects shows")
        let short = CGRect(x: 100, y: 12, width: 114, height: 24)
        XCTAssertFalse(Masker.coveredByPaint(line, painted: [leftPaint, short]), "the right half's top 2 px show")
    }

    /// Four rects meeting at the line's middle, one per quarter: together they cover it.
    func testAGridOfRectsCovers() {
        let q = [CGRect(x: 0, y: 0, width: 110, height: 18), CGRect(x: 110, y: 0, width: 110, height: 18),
                 CGRect(x: 0, y: 18, width: 110, height: 18), CGRect(x: 110, y: 18, width: 110, height: 18)]
        XCTAssertTrue(Masker.coveredByPaint(line, painted: q))
        XCTAssertFalse(Masker.coveredByPaint(line, painted: Array(q.dropLast())))
    }

    /// Same contract as `covered` for a zero-size box (true: nothing to show); a non-finite box
    /// is never covered (CHE-353), whatever is painted.
    func testDegenerateAndNonFiniteBoxes() {
        XCTAssertTrue(Masker.coveredByPaint(.zero, painted: []))
        XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 5, y: 5, width: 0, height: 10), painted: []))
        let all = CGRect(x: -1000, y: -1000, width: 5000, height: 5000)
        for bad in [CGRect(x: CGFloat.nan, y: 10, width: 20, height: 10), CGRect(x: 10, y: 10, width: 20, height: CGFloat.nan),
                    CGRect.infinite] {
            XCTAssertFalse(Masker.coveredByPaint(bad, painted: [all]), "\(bad)")
        }
    }

    /// The card's case: a seen line covered only by two overlapping painted rects. A blank
    /// re-read is an answer there, not a failed read, at both sites.
    func testABlankReReadOfALinePaintedByTwoRectsProvesSomething() {
        for site in [Masker.ReadSite.first, .reread] {
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: [leftPaint, rightPaint],
                                                      site: site), "\(site)")
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: [leftPaint], site: site),
                          "\(site): one half still shows")
        }
    }
}
