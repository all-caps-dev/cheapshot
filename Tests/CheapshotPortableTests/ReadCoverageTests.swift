// Swift. Tests for ReadCoverage (CHE-133, CHE-203; plan 2R "Thin read"): a probe box is covered
// when at least half its area lies under the exact union of the read boxes, and a read is thin
// when fewer than 85% of at least 5 usable probe boxes are covered.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class ReadCoverageTests: XCTestCase {
    /// `n` rows at `pitch`, ink `ink` px tall, starting at y = 40.
    func rows(_ n: Int, pitch: CGFloat = 20, ink: CGFloat = 15, x: CGFloat = 60, width: CGFloat = 1200) -> [CGRect] {
        (0..<n).map { CGRect(x: x, y: 40 + CGFloat($0) * pitch, width: width, height: ink) }
    }

    /// Each row split into `k` side-by-side fragments (the fast pass splitting a line).
    func split(_ rs: [CGRect], into k: Int) -> [CGRect] {
        rs.flatMap { r in (0..<k).map { i in
            CGRect(x: r.minX + r.width * CGFloat(i) / CGFloat(k), y: r.minY, width: r.width / CGFloat(k), height: r.height)
        } }
    }

    func testEmptyReadLeavesEveryProbeBoxUnread() {
        let p = rows(10)
        XCTAssertEqual(ReadCoverage.unread(probe: p, read: []), p)
    }

    func testReadEqualToProbeLeavesNone() {
        let p = rows(10)
        XCTAssertEqual(ReadCoverage.unread(probe: p, read: p), [])
        XCTAssertFalse(ReadCoverage.isThin(probe: p, read: p))
    }

    func testASplitRowUnderOneReadLineIsNotThin() {
        let r = rows(30)
        for k in 1...8 {
            XCTAssertEqual(ReadCoverage.unread(probe: split(r, into: k), read: r), [], "k=\(k)")
            XCTAssertFalse(ReadCoverage.isThin(probe: split(r, into: k), read: r), "k=\(k)")
        }
    }

    /// The G1 shapes: 775 fast boxes over 460 rows, and 101 over 36. The fast-count ratio is 0.59
    /// and 0.36; the coverage rule sees a complete read.
    func testTheG1SplitShapesAreNotThin() {
        for (rowCount, boxCount) in [(460, 775), (36, 101)] {
            let r = rows(rowCount)
            var probe: [CGRect] = []
            // Split the first rows into enough fragments to reach the box count.
            var extra = boxCount - rowCount
            for row in r {
                let k = min(1 + extra, 8)
                probe += split([row], into: k)
                extra -= k - 1
            }
            XCTAssertEqual(probe.count, boxCount)
            XCTAssertFalse(ReadCoverage.isThin(probe: probe, read: r), "\(rowCount) rows, \(boxCount) boxes")
        }
    }

    /// The tall G1 fixtures' whole pass: one headline line against many probe boxes.
    func testAHeadlineOnlyReadIsThin() {
        for n in [132, 221, 775] {
            let headline = CGRect(x: 60, y: 0, width: 1200, height: 30)
            let probe = [headline] + rows(n - 1)
            XCTAssertTrue(ReadCoverage.isThin(probe: probe, read: [headline]), "\(n) boxes")
        }
    }

    /// Pitch 20, ink 15, read boxes padded up to 4 px on each side: dropping one row's read
    /// line leaves that row unread, whatever its neighbours' padding covers.
    func testRemovingOneReadRowLeavesItUnread() {
        let probe = rows(20)
        for pad in 0...4 {
            for drop in 0..<probe.count {
                let read = probe.enumerated().filter { $0.offset != drop }.map { $0.element.insetBy(dx: -CGFloat(pad), dy: -CGFloat(pad)) }
                XCTAssertEqual(ReadCoverage.unread(probe: probe, read: read), [probe[drop]], "pad=\(pad) drop=\(drop)")
            }
        }
    }

    /// The union is exact: two identical read boxes over 30% each are 30%, not 60%.
    func testOverlappingReadBoxesAreNotCountedTwice() {
        let p = CGRect(x: 0, y: 0, width: 100, height: 10)
        let r = CGRect(x: 0, y: 0, width: 30, height: 10)
        XCTAssertEqual(ReadCoverage.unread(probe: [p], read: [r, r]), [p])
        // Two disjoint 30% boxes do make 60%.
        XCTAssertEqual(ReadCoverage.unread(probe: [p], read: [r, r.offsetBy(dx: 40, dy: 0)]), [])
    }

    /// Partly overlapping read boxes: 0..40 and 20..45 is 45%, under half. A sum of
    /// intersections would say 65%.
    func testPartialOverlapUsesTheUnion() {
        let p = CGRect(x: 0, y: 0, width: 100, height: 10)
        let a = CGRect(x: 0, y: 0, width: 40, height: 10), b = CGRect(x: 20, y: 0, width: 25, height: 10)
        XCTAssertEqual(ReadCoverage.unread(probe: [p], read: [a, b]), [p])
    }

    /// Two panes on the same rows: reading the left pane leaves every right-pane box unread.
    func testReadingTheLeftPaneLeavesTheRightPaneUnread() {
        let left = rows(20, x: 40, width: 600), right = rows(20, x: 800, width: 600)
        XCTAssertEqual(ReadCoverage.unread(probe: left + right, read: left), right)
        XCTAssertTrue(ReadCoverage.isThin(probe: left + right, read: left))
    }

    /// A full count in the wrong place: 40 lines read in the top half, 40 probe rows over the page.
    func testAFullCountInTheWrongPlaceIsThin() {
        let probe = rows(40, pitch: 40)
        let read = rows(40, pitch: 20)
        XCTAssertEqual(read.count, probe.count)
        XCTAssertTrue(ReadCoverage.isThin(probe: probe, read: read))
    }

    func testBoundaries() {
        let p = rows(20)
        XCTAssertFalse(ReadCoverage.isThin(probe: p, read: Array(p.prefix(17))), "17 of 20 is 0.85: not thin")
        XCTAssertTrue(ReadCoverage.isThin(probe: p, read: Array(p.prefix(16))), "16 of 20 is thin")
        XCTAssertFalse(ReadCoverage.isThin(probe: rows(4), read: []), "under minProbe usable boxes is never thin")
        XCTAssertTrue(ReadCoverage.isThin(probe: rows(5), read: []), "5 usable boxes, none read, is thin")
        XCTAssertTrue(ReadCoverage.isThin(probe: nil, read: p), "a failed probe is thin")
        XCTAssertTrue(ReadCoverage.isThin(probe: nil, read: []), "a failed probe is thin")
    }

    func testTheConstantsMatchTheirOCRTwins() {
        XCTAssertEqual(ReadCoverage.boxShare, 0.5)
        XCTAssertEqual(ReadCoverage.minShare, 0.85)
        XCTAssertEqual(ReadCoverage.minProbe, 5)
    }

    /// Exactly half the area counts as covered (at least `boxShare`).
    func testHalfTheAreaIsCovered() {
        let p = CGRect(x: 0, y: 0, width: 100, height: 10)
        XCTAssertEqual(ReadCoverage.unread(probe: [p], read: [CGRect(x: 0, y: 0, width: 50, height: 10)]), [])
        XCTAssertEqual(ReadCoverage.unread(probe: [p], read: [CGRect(x: 0, y: 0, width: 49, height: 10)]), [p])
    }

    /// Degenerate boxes never trap and never count, on either side.
    func testDegenerateBoxesNeverTrapOrCount() {
        let bad: [CGRect] = [.null, .infinite, .zero,
                             CGRect(x: 0, y: 0, width: 0, height: 10), CGRect(x: 0, y: 0, width: 10, height: 0),
                             CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10),
                             CGRect(x: 0, y: CGFloat.infinity, width: 10, height: 10),
                             CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)]
        let p = rows(5)
        // Garbage read boxes cover nothing.
        XCTAssertEqual(ReadCoverage.unread(probe: p, read: bad), p)
        XCTAssertTrue(ReadCoverage.isThin(probe: p, read: bad))
        // Garbage probe boxes are dropped: 4 good boxes is under minProbe, so not thin.
        XCTAssertEqual(ReadCoverage.unread(probe: bad, read: p), [])
        XCTAssertFalse(ReadCoverage.isThin(probe: bad + rows(4), read: []))
        // Negative-size rects are standardized, not dropped.
        let flipped = CGRect(x: 100, y: 10, width: -100, height: -10)
        XCTAssertEqual(ReadCoverage.unread(probe: [CGRect(x: 0, y: 0, width: 100, height: 10)], read: [flipped]), [])
    }
}
