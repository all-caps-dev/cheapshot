import XCTest
@testable import CheapshotPortable

/// Pins `Layout.rowPitch`, `Layout.isTight` and `Layout.median` on finite inputs. `rowPitch` and
/// `isTight` had no direct test before this; `median` was only reached through other calls. NaN
/// ordering is out of scope here (CHE-140 covers it).
final class LayoutPitchTests: XCTestCase {
    /// A line whose box has the given height. Only the height matters to these functions.
    func line(_ height: CGFloat, y: CGFloat = 0) -> OCRLine {
        OCRLine(text: "line", bbox: CGRect(x: 0, y: y, width: 40, height: height), confidence: 1)
    }

    /// The lines stacked top to bottom, each starting where the one above ends, so a fixture
    /// reads as a page rather than a pile of overlapping boxes.
    func lines(_ heights: [CGFloat]) -> [OCRLine] {
        var y: CGFloat = 0
        return heights.map { h in
            defer { y += h }
            return line(h, y: y)
        }
    }

    // MARK: - rowPitch

    func testRowPitchIsOneForNoLines() {
        XCTAssertEqual(Layout.rowPitch([]), 1, "an empty page has no pitch to measure")
    }

    func testRowPitchIsOneWhenEveryHeightIsZero() {
        XCTAssertEqual(Layout.rowPitch(lines([0, 0])), 1, "zero-height boxes carry no pitch")
    }

    func testRowPitchIsTheMedianLineHeight() {
        XCTAssertEqual(Layout.rowPitch(lines([10, 20, 30])), 20, "odd count: the middle height")
        XCTAssertEqual(Layout.rowPitch(lines([10, 20])), 15, "even count: the mean of the middle two")
        XCTAssertEqual(Layout.rowPitch(lines([0, 12])), 12, "a zero-height box does not vote, leaving one height")
        // Skewed and unsorted, so the median differs from the mean, the midrange and the
        // unsorted middle value: a mean, a midrange or a missing sort would all fail here.
        XCTAssertEqual(Layout.rowPitch(lines([30, 10, 12])), 12, "odd count, unsorted: the middle of the sorted heights")
        XCTAssertEqual(Layout.rowPitch(lines([10, 40, 12, 10])), 11, "even count, unsorted: the mean of the sorted middle two")
    }

    // MARK: - isTight

    func testIsTightAcceptsWidthsInsideTheTolerance() {
        XCTAssertTrue(Layout.isTight([]), "no widths is vacuously tight")
        XCTAssertTrue(Layout.isTight([10]), "a single width has no spread")
        XCTAssertTrue(Layout.isTight([10, 10.2]), "0.2 over a median of 10.1 is inside monospaceTolerance")
        XCTAssertTrue(Layout.isTight([10, 10.3, 10.1]), "0.3 over a median of 10.1 is inside monospaceTolerance")
    }

    func testIsTightRejectsWidthsOutsideTheTolerance() {
        XCTAssertFalse(Layout.isTight([10, 10.4]), "0.4 over a median of 10.2 exceeds monospaceTolerance")
        // The whole spread counts, not just the ends or the steps between neighbours.
        XCTAssertFalse(Layout.isTight([10, 10.4, 10.1]), "an interior outlier: 0.4 over a median of 10.1")
        XCTAssertFalse(Layout.isTight([10, 10.2, 10.4]), "drift in 0.2 steps still spans 0.4 over a median of 10.2")
    }

    func testIsTightIsFalseForANonPositiveMedian() {
        // These two pin the result only. Without the `m > 0` guard both compute 0 / 0, which is
        // NaN, and NaN <= monospaceTolerance is false too, so they cannot see the guard.
        XCTAssertFalse(Layout.isTight([0, 0]), "two zero widths are not tight")
        XCTAssertFalse(Layout.isTight([0]), "a single zero width is not tight")
        // These two need the guard. A negative median makes the spread ratio negative: 1 / -10.5.
        XCTAssertFalse(Layout.isTight([-10, -11]), "a negative median is not tight, though the spread is small")
        // A zero median that only the guard rejects: the median here is -0.0, and without the
        // guard the spread of 2 over -0.0 is -infinity, which is <= monospaceTolerance.
        XCTAssertFalse(Layout.isTight([-1, -0.0, 1]), "a median of -0.0 is a zero median: not tight")
    }

    // MARK: - median

    func testMedianOfAnOddCount() {
        XCTAssertEqual(Layout.median([3, 1, 2]), 2, "odd count: the middle value")
        XCTAssertEqual(Layout.median([100, 1, 2]), 2, "skewed: the middle value, not the mean or the midrange")
    }

    func testMedianOfAnEvenCount() {
        XCTAssertEqual(Layout.median([4, 1, 3, 2]), 2.5, "even count: the mean of the middle two")
        XCTAssertEqual(Layout.median([1, 100, 3, 2]), 2.5, "skewed: the middle two, not the mean or the midrange")
    }
}
