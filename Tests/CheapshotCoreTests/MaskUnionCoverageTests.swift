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

    /// Two rects that share an edge (x 106) with no gap still cover: cutting both leaves nothing.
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

    /// The half pixel of slack is the box's, not each rect's: a 1 px column or row of unpainted
    /// pixels between two integral rects is not covered (pre-push review finding).
    func testAOnePixelGapOrStripBetweenRectsIsNotCovered() {
        let r = CGRect(x: 10, y: 10, width: 180, height: 16)
        let a = CGRect(x: 0, y: 0, width: 100, height: 30), b = CGRect(x: 101, y: 0, width: 100, height: 30)
        XCTAssertFalse(Masker.coveredByPaint(r, painted: [a, b]), "column x 100..101 shows")
        let top = CGRect(x: 0, y: 0, width: 200, height: 17), bottom = CGRect(x: 0, y: 18, width: 200, height: 20)
        XCTAssertFalse(Masker.coveredByPaint(r, painted: [top, bottom]), "row y 17..18 shows")
        // Sticking out half a pixel past the paint's outer edge is still covered, as with `covered`.
        XCTAssertTrue(Masker.coveredByPaint(CGRect(x: -0.5, y: 0, width: 201.5, height: 30), painted: [a, CGRect(x: 100, y: 0, width: 101, height: 30)]))
        XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 3.2, y: 3.2, width: 0.8, height: 0.8), painted: [CGRect(x: 0, y: 0, width: 4, height: 4)]))
        XCTAssertFalse(Masker.coveredByPaint(CGRect(x: 3.8, y: 3.2, width: 0.8, height: 0.8), painted: [CGRect(x: 0, y: 0, width: 4, height: 4)]))
    }

    /// A box 1 px or thinner, as clipping to an image edge leaves, still counts as covered by two
    /// rects that cover it together, on either axis (Neon N1-1); a gap still shows.
    func testAThinEdgeBoxIsCoveredByTwoRects() {
        let two = [CGRect(x: 6, y: 0, width: 120, height: 24), CGRect(x: 100, y: 0, width: 114, height: 24)]
        for h in [1.0, 0.5, 0.4, 0.1] as [CGFloat] {
            XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 10, y: 0, width: 200, height: h), painted: two), "height \(h)")
            XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 10, y: 0, width: 200, height: h), painted: [two[0].union(two[1])]),
                          "height \(h), one rect, as `covered` on main")
        }
        let stacked = [CGRect(x: 0, y: 6, width: 24, height: 120), CGRect(x: 0, y: 100, width: 24, height: 114)]
        XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 0, y: 10, width: 0.5, height: 200), painted: stacked))
        let gap = [CGRect(x: 6, y: 0, width: 90, height: 24), CGRect(x: 100, y: 0, width: 114, height: 24)]
        XCTAssertFalse(Masker.coveredByPaint(CGRect(x: 10, y: 0, width: 200, height: 1), painted: gap))
        XCTAssertFalse(Masker.coveredByPaint(CGRect(x: 10, y: 23.8, width: 200, height: 0.8), painted: two),
                       "sticks out more than half a pixel below the paint")
    }

    /// A sliver under half a pixel on the far edges, with paint clipped to the image there, is
    /// covered; a blank re-read of it is an answer at both sites (PR #215 bot review).
    func testASliverOnTheFarImageEdgeIsCovered() {
        let w: CGFloat = 400, h: CGFloat = 300
        let bottom = CGRect(x: 10, y: h - 0.3, width: 200, height: 0.3)
        let paintBottom = [CGRect(x: 6, y: h - 20, width: 120, height: 20), CGRect(x: 100, y: h - 20, width: 114, height: 20)]
        XCTAssertTrue(Masker.coveredByPaint(bottom, painted: paintBottom))
        let right = CGRect(x: w - 0.3, y: 10, width: 0.3, height: 200)
        let paintRight = [CGRect(x: w - 20, y: 6, width: 20, height: 120), CGRect(x: w - 20, y: 100, width: 20, height: 114)]
        XCTAssertTrue(Masker.coveredByPaint(right, painted: paintRight))
        for site in [Masker.ReadSite.first, .reread] {
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [bottom], painted: paintBottom, site: site),
                           "\(site)")
            let top = CGRect(x: 10, y: 0, width: 200, height: 0.4)
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [top],
                                                      painted: [CGRect(x: 6, y: 0, width: 208, height: 24)], site: site), "\(site) top")
        }
    }

    /// A box a hair over 1 px across, where the inset would round to zero width, is still covered
    /// by paint that holds it (Neon N1-2).
    func testABoxJustOverOnePixelStaysCoverable() {
        let r = CGRect(x: 1000, y: 10, width: 1 + 1e-14, height: 16)
        XCTAssertTrue(Masker.coveredByPaint(r, painted: [CGRect(x: 0, y: 0, width: 5000, height: 5000)]))
        XCTAssertTrue(Masker.coveredByPaint(CGRect(x: 10, y: 10, width: 1, height: 1), painted: [CGRect(x: 10, y: 10, width: 1, height: 1)]))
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
