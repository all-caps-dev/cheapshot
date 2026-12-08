// Swift. Tests for the ReadCoverage gaps listed as items 4, 5 and 6 under "Not covered" in
// docs/analysis/test-gaps-tokens-layout.md: usableCount has no test, the maxX/maxY overflow arm of
// usable is short-circuited by the area check in every existing fixture, and a zero-area
// intersection (boxes that only touch) is never exercised. Synthetic fixtures only.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class ReadCoverageGapTests: XCTestCase {
    /// Item 4: one good box plus null, zero and NaN boxes counts one usable box.
    func testUsableCountDropsEveryDegenerateBox() {
        let good = CGRect(x: 0, y: 0, width: 100, height: 10)
        let probe: [CGRect] = [good, .null, .zero,
                               CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)]
        XCTAssertEqual(ReadCoverage.usableCount(probe), 1)
        XCTAssertEqual(ReadCoverage.usableCount([]), 0)
        XCTAssertEqual(ReadCoverage.usableCount([.null, .zero]), 0)
        // A standardized negative-size box is usable, matching the unread behaviour.
        XCTAssertEqual(ReadCoverage.usableCount([CGRect(x: 100, y: 10, width: -100, height: -10)]), 1)
    }

    /// Item 5: the area product stays finite while maxX overflows, so only the maxX/maxY arm can
    /// drop the box. The existing greatestFiniteMagnitude fixture overflows the area first.
    func testUsableDropsABoxWhoseMaxXOverflows() {
        let wide = CGRect(x: 1e308, y: 0, width: 1e308, height: 1e-300)
        XCTAssertTrue((wide.width * wide.height).isFinite, "the area check must not fire here")
        XCTAssertNil(ReadCoverage.usable(wide))
        XCTAssertEqual(ReadCoverage.usableCount([wide]), 0)
        // The same through maxY.
        let tall = CGRect(x: 0, y: 1e308, width: 1e-300, height: 1e308)
        XCTAssertTrue((tall.width * tall.height).isFinite, "the area check must not fire here")
        XCTAssertNil(ReadCoverage.usable(tall))
        XCTAssertEqual(ReadCoverage.usableCount([tall]), 0)
    }

    /// Item 6: a read box that only touches the probe at its edge covers no area, so the probe is
    /// unread. The outcome is asserted, not which arm drops the zero-area intersection, since that
    /// depends on how the platform's `intersection` treats a shared edge.
    func testTouchingBoxesLeaveTheProbeUnread() {
        let probe = CGRect(x: 0, y: 0, width: 100, height: 10)
        XCTAssertEqual(ReadCoverage.unread(probe: [probe], read: [CGRect(x: 100, y: 0, width: 50, height: 10)]), [probe])
        XCTAssertEqual(ReadCoverage.unread(probe: [probe], read: [CGRect(x: 0, y: 10, width: 100, height: 10)]), [probe])
        // A read box that overlaps by half the probe area is covered, so the touch arm is not
        // swallowing every edge-adjacent box.
        XCTAssertEqual(ReadCoverage.unread(probe: [probe], read: [CGRect(x: 50, y: 0, width: 50, height: 10)]), [])
    }
}
